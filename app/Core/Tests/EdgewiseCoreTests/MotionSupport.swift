import EdgewiseCore
import Foundation

/// Head movements made up sample by sample, 60 a second, the rate the face tracker reports.
struct Motion {
  private(set) var samples: [(time: TimeInterval, pitch: Double, yaw: Double)] = []
  private var time: TimeInterval = 0
  private var pitch = 0.0
  private var yaw = 0.0

  static func degrees(_ value: Double) -> Double { value * .pi / 180 }

  /// Moves steadily to the given angles (in degrees) over `seconds`.
  mutating func move(pitch newPitch: Double? = nil, yaw newYaw: Double? = nil, over seconds: Double) {
    let targetPitch = newPitch.map(Self.degrees) ?? pitch
    let targetYaw = newYaw.map(Self.degrees) ?? yaw
    let steps = max(1, Int((seconds * 60).rounded()))
    let (fromPitch, fromYaw) = (pitch, yaw)
    for step in 1 ... steps {
      let fraction = Double(step) / Double(steps)
      time += 1.0 / 60
      samples.append((time, fromPitch + (targetPitch - fromPitch) * fraction,
                      fromYaw + (targetYaw - fromYaw) * fraction))
    }
    pitch = targetPitch
    yaw = targetYaw
  }

  mutating func hold(_ seconds: Double) { move(over: seconds) }

  mutating func nod(by degrees: Double = 15, each seconds: Double = 0.22) {
    let rest = pitch * 180 / .pi
    move(pitch: rest - degrees, over: seconds)
    move(pitch: rest, over: seconds)
  }

  /// The same movement as face readings, eyes open.
  var faceSamples: [FaceSample] {
    samples.map { FaceSample(time: $0.time, pitch: $0.pitch, yaw: $0.yaw, eyesClosed: 0.05,
                             tracked: true) }
  }

  mutating func shake(by degrees: Double = 15, half seconds: Double = 0.18) {
    let rest = yaw * 180 / .pi
    move(yaw: rest - degrees, over: seconds)
    move(yaw: rest + degrees, over: seconds * 1.7)
    move(yaw: rest, over: seconds)
  }

  func gestures(threshold: Double = HeadGestureRecognizer.defaultThreshold)
    -> [HeadGestureRecognizer.Gesture] {
    var recognizer = HeadGestureRecognizer(threshold: threshold)
    return samples.compactMap { recognizer.add(time: $0.time, pitch: $0.pitch, yaw: $0.yaw) }
  }
}
