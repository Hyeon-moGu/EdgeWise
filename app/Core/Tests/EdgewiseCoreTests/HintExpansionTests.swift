import EdgewiseCore
import XCTest

final class HintExpansionTests: XCTestCase {
  private func replies(_ texts: [String]) -> [Reply] {
    texts.enumerated().map { Reply(text: $1, role: .hinted, slot: $0) }
  }

  // MARK: - Cleaning what was typed

  func testAHintIsOneLineWithSingleSpacesAndNoQuotes() {
    XCTAssertEqual(HintExpansion.clean("  tired \n tomorrow  "), "tired tomorrow")
    XCTAssertEqual(HintExpansion.clean("\"morning\""), "morning")
    XCTAssertEqual(HintExpansion.clean("“not today”"), "not today")
  }

  func testNothingTypedIsNotAHint() {
    XCTAssertNil(HintExpansion.clean(""))
    XCTAssertNil(HintExpansion.clean("  \n "))
    XCTAssertNil(HintExpansion.clean("\"\""))
  }

  func testALongHintIsCutAtAWordBoundary() {
    let long = "I would really like to go to the lake house with my brother Tom in July this year"
    let cleaned = HintExpansion.clean(long)
    XCTAssertNotNil(cleaned)
    XCTAssertLessThanOrEqual(cleaned?.count ?? 0, HintExpansion.maximumLength)
    XCTAssertTrue(long.hasPrefix(cleaned ?? "?"))
    XCTAssertFalse(cleaned?.hasSuffix(" ") ?? true)
  }

  // MARK: - The request

  func testTheRequestCarriesTheHintAndEndsWithTheFormatLine() {
    let request = HintExpansion.request(for: "morning",
                                        answering: "Do you want to come to the clinic tomorrow?")
    let lines = request.components(separatedBy: "\n")
    XCTAssertEqual(lines.count, 2)
    XCTAssertTrue(lines[0].hasSuffix(": \"morning\""))
    // The remark being answered is quoted where the small model attends most.
    XCTAssertTrue(lines[1].contains("\"Do you want to come to the clinic tomorrow?\""))
    // The on-device model kept the format only when this wording closed the turn.
    XCTAssertTrue(lines[1].contains(", numbered 1 to 4, one per line"))
    // With nothing to answer, the request still reads.
    XCTAssertTrue(HintExpansion.request(for: "morning", answering: nil)
      .contains("could say to the other person, numbered"))
  }

  // MARK: - Checking the replies

  func testAReplyThatCarriesTheHintUsesIt() {
    XCTAssertTrue(HintExpansion.uses("Can we go in the morning?", hint: "morning"))
    XCTAssertTrue(HintExpansion.uses("I'd love to see the games.", hint: "game"))
    XCTAssertTrue(HintExpansion.uses("I'm too tired for that.", hint: "tired tomorrow"))
    XCTAssertFalse(HintExpansion.uses("Yes, that sounds good.", hint: "morning"))
  }

  func testAHintWithNoMeaningfulWordCannotBeChecked() {
    XCTAssertTrue(HintExpansion.uses("Sounds fine to me.", hint: "ok"))
  }

  func testRepliesThatIgnoreTheHintAreDroppedWhenOthersFollowIt() {
    let drafted = replies(["Can we go in the morning?", "Yes, that sounds good.",
                           "Morning works better for me.", "What time is it?"])
    let kept = HintExpansion.built(on: "morning", from: drafted, complete: true)
    XCTAssertEqual(kept.map(\.text), ["Can we go in the morning?", "Morning works better for me."])
    // Each keeps the slot the model put it in.
    XCTAssertEqual(kept.map(\.slot), [0, 2])
  }

  func testAParaphraseIsShownRatherThanNothing() {
    // "ate" for "eat": no reply carries the hint's word, which is not proof it was ignored.
    let drafted = replies(["I already ate.", "I had lunch earlier."])
    XCTAssertEqual(HintExpansion.built(on: "eat", from: drafted, complete: true), drafted)
  }

  func testWhileStreamingOnlyRepliesKnownToFitAreShown() {
    // Otherwise a tile could appear and then vanish when a fitting one arrives.
    let early = replies(["Yes, that sounds good."])
    XCTAssertEqual(HintExpansion.built(on: "morning", from: early, complete: false), [])
    let later = replies(["Yes, that sounds good.", "Morning is best for me."])
    XCTAssertEqual(HintExpansion.built(on: "morning", from: later, complete: false).map(\.text),
                   ["Morning is best for me."])
  }

  func testTheHintHandedBackUnchangedIsNotAReply() {
    let drafted = replies(["Morning.", "Can we go in the morning?"])
    XCTAssertEqual(HintExpansion.built(on: "morning", from: drafted, complete: true).map(\.text),
                   ["Can we go in the morning?"])
  }

  // MARK: - The hint glued in front

  /// The tiles for both modes: the repair must read the same while streaming and at the end.
  private func built(_ hint: String, _ texts: [String]) -> [[String]] {
    [false, true].map { complete in
      HintExpansion.built(on: hint, from: replies(texts), complete: complete).map(\.text)
    }
  }

  func testTheHintGluedInFrontIsRemoved() {
    // B08, measured: the model put the hint in front as a label.
    let raw = "1. \"Soup Emily, I like chicken soup.\"\n2. \"Soup Emily, maybe vegetable soup.\""
      + "\n3. \"Soup Emily, I want bean soup.\"\n4. \"Soup Emily, I'll have tomato soup.\""
    let expected = ["I like chicken soup.", "Maybe vegetable soup.", "I want bean soup.",
                    "I'll have tomato soup."]
    let roles = Array(repeating: SlotRole.hinted, count: 4)
    for complete in [false, true] {
      let parsed = ReplyParser.parse(raw, roles: roles, echoOf: "What do you want for dinner?",
                                     complete: complete)
      let tiles = HintExpansion.built(on: "soup Emily", from: parsed, complete: complete)
      XCTAssertEqual(tiles.map(\.text), Array(expected.prefix(tiles.count)))
      XCTAssertEqual(tiles.map(\.slot), Array([0, 1, 2, 3].prefix(tiles.count)))
      XCTAssertTrue(tiles.allSatisfy { $0.role == .hinted })
      XCTAssertEqual(tiles.count, complete ? 4 : 3)
    }
  }

  func testAHintGluedInFrontOfAMorningReplyIsRemoved() {
    // B09, measured.
    let drafted = ["Morning, no, I stay home this morning.", "Morning, I need rest in the morning.",
                   "Morning, I prefer quiet in the morning.",
                   "Morning, I cannot go to the clinic this morning."]
    let expected = ["No, I stay home this morning.", "I need rest in the morning.",
                    "I prefer quiet in the morning.", "I cannot go to the clinic this morning."]
    XCTAssertEqual(built("morning", drafted), [expected, expected])
  }

  func testTheFrontStaysWhenTheRestNoLongerCarriesTheHint() {
    // B18, measured: without "Morning" these would not say what the user typed.
    let drafted = ["Morning, I can come tomorrow.", "Morning, I might join you.",
                   "Morning, I'll think about it.", "Morning, I'll see if I can."]
    XCTAssertEqual(built("morning", drafted), [drafted, drafted])
  }

  func testRepliesWithoutTheHintGluedOnAreUntouched() {
    // B19: no comma after the hint, or the rest does not carry it.
    let morning = ["Morning works better for me.", "Can we go in the morning?"]
    XCTAssertEqual(built("morning", morning), [morning, morning])
    XCTAssertEqual(built("tomorrow", ["Tomorrow, I can come."]),
                   [["Tomorrow, I can come."], ["Tomorrow, I can come."]])
  }

  func testAHintThatCannotBeCheckedStaysInFront() {
    // "no" is too short to look for in the rest, and without it the reply says the opposite.
    let refusals = ["No, thank you very much.", "No, I will stay home today."]
    XCTAssertEqual(built("no", refusals), [refusals, refusals])
    XCTAssertEqual(HintExpansion.unglued("Ok, I will come tomorrow.", hint: "ok"),
                   "Ok, I will come tomorrow.")
    XCTAssertEqual(HintExpansion.unglued("Please, I want some tea.", hint: "please"),
                   "Please, I want some tea.")
  }

  func testTheFrontStaysWhenTheRestOnlyHasAWordThatStartsLikeTheHint() {
    XCTAssertEqual(HintExpansion.unglued("Rest, I need the restroom now.", hint: "rest"),
                   "Rest, I need the restroom now.")
    XCTAssertEqual(HintExpansion.unglued("Rest, I need to rest today.", hint: "rest"),
                   "I need to rest today.")
    XCTAssertEqual(HintExpansion.unglued("Morning, Emily visits on Sundays, mornings.",
                                         hint: "morning"),
                   "Emily visits on Sundays, mornings.")
  }

  func testNoTwoTilesReadTheSameAfterTheRepair() {
    let drafted = ["Morning, I need rest in the morning.", "I need rest in the morning.",
                   "Morning works better for me."]
    let expected = ["I need rest in the morning.", "Morning works better for me."]
    XCTAssertEqual(built("morning", drafted), [expected, expected])
  }

  func testOnlyTheWholeHintFollowedByACommaIsRemoved() {
    XCTAssertEqual(HintExpansion.unglued("Soup, Emily, I like chicken soup.", hint: "soup Emily"),
                   "I like chicken soup.")
    // Too short to stand alone.
    XCTAssertEqual(HintExpansion.unglued("Morning, this morning.", hint: "morning"),
                   "Morning, this morning.")
    // Only part of the hint in front.
    XCTAssertEqual(HintExpansion.unglued("Soup, I like chicken soup.", hint: "soup Emily"),
                   "Soup, I like chicken soup.")
    // The hint later in the sentence is not a label.
    XCTAssertEqual(HintExpansion.unglued("Yes, morning is best, I think.", hint: "morning"),
                   "Yes, morning is best, I think.")
  }
}
