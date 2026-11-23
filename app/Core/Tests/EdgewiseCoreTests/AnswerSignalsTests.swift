import EdgewiseCore
import XCTest

final class AnswerSignalsTests: XCTestCase {
  // MARK: - Nod and shake

  func testANodIsShownFirstAndSaidAfterTheWait() {
    var signals = AnswerSignals(confirmDelay: 1.2)
    XCTAssertEqual(signals.handle(.yes, at: 10, noSpeaks: true), [.arm(.yes)])
    XCTAssertNil(signals.tick(at: 10.5))
    XCTAssertNil(signals.tick(at: 11.1))
    XCTAssertEqual(signals.tick(at: 11.2), .commit(.yes))
    // Said once.
    XCTAssertNil(signals.tick(at: 12))
  }

  func testAShakeDuringTheWaitTakesANodBack() {
    var signals = AnswerSignals()
    _ = signals.handle(.yes, at: 10, noSpeaks: true)
    XCTAssertEqual(signals.handle(.no, at: 10.6, noSpeaks: true), [.cancel])
    XCTAssertNil(signals.tick(at: 12))
  }

  func testANodDuringTheWaitTakesAShakeBack() {
    var signals = AnswerSignals()
    XCTAssertEqual(signals.handle(.no, at: 10, noSpeaks: true), [.arm(.no)])
    XCTAssertEqual(signals.handle(.yes, at: 10.6, noSpeaks: true), [.cancel])
    XCTAssertNil(signals.tick(at: 12))
  }

  func testNoddingSeveralTimesDoesNotStartTheWaitAgain() {
    var signals = AnswerSignals(confirmDelay: 1.2)
    _ = signals.handle(.yes, at: 10, noSpeaks: true)
    XCTAssertEqual(signals.handle(.yes, at: 10.7, noSpeaks: true), [])
    XCTAssertEqual(signals.tick(at: 11.2), .commit(.yes))
  }

  func testAShakeThatOnlyMeansNextHappensAtOnce() {
    // No yes-or-no question was asked: a shake just moves to the next reply, which says
    // nothing and so needs no wait.
    var signals = AnswerSignals()
    XCTAssertEqual(signals.handle(.no, at: 10, noSpeaks: false), [.commit(.no)])
    XCTAssertNil(signals.pending)
  }

  func testAShakeThatSpeaksWaitsLikeANod() {
    var signals = AnswerSignals(confirmDelay: 1.2)
    XCTAssertEqual(signals.handle(.no, at: 10, noSpeaks: true), [.arm(.no)])
    XCTAssertEqual(signals.tick(at: 11.2), .commit(.no))
  }

  // MARK: - Blinks

  func testOneBlinkIsYes() {
    var signals = AnswerSignals(confirmDelay: 1.2)
    XCTAssertEqual(signals.handle(.blink, at: 10, noSpeaks: true), [.arm(.yes)])
    XCTAssertEqual(signals.tick(at: 11.2), .commit(.yes))
  }

  func testTwoBlinksAreNoAndTheWaitStartsFromTheSecond() {
    var signals = AnswerSignals(confirmDelay: 1.2)
    _ = signals.handle(.blink, at: 10, noSpeaks: true)
    XCTAssertEqual(signals.handle(.blink, at: 10.8, noSpeaks: true), [.arm(.no)])
    XCTAssertNil(signals.tick(at: 11.3))
    XCTAssertEqual(signals.tick(at: 12.0), .commit(.no))
  }

  func testThreeBlinksTakeItBack() {
    var signals = AnswerSignals()
    _ = signals.handle(.blink, at: 10, noSpeaks: true)
    _ = signals.handle(.blink, at: 10.8, noSpeaks: true)
    XCTAssertEqual(signals.handle(.blink, at: 11.6, noSpeaks: true), [.cancel])
    XCTAssertNil(signals.tick(at: 14))
  }

  func testTwoBlinksMoveToTheNextReplyWhenNoSaysNothing() {
    var signals = AnswerSignals()
    _ = signals.handle(.blink, at: 10, noSpeaks: false)
    XCTAssertEqual(signals.handle(.blink, at: 10.8, noSpeaks: false), [.cancel, .commit(.no)])
    XCTAssertNil(signals.tick(at: 14))
  }

  func testAnAnswerFoundLongOverdueIsDroppedNotSaid() {
    // The camera stopped delivering frames while a yes was waiting; it comes back much later.
    var signals = AnswerSignals(confirmDelay: 1.2)
    _ = signals.handle(.yes, at: 10, noSpeaks: true)
    XCTAssertEqual(signals.tick(at: 50), .cancel)
    XCTAssertNil(signals.pending)
    XCTAssertNil(signals.tick(at: 51))
  }

  func testResettingDropsAnAnswerThatWasWaiting() {
    var signals = AnswerSignals()
    _ = signals.handle(.yes, at: 10, noSpeaks: true)
    signals.reset()
    XCTAssertNil(signals.tick(at: 14))
  }
}
