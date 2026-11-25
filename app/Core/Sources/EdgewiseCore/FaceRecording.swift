import Foundation

/// Face readings recorded on a device (debug builds launched with `-recordface`), so real
/// movements can be run through the recognisers on a Mac. One line per reading:
/// `time,pitch,yaw,tracked`, angles in radians, tracked as 1 or 0. Recordings made before
/// 2026-11-25 have a fifth column before the last; it is skipped.
public enum FaceRecording {
  public static func parse(_ text: String) -> [FaceSample] {
    text.split(whereSeparator: \.isNewline).compactMap { line in
      let fields = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
      guard fields.count >= 4, let time = Double(fields[0]), let pitch = Double(fields[1]),
            let yaw = Double(fields[2]), let tracked = fields.last else {
        return nil  // the header, or a line cut short when recording stopped
      }
      return FaceSample(time: time, pitch: pitch, yaw: yaw, tracked: tracked == "1")
    }
  }

  /// What a recording contains, for a first look before tuning anything.
  public struct Summary: Equatable, Sendable {
    public let seconds: Double
    public let readingsPerSecond: Double
    /// Share of readings with a face in view, 0 to 1.
    public let tracked: Double
    /// Range of each head angle over the recording, in degrees.
    public let pitchRange: Double
    public let yawRange: Double
  }

  public static func summary(of samples: [FaceSample]) -> Summary? {
    guard let first = samples.first, let last = samples.last, samples.count > 1 else {
      return nil
    }
    let seen = samples.filter(\.tracked)
    func range(_ values: [Double]) -> Double {
      guard let low = values.min(), let high = values.max() else { return 0 }
      return (high - low) * 180 / .pi
    }
    let seconds = last.time - first.time
    return Summary(seconds: seconds,
                   readingsPerSecond: seconds > 0 ? Double(samples.count - 1) / seconds : 0,
                   tracked: Double(seen.count) / Double(samples.count),
                   pitchRange: range(seen.map(\.pitch)),
                   yawRange: range(seen.map(\.yaw)))
  }

  /// The nods and shakes the recogniser finds at a given threshold, with when they happened
  /// (seconds from the start of the recording).
  public static func headGestures(in samples: [FaceSample], thresholdDegrees: Double)
    -> [(time: Double, gesture: HeadGestureRecognizer.Gesture)] {
    guard let start = samples.first?.time else { return [] }
    var recognizer = HeadGestureRecognizer(threshold: thresholdDegrees * .pi / 180)
    var found: [(Double, HeadGestureRecognizer.Gesture)] = []
    for sample in samples {
      guard sample.tracked else {
        recognizer.reset()
        continue
      }
      if let gesture = recognizer.add(time: sample.time, pitch: sample.pitch, yaw: sample.yaw) {
        found.append((sample.time - start, gesture))
      }
    }
    return found
  }
}
