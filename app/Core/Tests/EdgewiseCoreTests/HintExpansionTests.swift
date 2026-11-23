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
}
