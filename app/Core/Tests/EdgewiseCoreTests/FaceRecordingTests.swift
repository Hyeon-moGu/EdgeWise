import EdgewiseCore
import XCTest

final class FaceRecordingTests: XCTestCase {
  func testALineBecomesAReadingAndTheHeaderIsSkipped() {
    let text = """
    time,pitch,yaw,tracked
    100.0000,0.10000,-0.05000,1
    100.0167,0.00000,0.00000,0
    100.03
    """
    let samples = FaceRecording.parse(text)
    XCTAssertEqual(samples, [
      FaceSample(time: 100, pitch: 0.1, yaw: -0.05, tracked: true),
      FaceSample(time: 100.0167, pitch: 0, yaw: 0, tracked: false),
    ])
  }

  func testAnOlderRecordingWithAFifthColumnStillReads() {
    let text = """
    time,pitch,yaw,eyesClosed,tracked
    100.0000,0.10000,-0.05000,0.120,1
    100.0167,0.00000,0.00000,0.000,0
    """
    XCTAssertEqual(FaceRecording.parse(text), [
      FaceSample(time: 100, pitch: 0.1, yaw: -0.05, tracked: true),
      FaceSample(time: 100.0167, pitch: 0, yaw: 0, tracked: false),
    ])
  }

  func testARecordedNodIsFoundAgain() {
    // Write a made-up movement out in the recording format and read it back.
    var motion = Motion()
    motion.hold(1)
    motion.nod()
    motion.hold(1)
    motion.shake()
    motion.hold(1)
    let text = "time,pitch,yaw,tracked\n" + motion.faceSamples.map {
      String(format: "%.4f,%.5f,%.5f,1", $0.time, $0.pitch, $0.yaw)
    }.joined(separator: "\n")
    let samples = FaceRecording.parse(text)
    XCTAssertEqual(samples.count, motion.samples.count)
    let found = FaceRecording.headGestures(in: samples, thresholdDegrees: 7)
    XCTAssertEqual(found.map(\.gesture), [.nod, .shake])

    let summary = FaceRecording.summary(of: samples)
    XCTAssertEqual(summary?.readingsPerSecond ?? 0, 60, accuracy: 1)
    XCTAssertEqual(summary?.tracked, 1)
    XCTAssertEqual(summary?.pitchRange ?? 0, 15, accuracy: 0.5)
  }
}

/// Replays a recording made on a device. Skipped unless FACE_CSV names a file:
///
///   FACE_CSV=/path/to/recording.csv swift test --filter RecordedFaceTests
///
/// It asserts nothing; it prints what the recognisers make of the recording at several
/// thresholds, which is what the thresholds are chosen from.
final class RecordedFaceTests: XCTestCase {
  func testReplay() throws {
    guard let path = ProcessInfo.processInfo.environment["FACE_CSV"] else {
      throw XCTSkip("Set FACE_CSV to a recording made with -recordface.")
    }
    let samples = FaceRecording.parse(try String(contentsOfFile: path, encoding: .utf8))
    guard let summary = FaceRecording.summary(of: samples) else {
      return XCTFail("No readings in \(path)")
    }
    print(String(format: "[replay] %.1f s, %.0f readings a second, face in view %.0f%%",
                 summary.seconds, summary.readingsPerSecond, summary.tracked * 100))
    print(String(format: "[replay] head moved over %.0f° up-down and %.0f° left-right",
                 summary.pitchRange, summary.yawRange))

    for degrees in [4.0, 6, 8, 10, 12] {
      let found = FaceRecording.headGestures(in: samples, thresholdDegrees: degrees)
      let nods = found.filter { $0.gesture == .nod }.count
      let line = found.map { String(format: "%@ %.1fs", $0.gesture == .nod ? "nod" : "shake", $0.time) }
      print(String(format: "[replay] threshold %2.0f°: %d nods, %d shakes  %@", degrees, nods,
                   found.count - nods, line.joined(separator: ", ")))
    }

    // The whole path, as if a yes-or-no question were on screen the whole time, and then as
    // if some other remark were: one reply offered at a time, then "None of these".
    let start = samples.first?.time ?? 0
    let screens: [(String, GestureSelection.Targets)] = [
      ("yes-or-no", .init(ids: ["YES", "NO", "ask", "unsure", "none"], replyCount: 4,
                          yes: "YES", no: "NO", immediate: ["none"])),
      ("one at a time", .init(ids: ["first", "second", "ask", "other", "none"], replyCount: 4,
                              immediate: ["none"])),
    ]
    for (name, targets) in screens {
      print("[replay] as \(name):")
      var processor = FaceSignalProcessor(confirmDelay: 1.6)
      processor.setTargets(targets)
      for sample in samples {
        for event in processor.process(sample, open: true).events {
          print(String(format: "[replay] %6.1fs  %@", sample.time - start,
                       String(describing: event)))
          // A choice was made: the next remark puts the same screen up again.
          if case .select = event { processor.setTargets(.init()); processor.setTargets(targets) }
        }
      }
    }
  }
}
