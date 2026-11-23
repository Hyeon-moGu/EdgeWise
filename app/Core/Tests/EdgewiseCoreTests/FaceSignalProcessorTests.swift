import EdgewiseCore
import XCTest

/// The whole path from head movement to "say this", run on made-up movements.
final class FaceSignalProcessorTests: XCTestCase {
  private let buttons = ["rail-help", "rail-listen", "rail-more"]

  private func yesNoTargets() -> GestureSelection.Targets {
    .init(ids: ["tile-0", "tile-1", "tile-2", "tile-3"] + buttons, replyCount: 4,
          yes: "tile-0", no: "tile-1")
  }

  /// Feeds the movement and returns everything that happened, in order.
  private func run(_ motion: Motion, targets: GestureSelection.Targets,
                   open: (TimeInterval) -> Bool = { _ in true },
                   processor: FaceSignalProcessor = FaceSignalProcessor(confirmDelay: 1.2))
    -> [GestureSelection.Event] {
    var processor = processor
    processor.setTargets(targets)
    return motion.faceSamples.flatMap { processor.process($0, open: open($0.time)).events }
  }

  func testANodAnswersAYesOrNoQuestion() {
    var motion = Motion()
    motion.hold(1.5)
    motion.nod()
    motion.hold(2)
    XCTAssertEqual(run(motion, targets: yesNoTargets()), [.armed("tile-0"), .select("tile-0")])
  }

  func testAShakeAnswersNo() {
    var motion = Motion()
    motion.hold(1.5)
    motion.shake()
    motion.hold(2)
    XCTAssertEqual(run(motion, targets: yesNoTargets()), [.armed("tile-1"), .select("tile-1")])
  }

  func testAShakeInTimeTakesANodBack() {
    var motion = Motion()
    motion.hold(1.5)
    motion.nod()
    motion.hold(0.3)
    motion.shake()
    motion.hold(2)
    XCTAssertEqual(run(motion, targets: yesNoTargets()), [.armed("tile-0"), .cancelled])
  }

  func testAfterTheUserHasSpokenANodDoesNotCallForHelp() {
    // Only the buttons are on screen, Help first. This used to say the help phrase.
    var motion = Motion()
    motion.hold(1.5)
    motion.nod()
    motion.hold(1)
    motion.nod()
    motion.hold(2)
    XCTAssertEqual(run(motion, targets: .init(ids: buttons, replyCount: 0)), [])
  }

  func testANodWhileTheOtherPersonIsTalkingIsNotAnAnswer() {
    var motion = Motion()
    motion.hold(1.5)
    motion.nod()
    motion.hold(2)
    XCTAssertEqual(run(motion, targets: yesNoTargets(), open: { _ in false }), [])
  }

  func testAnAnswerWaitingWhenTheOtherPersonStartsTalkingIsDropped() {
    var motion = Motion()
    motion.hold(1.5)
    motion.nod()
    motion.hold(2)
    // The nod ends at about 1.94 s; they start talking at 2.4 s, before the countdown ends.
    XCTAssertEqual(run(motion, targets: yesNoTargets(), open: { $0 < 2.4 }),
                   [.armed("tile-0"), .cancelled])
  }

  func testLosingSightOfTheFaceDropsAnAnswerThatWasWaiting() {
    var motion = Motion()
    motion.hold(1.5)
    motion.nod()
    motion.hold(0.3)
    var processor = FaceSignalProcessor(confirmDelay: 1.2)
    processor.setTargets(yesNoTargets())
    var events = motion.faceSamples.flatMap { processor.process($0, open: true).events }
    let lost = FaceSample(time: 2.3, pitch: 0, yaw: 0, eyesClosed: 0, tracked: false)
    events += processor.process(lost, open: true).events
    XCTAssertEqual(events, [.armed("tile-0"), .cancelled])
    XCTAssertNil(processor.selection.pending)
  }

  func testAFacePointingNearlyStraightUpIsNotRead() {
    // Lying back under the device: left-right cannot be told from noise at that angle.
    var processor = FaceSignalProcessor()
    processor.setTargets(yesNoTargets())
    let steep = FaceSample(time: 1, pitch: 80 * .pi / 180, yaw: 0, eyesClosed: 0, tracked: true)
    XCTAssertEqual(processor.process(steep, open: true).events, [])
    XCTAssertTrue(processor.isSteep)
    let fine = FaceSample(time: 1.1, pitch: 0.1, yaw: 0, eyesClosed: 0, tracked: true)
    _ = processor.process(fine, open: true)
    XCTAssertFalse(processor.isSteep)
  }

  func testTwoDeliberateBlinksAnswerNo() {
    var processor = FaceSignalProcessor(method: .blinks, confirmDelay: 1.2)
    processor.setTargets(yesNoTargets())
    var events: [GestureSelection.Event] = []
    var time = 0.0
    func feed(closed: Double, for seconds: Double) {
      for _ in 0 ..< Int(seconds * 60) {
        time += 1.0 / 60
        let sample = FaceSample(time: time, pitch: 0, yaw: 0, eyesClosed: closed, tracked: true)
        events += processor.process(sample, open: true).events
      }
    }
    feed(closed: 0.05, for: 1.5)
    feed(closed: 0.95, for: 0.6)
    feed(closed: 0.05, for: 0.3)
    feed(closed: 0.95, for: 0.6)
    feed(closed: 0.05, for: 2)
    XCTAssertEqual(events, [.armed("tile-0"), .armed("tile-1"), .select("tile-1")])
  }
}
