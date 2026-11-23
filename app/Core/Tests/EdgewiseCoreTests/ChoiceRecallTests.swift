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
    let choices = [choice("Did you take your medicine?", "Yes, after lunch.", slot: 0)]
    let recalled = ChoiceRecall.recall(for: "Have you taken your medicine today?", in: choices)
    XCTAssertEqual(recalled?.reply, "Yes, after lunch.")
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
    var choices = ChoiceRecall.recording([], remark: "Did you take your medicine?",
                                         reply: "Yes, after lunch.", slot: 0, now: now)
    choices = ChoiceRecall.recording(choices, remark: "Have you taken your medicine today?",
                                     reply: "yes, after lunch", slot: 0, now: now)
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
