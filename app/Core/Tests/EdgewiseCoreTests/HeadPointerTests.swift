import EdgewiseCore
import XCTest

final class HeadPointerTests: XCTestCase {
  private func rad(_ degrees: Double) -> Double { degrees * .pi / 180 }

  /// Top-left pose 8 degrees up and 10 to one side; bottom-right the opposite.
  private var calibration: PointerCalibration {
    PointerCalibration.from(topLeft: (rad(8), rad(10)), bottomRight: (rad(-8), rad(-10)))!
  }

  private func hold(_ pointer: inout HeadPointer, pitch: Double, yaw: Double, from start: Double,
                    for seconds: Double) -> Int? {
    var tile: Int?
    var time = start
    while time < start + seconds {
      tile = pointer.add(time: time, pitch: rad(pitch), yaw: rad(yaw))
      time += 1.0 / 60
    }
    return tile
  }

  func testTwoPosesTooCloseTogetherAreNotACalibration() {
    XCTAssertNil(PointerCalibration.from(topLeft: (rad(1), rad(10)), bottomRight: (rad(-1), rad(-10))))
    XCTAssertNil(PointerCalibration.from(topLeft: (rad(8), rad(1)), bottomRight: (rad(-8), rad(0))))
  }

  func testEachCornerLightsItsTile() {
    var pointer = HeadPointer(calibration: calibration)
    XCTAssertEqual(hold(&pointer, pitch: 8, yaw: 10, from: 0, for: 0.5), 0)
    XCTAssertEqual(hold(&pointer, pitch: 8, yaw: -10, from: 1, for: 0.5), 1)
    XCTAssertEqual(hold(&pointer, pitch: -8, yaw: 10, from: 2, for: 0.5), 2)
    XCTAssertEqual(hold(&pointer, pitch: -8, yaw: -10, from: 3, for: 0.5), 3)
    XCTAssertNil(hold(&pointer, pitch: 0, yaw: 0, from: 4, for: 0.5))
  }

  func testTheSignsComeFromTheCalibrationNotFromAnAssumption() {
    // On another device a turn to the left may read as negative: the calibration says so.
    let flipped = PointerCalibration.from(topLeft: (rad(-8), rad(-10)), bottomRight: (rad(8), rad(10)))
    var pointer = HeadPointer(calibration: flipped)
    XCTAssertEqual(hold(&pointer, pitch: -8, yaw: -10, from: 0, for: 0.5), 0)
  }

  func testMovingTheHeadAsMuchAsWhileReadingLightsNothing() {
    // A third of the way toward a corner: the kind of movement measured while reading tiles.
    var pointer = HeadPointer(calibration: calibration)
    XCTAssertNil(hold(&pointer, pitch: 3, yaw: 3, from: 0, for: 1))
    XCTAssertNil(hold(&pointer, pitch: -3, yaw: -3, from: 1, for: 1))
  }

  func testATileLightsOnlyAfterAMomentAndThenStaysThroughSmallMovements() {
    var pointer = HeadPointer(calibration: calibration)
    XCTAssertNil(hold(&pointer, pitch: 8, yaw: 10, from: 0, for: 0.15))
    XCTAssertEqual(hold(&pointer, pitch: 8, yaw: 10, from: 0.15, for: 0.3), 0)
    // Coming back part of the way does not put it out.
    XCTAssertEqual(hold(&pointer, pitch: 3.5, yaw: 4, from: 0.45, for: 1), 0)
  }

  func testTheTileBeforeANodIsRemembered() {
    var pointer = HeadPointer(calibration: calibration)
    _ = hold(&pointer, pitch: 8, yaw: 10, from: 0, for: 1)
    _ = hold(&pointer, pitch: -8, yaw: -10, from: 1, for: 1)
    XCTAssertEqual(pointer.tile(at: 0.9), 0)
    XCTAssertEqual(pointer.tile(at: 1.9), 3)
    XCTAssertNil(pointer.tile(at: 0.1))
  }

  func testThePoseHeldBeforeAMomentIsItsAverage() throws {
    var pointer = HeadPointer()
    _ = hold(&pointer, pitch: 6, yaw: -4, from: 0, for: 1)
    let pose = try XCTUnwrap(pointer.pose(before: 0.9))
    XCTAssertEqual(pose.pitch, rad(6), accuracy: 1e-9)
    XCTAssertEqual(pose.yaw, rad(-4), accuracy: 1e-9)
  }
}

/// Setting up pointing and choosing a tile by pointing and nodding, from head movement.
final class PointAndNodTests: XCTestCase {
  private let tiles = ["tile-0|Pizza.", "tile-1|Salad.", "tile-2|What time?", "tile-3|Not sure."]

  private func calibrate(_ processor: inout FaceSignalProcessor, motion: inout Motion)
    -> [FaceSignalProcessor.CalibrationUpdate] {
    processor.startCalibration()
    motion.hold(1)
    motion.move(pitch: 8, yaw: 10, over: 0.4)
    motion.hold(0.6)
    motion.nod()
    motion.hold(0.8)
    motion.move(pitch: -8, yaw: -10, over: 0.5)
    motion.hold(0.6)
    motion.nod()
    motion.hold(0.8)
    motion.move(pitch: 0, yaw: 0, over: 0.4)
    motion.hold(1)
    var updates: [FaceSignalProcessor.CalibrationUpdate] = []
    for sample in motion.faceSamples {
      if let update = processor.process(sample, open: true).calibration { updates.append(update) }
    }
    return updates
  }

  func testTwoNodsAtTheCornersSetUpPointing() {
    var processor = FaceSignalProcessor(confirmDelay: 1.2)
    var motion = Motion()
    let updates = calibrate(&processor, motion: &motion)
    XCTAssertEqual(updates.count, 2)
    XCTAssertEqual(updates.first, .step(1))
    guard case let .done(made)? = updates.last else { return XCTFail("not set up: \(updates)") }
    XCTAssertEqual(made.halfPitch, 8 * .pi / 180, accuracy: 1.5 * .pi / 180)
    XCTAssertEqual(made.halfYaw, 10 * .pi / 180, accuracy: 1.5 * .pi / 180)
    XCTAssertNil(processor.calibrationStep)
  }

  func testPointingAtATileAndNoddingSaysThatTile() {
    var processor = FaceSignalProcessor(confirmDelay: 1.2)
    var motion = Motion()
    _ = calibrate(&processor, motion: &motion)
    let calibrated = motion.samples.count
    processor.setTargets(.init(ids: tiles, replyCount: 4, tiles: tiles))

    // Turn toward the bottom-left tile, hold, nod.
    motion.move(pitch: -8, yaw: 10, over: 0.4)
    motion.hold(0.8)
    motion.nod()
    motion.hold(2)
    var events: [GestureSelection.Event] = []
    var lit: Set<Int> = []
    for sample in motion.faceSamples.dropFirst(calibrated) {
      events += processor.process(sample, open: true).events
      if let tile = processor.pointedTile { lit.insert(tile) }
    }
    XCTAssertTrue(lit.contains(2))
    XCTAssertEqual(events, [.armed("tile-2|What time?"), .select("tile-2|What time?")])
  }

  func testNoddingAtTheMiddleStillAnswersAYesOrNoQuestion() {
    var processor = FaceSignalProcessor(confirmDelay: 1.2)
    var motion = Motion()
    _ = calibrate(&processor, motion: &motion)
    let calibrated = motion.samples.count
    let yesNo = ["tile-0|Yes.", "tile-1|No.", "tile-2|Why?", "tile-3|Later."]
    processor.setTargets(.init(ids: yesNo, replyCount: 4, yes: yesNo[0], no: yesNo[1],
                               tiles: yesNo))
    motion.hold(0.5)
    motion.shake()
    motion.hold(2)
    var events: [GestureSelection.Event] = []
    for sample in motion.faceSamples.dropFirst(calibrated) {
      events += processor.process(sample, open: true).events
    }
    XCTAssertEqual(events, [.armed("tile-1|No."), .select("tile-1|No.")])
  }

  func testCornersTooCloseTogetherStartTheSetUpAgain() {
    var processor = FaceSignalProcessor()
    processor.startCalibration()
    var motion = Motion()
    motion.hold(1)
    motion.nod()
    motion.hold(1)
    motion.nod()
    motion.hold(1)
    var updates: [FaceSignalProcessor.CalibrationUpdate] = []
    for sample in motion.faceSamples {
      if let update = processor.process(sample, open: true).calibration { updates.append(update) }
    }
    XCTAssertEqual(updates, [.step(1), .failed])
    XCTAssertEqual(processor.calibrationStep, 0)
    XCTAssertNil(processor.calibration)
  }
}
