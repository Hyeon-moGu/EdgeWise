import EdgewiseCore
import XCTest

final class HeadGestureTests: XCTestCase {
  func testANodIsYes() {
    var motion = Motion()
    motion.hold(1)
    motion.nod()
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [.nod])
  }

  func testAShakeIsNo() {
    var motion = Motion()
    motion.hold(1)
    motion.move(yaw: -15, over: 0.18)
    motion.move(yaw: 15, over: 0.3)
    motion.move(yaw: 0, over: 0.18)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [.shake])
  }

  func testAShakeWithAnExtraSwingIsStillOneNo() {
    var motion = Motion()
    motion.hold(1)
    motion.move(yaw: -15, over: 0.15)
    motion.move(yaw: 15, over: 0.25)
    motion.move(yaw: -15, over: 0.25)
    motion.move(yaw: 0, over: 0.15)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [.shake])
  }

  func testSeveralBobsNeverLookLikeAShake() {
    var motion = Motion()
    motion.hold(1)
    motion.nod()
    motion.nod()
    motion.nod()
    motion.hold(1)
    let found = motion.gestures()
    XCTAssertFalse(found.isEmpty)
    XCTAssertTrue(found.allSatisfy { $0 == .nod })
  }

  func testLookingAtTheOtherPersonAndBackIsNotAShake() {
    // One turn to the side and back: what happens all the time in a conversation.
    var motion = Motion()
    motion.hold(1)
    motion.move(yaw: 25, over: 0.3)
    motion.move(yaw: 0, over: 0.3)
    motion.hold(2)
    XCTAssertEqual(motion.gestures(), [])
  }

  func testTurningAwayAndStayingIsNothingAndANodStillWorksThere() {
    var motion = Motion()
    motion.hold(1)
    motion.move(yaw: 30, over: 0.4)
    motion.hold(3)
    XCTAssertEqual(motion.gestures(), [])
    // The new position has become where the head rests.
    motion.nod()
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [.nod])
  }

  func testLookingDownSlowlyIsNotANod() {
    var motion = Motion()
    motion.hold(1)
    motion.move(pitch: -20, over: 1.0)
    motion.hold(2)
    motion.move(pitch: 0, over: 1.0)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [])
  }

  func testADiagonalMovementIsNeither() {
    var motion = Motion()
    motion.hold(1)
    motion.move(pitch: -15, yaw: 15, over: 0.22)
    motion.move(pitch: 0, yaw: 0, over: 0.22)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [])
  }

  func testASmallMovementIsIgnoredUnlessTheThresholdIsLowered() {
    var motion = Motion()
    motion.hold(1)
    motion.nod(by: 4)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [])
    // For someone with very little head movement the threshold is turned down.
    XCTAssertEqual(motion.gestures(threshold: Motion.degrees(2.5)), [.nod])
  }

  func testTrackerJitterIsNothing() {
    var motion = Motion()
    for index in 0 ..< 240 {
      let wobble = index.isMultiple(of: 2) ? 1.0 : -1.0
      motion.move(pitch: wobble, yaw: -wobble, over: 1.0 / 60)
    }
    XCTAssertEqual(motion.gestures(), [])
  }

  func testGlancingUpAtSomeoneAndBackIsNotANod() {
    // Looking from the screen up to the person across the table and back down.
    for (degrees, seconds) in [(12.0, 0.2), (15.0, 0.3), (15.0, 0.45)] {
      var motion = Motion()
      motion.hold(1)
      motion.move(pitch: degrees, over: seconds)
      motion.move(pitch: 0, over: seconds)
      motion.hold(1)
      XCTAssertEqual(motion.gestures(), [], "\(degrees) degrees up over \(seconds) s")
    }
  }

  func testANodStillCountsAfterTheHeadHasSettledALittleToOneSide() {
    // The eyes go to another tile and the head follows by a few degrees and stays there.
    // The resting position has to follow, or the next nod starts from the wrong place.
    for shift in [5.0, 6.0, 7.0] {
      var motion = Motion()
      motion.hold(1)
      motion.move(pitch: -shift, over: 0.15)
      motion.hold(2)
      motion.nod(by: 14)
      motion.hold(1)
      XCTAssertEqual(motion.gestures(), [.nod], "after settling \(shift) degrees lower")
    }
  }

  func testALongShakeIsOneNo() {
    // Eight half-swings: someone shaking their head for emphasis.
    var motion = Motion()
    motion.hold(1)
    motion.move(yaw: -15, over: 0.15)
    for _ in 0 ..< 3 {
      motion.move(yaw: 15, over: 0.25)
      motion.move(yaw: -15, over: 0.25)
    }
    motion.move(yaw: 0, over: 0.15)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [.shake])
  }

  func testAVigorousShakeOffCentreIsOneNo() {
    // Recorded on a device: about four seconds of shaking 35 to 45 degrees, centred well to
    // one side of where the head rested. One "no", not three.
    var motion = Motion()
    motion.hold(1)
    motion.move(yaw: -9, over: 0.3)
    motion.hold(0.5)
    for (target, seconds) in [(26.0, 0.42), (-18, 0.45), (16, 0.78), (-21, 0.37), (18, 0.28),
                              (-17, 0.32), (20, 1.0), (-19, 0.35), (19, 0.25), (-20, 0.33),
                              (26, 0.25), (-24, 0.4), (1, 0.35)] {
      motion.move(yaw: target, over: seconds)
    }
    motion.hold(1.5)
    XCTAssertEqual(motion.gestures(), [.shake])
  }

  func testASlowDeliberateNodThatOvershootsOnTheWayUpCounts() {
    // Recorded on a device: down 10 degrees in 0.3 s, then up 24 in 0.8 s, past where it
    // started, then back.
    var motion = Motion()
    motion.hold(1)
    motion.move(pitch: -10, over: 0.32)
    motion.move(pitch: 14, over: 0.83)
    motion.move(pitch: 0, over: 0.58)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [.nod])
  }

  func testLookingDownAtTheScreenAndPausingIsNotANod() {
    // Down to the lower tiles, a moment's look, back up.
    var motion = Motion()
    motion.hold(1)
    motion.move(pitch: -12, over: 0.3)
    motion.hold(0.6)
    motion.move(pitch: 0, over: 0.3)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [])
  }

  func testABigTurnThatOvershootsOnTheWayBackIsNotAShake() {
    // Turning 30 degrees to look at someone, and swinging a little past centre coming back.
    var motion = Motion()
    motion.hold(1)
    motion.move(yaw: 30, over: 0.3)
    motion.move(yaw: -9, over: 0.35)
    motion.move(yaw: 0, over: 0.15)
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [])
  }

  func testAShakeRightAfterANodIsNotSwallowed() {
    // Taking a nod back must work at once.
    var motion = Motion()
    motion.hold(1)
    motion.nod()
    motion.hold(0.2)
    motion.shake()
    motion.hold(1)
    XCTAssertEqual(motion.gestures(), [.nod, .shake])
  }

  func testAnAngleThatWrapsAroundStaysContinuous() {
    var unwrapper = AngleUnwrapper()
    XCTAssertEqual(unwrapper.add(3.1), 3.1, accuracy: 1e-9)
    // -3.1 is 0.083 further round the circle, not 6.2 back.
    XCTAssertEqual(unwrapper.add(-3.1), 3.1 + (2 * .pi - 6.2), accuracy: 1e-9)
    XCTAssertEqual(unwrapper.add(-3.0), 3.1 + (2 * .pi - 6.2) + 0.1, accuracy: 1e-9)
  }
}

final class BlinkRecognizerTests: XCTestCase {
  /// Feeds eyes closed for `seconds`, then open; true if a deliberate blink was reported.
  private func blink(closedFor seconds: Double, in recognizer: inout BlinkRecognizer,
                     from start: TimeInterval = 0) -> Bool {
    var reported = false
    var time = start
    for _ in 0 ..< Int(seconds * 60) {
      time += 1.0 / 60
      reported = recognizer.add(time: time, closed: 0.95) || reported
    }
    for _ in 0 ..< 12 {
      time += 1.0 / 60
      reported = recognizer.add(time: time, closed: 0.05) || reported
    }
    return reported
  }

  func testANaturalBlinkIsIgnored() {
    var recognizer = BlinkRecognizer()
    XCTAssertFalse(blink(closedFor: 0.2, in: &recognizer))
    XCTAssertFalse(blink(closedFor: 0.35, in: &recognizer, from: 5))
  }

  func testADeliberateBlinkCounts() {
    var recognizer = BlinkRecognizer()
    XCTAssertTrue(blink(closedFor: 0.6, in: &recognizer))
  }

  func testEyesRestingShutDoNotCount() {
    var recognizer = BlinkRecognizer()
    XCTAssertFalse(blink(closedFor: 3, in: &recognizer))
  }

  func testItIsReportedOnlyWhenTheEyesOpenAgain() {
    var recognizer = BlinkRecognizer()
    var time = 0.0
    for _ in 0 ..< 48 {
      time += 1.0 / 60
      XCTAssertFalse(recognizer.add(time: time, closed: 0.95))
    }
    // Half open is not open yet: a flutter must not end the blink.
    XCTAssertFalse(recognizer.add(time: time + 0.02, closed: 0.5))
    XCTAssertTrue(recognizer.add(time: time + 0.04, closed: 0.1))
  }
}
