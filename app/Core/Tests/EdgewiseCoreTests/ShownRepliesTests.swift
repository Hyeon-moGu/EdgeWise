import EdgewiseCore
import XCTest

final class ShownRepliesTests: XCTestCase {
  private let first = ["Let's go to the game!", "I'd rather stay home.", "What time is it?", "Can we do both?"]
  private let second = ["Yes, the game!", "Lunch at home.", "Who else is coming?", "Let me think."]

  func testARedraftWhileTheOtherPersonKeepsTalkingAvoidsNothing() {
    // They paused mid-sentence: a draft was made, then they went on and a second one is due.
    var shown = ShownReplies()
    shown.record(first, askedForMore: false)
    XCTAssertEqual(shown.toAvoid(askedForMore: false), [])
  }

  func testAskingForMoreAvoidsWhatIsOnScreen() {
    var shown = ShownReplies()
    shown.record(first, askedForMore: false)
    XCTAssertEqual(shown.toAvoid(askedForMore: true), first)
  }

  func testARedraftReplacesWhatWasShownInsteadOfAddingToIt() {
    // Only the second draft is on screen, so only it is avoided when More is asked.
    var shown = ShownReplies()
    shown.record(first, askedForMore: false)
    shown.record(second, askedForMore: false)
    XCTAssertEqual(shown.toAvoid(askedForMore: true), second)
  }

  func testEachSetAskedForAddsToWhatIsAvoided() {
    var shown = ShownReplies()
    shown.record(first, askedForMore: false)
    shown.record(second, askedForMore: true)
    XCTAssertEqual(shown.toAvoid(askedForMore: true), first + second)
  }

  func testOnlyTheMostRecentRepliesAreKept() {
    var shown = ShownReplies()
    shown.record(first, askedForMore: false)
    for round in 0 ..< 5 {
      shown.record((0 ..< 4).map { "Round \(round) reply \($0)." }, askedForMore: true)
    }
    XCTAssertEqual(shown.texts.count, ShownReplies.limit)
    XCTAssertEqual(shown.texts.last, "Round 4 reply 3.")
    XCTAssertFalse(shown.texts.contains(first[0]))
  }

  func testANewRemarkStartsClean() {
    var shown = ShownReplies()
    shown.record(first, askedForMore: false)
    shown.reset()
    XCTAssertEqual(shown.toAvoid(askedForMore: true), [])
  }
}
