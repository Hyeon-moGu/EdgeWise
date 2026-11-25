import EdgewiseCore
import XCTest

final class ChoiceRecallTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func choice(_ remark: String, _ reply: String, slot: Int? = nil, count: Int = 1,
                      daysAgo: Double = 0) -> PastChoice {
    PastChoice(remark: remark, reply: reply, slot: slot, count: count,
               lastUsed: now.addingTimeInterval(-daysAgo * 86400))
  }

  // MARK: - Similarity

  func testTheSameQuestionInOtherWordsIsAlike() {
    XCTAssertGreaterThanOrEqual(
      ChoiceRecall.similarity("Did you take your medicine?", "Have you taken your medicine today?"),
      ChoiceRecall.threshold
    )
    XCTAssertGreaterThanOrEqual(
      ChoiceRecall.similarity("What do you want for dinner?", "What would you like for dinner?"),
      ChoiceRecall.threshold
    )
    XCTAssertGreaterThanOrEqual(
      ChoiceRecall.similarity("Tea or coffee?", "Do you want tea or coffee?"),
      ChoiceRecall.threshold
    )
    XCTAssertGreaterThanOrEqual(
      ChoiceRecall.similarity("Did you sleep well?", "Did you sleep okay?"),
      ChoiceRecall.threshold
    )
  }

  func testTheSameFrameAboutSomethingElseIsNotAlike() {
    XCTAssertLessThan(
      ChoiceRecall.similarity("Do you want to go to the game?", "Do you want to go to the store?"),
      ChoiceRecall.threshold
    )
    XCTAssertLessThan(
      ChoiceRecall.similarity("How was your day?", "How are you feeling today?"),
      ChoiceRecall.threshold
    )
    XCTAssertLessThan(
      ChoiceRecall.similarity("Did you take your medicine?", "Did you take the dog out?"),
      ChoiceRecall.threshold
    )
  }

  // MARK: - Recall

  func testAnEarlierAnswerComesBackForASimilarQuestion() {
    let choices = [choice("What do you want for dinner?", "Pasta, please.", slot: 0, count: 2)]
    let recalled = ChoiceRecall.recall(for: "What would you like for dinner?", in: choices)
    XCTAssertEqual(recalled?.reply, "Pasta, please.")
  }

  func testATilePickedOnceIsNotAHabitYet() {
    // Seen on the iPad: one slip of a pick came back as "Last time" for days.
    var stored = ChoiceRecall.recording([], remark: "What do you want for dinner?",
                                        reply: "Soup, please.", slot: 1, now: now)
    XCTAssertNil(ChoiceRecall.recall(for: "What do you want for dinner?", in: stored))
    stored = ChoiceRecall.recording(stored, remark: "What would you like for dinner?",
                                    reply: "Soup, please.", slot: 0, now: now)
    XCTAssertEqual(ChoiceRecall.recall(for: "What do you want for dinner?", in: stored)?.reply,
                   "Soup, please.")
    // A sentence the user typed is deliberate, and comes back after one use.
    let typed = ChoiceRecall.recording([], remark: "What do you want for dinner?",
                                       reply: "The usual, with extra rice.", slot: nil, now: now)
    XCTAssertEqual(ChoiceRecall.recall(for: "What do you want for dinner?", in: typed)?.reply,
                   "The usual, with extra rice.")
  }

  func testWhatComesBackHasToFitTheRemark() {
    func habit(_ remark: String, _ reply: String, slot: Int? = 0) -> [PastChoice] {
      [PastChoice(remark: remark, reply: reply, slot: slot, count: 3, lastUsed: now)]
    }
    // A statement is never answered from the past (found in review, 2026-11-25).
    XCTAssertNil(ChoiceRecall.recall(for: "Emily is not coming on Sunday.",
                                     in: habit("Emily is coming over on Sunday.",
                                               "I am happy about it.", slot: 1)))
    XCTAssertNil(ChoiceRecall.recall(for: "Emily is coming over on Sunday.",
                                     in: habit("Emily is coming over on Sunday.",
                                               "I am happy about it.", slot: 1)))
    // Most words shared, another subject.
    XCTAssertNil(ChoiceRecall.recall(for: "What would you like to eat tonight?",
                                     in: habit("What would you like to watch tonight?",
                                               "The Mariners game.")))
    // "not" on one side only.
    XCTAssertNil(ChoiceRecall.recall(for: "What do you not want for dinner?",
                                     in: habit("What do you want for dinner?", "Pasta, please.")))
    // A yes written for another kind of question (stored by a slip on the iPad).
    XCTAssertNil(ChoiceRecall.recall(for: "What would you like to watch tonight?",
                                     in: habit("What would you like to watch tonight?",
                                               "Yes, I want more tea.", slot: 1)))
    // The same question in other words still brings the habit back.
    XCTAssertEqual(ChoiceRecall.recall(for: "Do you want tea or coffee this morning?",
                                       in: habit("Tea or coffee?", "Tea, please."))?.reply,
                   "Tea, please.")
    XCTAssertEqual(ChoiceRecall.recall(for: "What would you like for dinner?",
                                       in: habit("What do you want for dinner?", "Pasta, please."))?
                     .reply, "Pasta, please.")
  }

  func testAYesOrANoToAYesOrNoQuestionIsNotBroughtBack() {
    // Seen on the iPad: "Yes, I took it after lunch." in the yes place under "Did you take
    // your medicine this morning?".
    let stored = [choice("Did you take your medicine?", "Yes, I took it after lunch.", slot: 0),
                  choice("Should I open the window a little?", "No, keep it closed.", slot: 1)]
    XCTAssertNil(ChoiceRecall.recall(for: "Did you take your medicine this morning?", in: stored))
    XCTAssertNil(ChoiceRecall.recall(for: "Should I open the window?", in: stored))
    // And it is not kept when it is picked.
    let after = ChoiceRecall.recording([], remark: "Did you sleep well last night?",
                                       reply: "Yes, I slept well.", slot: 0)
    XCTAssertTrue(after.isEmpty)
    // What the user typed to such a question is their own sentence and still comes back,
    // and so does the option picked from a choice.
    let typed = ChoiceRecall.recording([], remark: "Did you take your medicine?",
                                       reply: "Half of it, the rest tonight.", slot: nil)
    XCTAssertEqual(ChoiceRecall.recall(for: "Did you take your medicine today?", in: typed)?.reply,
                   "Half of it, the rest tonight.")
    var option = ChoiceRecall.recording([], remark: "Tea or coffee?", reply: "Tea, please.",
                                        slot: 0)
    option = ChoiceRecall.recording(option, remark: "Tea or coffee?", reply: "Tea, please.",
                                    slot: 0)
    XCTAssertEqual(ChoiceRecall.recall(for: "Tea or coffee?", in: option)?.reply, "Tea, please.")
  }

  func testNothingComesBackForAnUnrelatedRemark() {
    let choices = [choice("Did you take your medicine?", "Yes, after lunch.")]
    XCTAssertNil(ChoiceRecall.recall(for: "How was your day?", in: choices))
    XCTAssertNil(ChoiceRecall.recall(for: "Can you pass me the remote?", in: choices))
  }

  func testAYesOrNoAnswerIsNotOfferedForAnOpenQuestion() {
    // Same words, different kind of question: the stored "Yes" would make no sense here.
    let choices = [choice("Do you want dinner?", "Yes, please.")]
    XCTAssertNil(ChoiceRecall.recall(for: "What do you want for dinner?", in: choices))
  }

  func testTheAnswerGivenMostOftenWinsBetweenEqualMatches() {
    let choices = [
      choice("Tea or coffee?", "Coffee.", count: 1),
      choice("Tea or coffee?", "Tea, please.", count: 4),
    ]
    XCTAssertEqual(ChoiceRecall.recall(for: "Tea or coffee?", in: choices)?.reply, "Tea, please.")
  }

  func testTheMoreRecentAnswerWinsWhenUsedEquallyOften() {
    let choices = [
      choice("Tea or coffee?", "Coffee.", daysAgo: 10),
      choice("Tea or coffee?", "Tea, please.", daysAgo: 1),
    ]
    XCTAssertEqual(ChoiceRecall.recall(for: "Tea or coffee?", in: choices)?.reply, "Tea, please.")
  }

  // MARK: - Recording

  func testTheSameReplyToASimilarRemarkIsCountedNotStoredTwice() {
    var choices = ChoiceRecall.recording([], remark: "What do you want for dinner?",
                                         reply: "Pasta, please.", slot: 0, now: now)
    choices = ChoiceRecall.recording(choices, remark: "What would you like for dinner?",
                                     reply: "pasta, please", slot: 0, now: now)
    XCTAssertEqual(choices.count, 1)
    XCTAssertEqual(choices.first?.count, 2)
  }

  func testADifferentReplyToTheSameRemarkIsKeptSeparately() {
    var choices = ChoiceRecall.recording([], remark: "Tea or coffee?", reply: "Tea.", slot: 0, now: now)
    choices = ChoiceRecall.recording(choices, remark: "Tea or coffee?", reply: "Coffee.", slot: 1, now: now)
    XCTAssertEqual(choices.count, 2)
  }

  func testTheOldestEntriesAreDroppedPastTheLimit() {
    var choices: [PastChoice] = []
    for index in 0 ..< 5 {
      choices = ChoiceRecall.recording(choices, remark: "Question number \(index) about topic\(index)?",
                                       reply: "Reply \(index).", slot: nil,
                                       now: now.addingTimeInterval(Double(index)), limit: 3)
    }
    XCTAssertEqual(choices.map(\.reply).sorted(), ["Reply 2.", "Reply 3.", "Reply 4."])
  }

  func testEmptyTextIsNotRecorded() {
    XCTAssertEqual(ChoiceRecall.recording([], remark: "  ", reply: "Yes.", slot: 0, now: now), [])
    XCTAssertEqual(ChoiceRecall.recording([], remark: "Tea?", reply: " ", slot: 0, now: now), [])
  }

  // MARK: - Showing it

  func testTheRecalledReplyTakesItsSlotAndTheModelFillsTheRest() {
    let recalled = ChoiceRecall.tile(for: choice("Tea or coffee?", "Tea, please.", slot: 0))
    let model = ReplyParser.parse("1. Tea.\n2. Coffee.\n3. What do you have?\n4. Neither.",
                                  roles: RemarkKind.choice.roles, complete: true)
    let merged = ChoiceRecall.merge(recalled: recalled, with: model)
    XCTAssertEqual(merged.map(\.text), ["Tea, please.", "Coffee.", "What do you have?", "Neither."])
    XCTAssertEqual(merged.first?.role, .usual)
  }

  func testAModelReplyWithTheSameWordingIsNotShownTwice() {
    let recalled = ChoiceRecall.tile(for: choice("Tea or coffee?", "Coffee.", slot: 0))
    let model = ReplyParser.parse("1. Tea.\n2. Coffee.\n3. What do you have?",
                                  roles: RemarkKind.choice.roles, complete: true)
    let merged = ChoiceRecall.merge(recalled: recalled, with: model)
    XCTAssertEqual(merged.map(\.text), ["Coffee.", "What do you have?"])
  }

  func testATypedReplyGoesInTheFirstSlot() {
    let recalled = ChoiceRecall.tile(for: choice("What do you want for dinner?", "Pizza, please."))
    XCTAssertEqual(recalled.slot, 0)
    XCTAssertEqual(recalled.role, .usual)
  }

  func testATypedReplyToAYesNoQuestionOrAChoiceDoesNotTakeTheYesSlot() {
    // The first two slots mean yes and no (or one option and the other); a typed reply may be
    // neither, so it goes where "something else" lives.
    let yesNo = ChoiceRecall.tile(for: choice("Did you take your medicine?", "Half of it, the rest tonight."))
    XCTAssertEqual(yesNo.slot, 3)
    let either = ChoiceRecall.tile(for: choice("Tea or coffee?", "Just water today."))
    XCTAssertEqual(either.slot, 3)
    // One picked from a tile keeps the slot it was picked from.
    let picked = ChoiceRecall.tile(for: choice("Did you take your medicine?", "Yes, after lunch.", slot: 0))
    XCTAssertEqual(picked.slot, 0)
  }

  func testWithoutARecalledReplyTheModelRepliesAreUntouched() {
    let model = ReplyParser.parse("1. Yes.\n2. No.", roles: RemarkKind.yesNo.roles, complete: true)
    XCTAssertEqual(ChoiceRecall.merge(recalled: nil, with: model), model)
  }
}
