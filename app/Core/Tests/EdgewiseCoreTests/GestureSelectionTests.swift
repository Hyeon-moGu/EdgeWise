import EdgewiseCore
import XCTest

final class GestureSelectionTests: XCTestCase {
  private let replies = ["tile-0", "tile-1", "tile-2", "tile-3"]
  private let buttons = ["rail-help", "rail-listen", "rail-more"]

  /// A yes-or-no question on screen: the first tile says yes, the second says no.
  private func yesNoQuestion() -> GestureSelection {
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: replies + buttons, replyCount: 4, yes: "tile-0", no: "tile-1"),
                         at: 0)
    return selection
  }

  /// Any other remark: replies are offered one at a time.
  private func otherRemark() -> GestureSelection {
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: replies + buttons, replyCount: 4), at: 0)
    return selection
  }

  // MARK: - A yes-or-no question

  func testANodSaysTheYesReplyAfterTheCountdown() {
    var selection = yesNoQuestion()
    XCTAssertTrue(selection.answersDirectly)
    XCTAssertNil(selection.offered)
    XCTAssertEqual(selection.handle(.yes, at: 5), [.armed("tile-0")])
    XCTAssertEqual(selection.pending, "tile-0")
    XCTAssertEqual(selection.tick(at: 5.6), [])
    XCTAssertEqual(selection.tick(at: 6.3), [.select("tile-0")])
    XCTAssertNil(selection.pending)
  }

  func testAShakeSaysTheNoReplyAfterTheCountdown() {
    var selection = yesNoQuestion()
    XCTAssertEqual(selection.handle(.no, at: 5), [.armed("tile-1")])
    XCTAssertEqual(selection.tick(at: 6.3), [.select("tile-1")])
  }

  func testAShakeTakesANodBackAndTheQuestionCanStillBeAnswered() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    XCTAssertEqual(selection.handle(.no, at: 5.5), [.cancelled])
    XCTAssertEqual(selection.tick(at: 8), [])
    XCTAssertTrue(selection.answersDirectly)
    // After a moment to settle, a shake is a plain no again.
    XCTAssertEqual(selection.handle(.no, at: 5.8), [])
    XCTAssertEqual(selection.handle(.no, at: 7), [.armed("tile-1")])
  }

  func testAMistakenNoIsCorrectedWithANodAndThenANodIsYes() {
    // The shake was an accident. The nod takes it back, and the next nod must mean yes,
    // not some other reply.
    var selection = yesNoQuestion()
    _ = selection.handle(.no, at: 5)
    XCTAssertEqual(selection.handle(.yes, at: 5.5), [.cancelled])
    XCTAssertTrue(selection.answersDirectly)
    XCTAssertEqual(selection.handle(.yes, at: 7), [.armed("tile-0")])
    XCTAssertEqual(selection.tick(at: 8.2), [.select("tile-0")])
  }

  func testTakingBothBackMeansNeitherAndTheOtherRepliesAreOffered() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    _ = selection.handle(.no, at: 5.5)          // not yes
    _ = selection.handle(.no, at: 7)
    XCTAssertEqual(selection.handle(.yes, at: 7.5), [.cancelled, .offered("tile-2")])  // not no
    XCTAssertFalse(selection.answersDirectly)
    XCTAssertEqual(selection.handle(.no, at: 9), [.offered("tile-3")])
    XCTAssertEqual(selection.handle(.yes, at: 10), [.armed("tile-3")])
    XCTAssertEqual(selection.tick(at: 11.2), [.select("tile-3")])
  }

  func testAfterNeitherYesAndNoComeBackBeforeTheButtons() {
    // Getting back to "yes" must not mean stepping past Help.
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    _ = selection.handle(.no, at: 5.5)
    _ = selection.handle(.no, at: 7)
    _ = selection.handle(.yes, at: 7.5)
    var seen: [String?] = [selection.offered]
    var time = 9.0
    for _ in 0 ..< 6 {
      _ = selection.handle(.no, at: time)
      seen.append(selection.offered)
      time += 1
    }
    XCTAssertEqual(seen, ["tile-2", "tile-3", "tile-0", "tile-1", "rail-help", "rail-listen",
                          "rail-more"])
  }

  func testANewQuestionGoesBackToAnsweringDirectly() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    _ = selection.handle(.no, at: 5.5)
    _ = selection.handle(.no, at: 7)
    _ = selection.handle(.yes, at: 7.5)
    XCTAssertFalse(selection.answersDirectly)
    // New words in the tiles are new targets.
    selection.setTargets(.init(ids: ["tile-0b", "tile-1b"] + buttons, replyCount: 2,
                               yes: "tile-0b", no: "tile-1b"), at: 20)
    XCTAssertTrue(selection.answersDirectly)
  }

  // MARK: - Any other remark

  func testRepliesAreOfferedOneAtATime() {
    var selection = otherRemark()
    XCTAssertFalse(selection.answersDirectly)
    XCTAssertEqual(selection.offered, "tile-0")
    XCTAssertEqual(selection.handle(.no, at: 5), [.offered("tile-1")])
    XCTAssertEqual(selection.handle(.no, at: 6), [.offered("tile-2")])
    XCTAssertEqual(selection.handle(.yes, at: 7), [.armed("tile-2")])
    XCTAssertEqual(selection.tick(at: 8.2), [.select("tile-2")])
  }

  func testAfterTheLastOneTheFirstIsOfferedAgain() {
    var selection = otherRemark()
    var time = 5.0
    for _ in replies + buttons {
      _ = selection.handle(.no, at: time)
      time += 1
    }
    XCTAssertEqual(selection.offered, "tile-0")
  }

  func testAShakeTakesANodBackAndTheSameReplyStaysOffered() {
    var selection = otherRemark()
    _ = selection.handle(.yes, at: 5)
    XCTAssertEqual(selection.handle(.no, at: 5.5), [.cancelled])
    XCTAssertEqual(selection.offered, "tile-0")
    XCTAssertEqual(selection.tick(at: 9), [])
  }

  func testWithOnlyOneOfYesAndNoRepliesAreOfferedOneAtATime() {
    // The model left the "no" slot unusable: a shake has nothing to say.
    var selection = GestureSelection()
    selection.setTargets(.init(ids: ["tile-0", "tile-2"], replyCount: 2, yes: "tile-0",
                               no: "tile-1"), at: 0)
    XCTAssertFalse(selection.answersDirectly)
    XCTAssertEqual(selection.offered, "tile-0")
  }

  // MARK: - Nothing to answer

  func testWithNoRepliesOnScreenANodDoesNothing() {
    // The user has just spoken; only the buttons are left and Help is the first of them.
    // A nod made out of habit must not call for help.
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: buttons, replyCount: 0), at: 0)
    XCTAssertNil(selection.offered)
    XCTAssertEqual(selection.handle(.yes, at: 5), [])
    XCTAssertEqual(selection.handle(.yes, at: 6), [])
    XCTAssertEqual(selection.tick(at: 9), [])
    XCTAssertNil(selection.pending)
  }

  func testWithNoRepliesAShakeStartsGoingThroughTheButtons() {
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: buttons, replyCount: 0), at: 0)
    XCTAssertEqual(selection.handle(.no, at: 5), [.offered("rail-help")])
    XCTAssertEqual(selection.handle(.no, at: 6), [.offered("rail-listen")])
    XCTAssertEqual(selection.handle(.yes, at: 7), [.armed("rail-listen")])
    XCTAssertEqual(selection.tick(at: 8.2), [.select("rail-listen")])
  }

  // MARK: - Safety

  func testSignalsAreIgnoredRightAfterTheRepliesAppear() {
    // A nod made while listening must not answer a question that has only just appeared.
    var selection = GestureSelection()
    selection.setTargets(.init(ids: replies, replyCount: 4, yes: "tile-0", no: "tile-1"), at: 10)
    XCTAssertEqual(selection.handle(.yes, at: 10.3), [])
    XCTAssertEqual(selection.handle(.yes, at: 10.7), [.armed("tile-0")])
  }

  func testNewWordsInTheTilesDropAnAnswerThatWasWaiting() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    selection.setTargets(.init(ids: ["tile-0b", "tile-1b"], replyCount: 2, yes: "tile-0b",
                               no: "tile-1b"), at: 5.4)
    XCTAssertNil(selection.pending)
    XCTAssertEqual(selection.tick(at: 9), [])
  }

  func testAnAnswerThatCouldNotBeGivenOnTimeIsDropped() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    // Frames stopped; the next one arrives 40 seconds later.
    XCTAssertEqual(selection.tick(at: 45), [.cancelled])
    XCTAssertNil(selection.pending)
    // That was not the user taking the yes back: the question is still answered directly.
    XCTAssertTrue(selection.answersDirectly)
  }

  func testSuspendingDropsAnAnswerThatWasWaitingAndResumingSettlesFirst() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    selection.suspend()
    XCTAssertNil(selection.pending)
    XCTAssertEqual(selection.tick(at: 9), [])
    selection.resume(at: 20)
    XCTAssertEqual(selection.handle(.yes, at: 20.2), [])
    XCTAssertEqual(selection.handle(.yes, at: 21), [.armed("tile-0")])
  }

  func testNothingOnScreenMeansNothingHappens() {
    var selection = GestureSelection()
    XCTAssertEqual(selection.handle(.yes, at: 5), [])
    XCTAssertEqual(selection.handle(.no, at: 6), [])
  }

  // MARK: - Blinks

  func testOneBlinkIsYesAndTwoAreNo() {
    var selection = yesNoQuestion()
    XCTAssertEqual(selection.handle(.blink, at: 5), [.armed("tile-0")])
    XCTAssertEqual(selection.tick(at: 6.3), [.select("tile-0")])

    var second = yesNoQuestion()
    _ = second.handle(.blink, at: 5)
    XCTAssertEqual(second.handle(.blink, at: 5.8), [.armed("tile-1")])
    XCTAssertEqual(second.tick(at: 6.3), [])
    XCTAssertEqual(second.tick(at: 7.1), [.select("tile-1")])
  }

  func testThreeBlinksMeanNeitherAndMoveOn() {
    var selection = yesNoQuestion()
    _ = selection.handle(.blink, at: 5)
    _ = selection.handle(.blink, at: 5.8)
    XCTAssertEqual(selection.handle(.blink, at: 6.6), [.cancelled, .offered("tile-2")])
    // From here one blink says the offered reply and two show the next.
    XCTAssertEqual(selection.handle(.blink, at: 8), [.armed("tile-2")])
    XCTAssertEqual(selection.handle(.blink, at: 8.7), [.cancelled, .offered("tile-3")])
  }

  func testWithNoRepliesABlinkStartsGoingThroughTheButtons() {
    // Blinks have no separate "no", so the first blink only shows what is on offer.
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: buttons, replyCount: 0), at: 0)
    XCTAssertEqual(selection.handle(.blink, at: 5), [.offered("rail-help")])
    XCTAssertNil(selection.pending)
  }
}
