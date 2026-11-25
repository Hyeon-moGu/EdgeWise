import Foundation

// Recognising a nod and a shake from head angles. Everything here is plain arithmetic on
// (time, angle) samples, so it can be tested with made-up movements and no camera.

/// Follows one axis as a series of swings, measured extreme to extreme rather than from rest
/// so small quick nods count by their full size and slow drift does not matter.
public struct SwingTracker: Sendable {
  public struct Swing: Equatable, Sendable {
    /// Signed size: end minus start.
    public let delta: Double
    public let from: Double
    public let to: Double
    public let start: TimeInterval
    public let end: TimeInterval
  }

  /// A turn back of at least this much ends a swing; smaller wobbles are tracker noise.
  public var hysteresis: Double
  /// Holding still this long also ends a swing.
  public var settle: TimeInterval = 0.25

  private var anchor: (value: Double, time: TimeInterval)?
  private var peak: (value: Double, time: TimeInterval) = (0, 0)
  private var direction = 0

  public init(hysteresis: Double) {
    self.hysteresis = hysteresis
  }

  public mutating func reset() {
    anchor = nil
    direction = 0
  }

  /// Feeds one sample. Returns a swing at the moment it ends.
  public mutating func add(_ value: Double, at time: TimeInterval) -> Swing? {
    guard let start = anchor else {
      anchor = (value, time)
      return nil
    }
    if direction == 0 {
      if abs(value - start.value) >= hysteresis {
        direction = value > start.value ? 1 : -1
        peak = (value, time)
      } else {
        // Still: the next swing starts from now.
        anchor = (start.value, time)
      }
      return nil
    }
    if (value - peak.value) * Double(direction) > 0 {
      peak = (value, time)
      return nil
    }
    let turnedBack = (peak.value - value) * Double(direction) >= hysteresis
    guard turnedBack || time - peak.time >= settle else { return nil }
    let swing = Swing(delta: peak.value - start.value, from: start.value, to: peak.value,
                      start: start.time, end: peak.time)
    anchor = peak
    if turnedBack {
      direction = -direction
      peak = (value, time)
    } else {
      direction = 0
    }
    return swing
  }
}

/// Recognises a nod (yes) and a shake (no) as patterns of swings in the head's angles.
///
/// - A nod is a quick swing down then straight back up. Up then down is a glance at the
///   other person, and stopping at the bottom is looking at the screen.
/// - A shake crosses from one side past the start to the other, or swings back and forth
///   three times. Turning to look at someone reaches only one side.
/// - A movement about as large on the other axis is neither. Repeats of a gesture are the
///   same gesture, but the other gesture is never held back, so a shake can undo a nod.
public struct HeadGestureRecognizer: Sendable {
  public enum Gesture: Equatable, Sendable {
    case nod, shake
  }

  /// How big a swing must be, in radians. Smaller suits people with little movement.
  public var threshold: Double {
    didSet {
      pitch.hysteresis = Self.hysteresis(for: threshold)
      yaw.hysteresis = Self.hysteresis(for: threshold)
    }
  }

  /// Time limits for a nod; the swing back up often overshoots, so its limit is longer.
  public var longestNodSwing: TimeInterval = 0.6
  public var longestNodReturn: TimeInterval = 0.9
  public var longestNod: TimeInterval = 1.3
  /// The longest a swing of a shake, and the whole shake, may take.
  public var longestShakeSwing: TimeInterval = 1.3
  public var longestShake: TimeInterval = 2.8
  /// How long after a gesture, or its continuing movement, the same gesture does not count.
  public var quietTime: TimeInterval = 0.5
  /// The other axis may move at most this fraction of the gesture's own size.
  public var purity = 0.75

  private var pitch: SwingTracker
  private var yaw: SwingTracker
  private var lastPitchSwing: SwingTracker.Swing?
  private var yawSwings: [SwingTracker.Swing] = []
  private var nodQuietUntil: TimeInterval = 0
  private var shakeQuietUntil: TimeInterval = 0
  /// Recent angles on both axes, to check what the other axis did during a movement.
  private var recent: [Reading] = []

  private struct Reading: Sendable {
    let time: TimeInterval
    let pitch: Double
    let yaw: Double
  }

  /// About 8 degrees from one extreme to the other.
  public static let defaultThreshold = 8.0 * .pi / 180

  public init(threshold: Double = HeadGestureRecognizer.defaultThreshold) {
    self.threshold = threshold
    pitch = SwingTracker(hysteresis: Self.hysteresis(for: threshold))
    yaw = SwingTracker(hysteresis: Self.hysteresis(for: threshold))
  }

  private static func hysteresis(for threshold: Double) -> Double {
    max(0.35 * threshold, 1.2 * .pi / 180)
  }

  public mutating func reset() {
    pitch.reset()
    yaw.reset()
    lastPitchSwing = nil
    yawSwings = []
    recent = []
    nodQuietUntil = 0
    shakeQuietUntil = 0
  }

  /// Feeds one sample of the head's angles, in radians, and returns a gesture at the moment
  /// it completes. `yaw` must be continuous (see `AngleUnwrapper`).
  public mutating func add(time: TimeInterval, pitch pitchAngle: Double,
                           yaw yawAngle: Double) -> Gesture? {
    recent.append(Reading(time: time, pitch: pitchAngle, yaw: yawAngle))
    recent.removeAll { time - $0.time > longestShake + 0.5 }
    let pitchSwing = pitch.add(pitchAngle, at: time)
    let yawSwing = yaw.add(yawAngle, at: time)

    // A long shake or a string of bobs is one gesture, however long it goes on.
    if time < nodQuietUntil, pitchSwing != nil { nodQuietUntil = time + quietTime }
    // A shake's swings can each take over a second, so its quiet time is that long.
    if time < shakeQuietUntil, yawSwing != nil {
      shakeQuietUntil = time + max(quietTime, longestShakeSwing)
    }

    var found: Gesture?
    if let newest = yawSwing {
      let candidates = yawSwings + [newest]
      if time >= shakeQuietUntil, isShake(candidates) {
        shakeQuietUntil = time + max(quietTime, longestShakeSwing)
        yawSwings = []
        found = .shake
      } else {
        yawSwings = Array(candidates.suffix(2))
      }
    }
    if let second = pitchSwing {
      if found == nil, let first = lastPitchSwing, time >= nodQuietUntil, isNod(first, second) {
        nodQuietUntil = time + quietTime
        lastPitchSwing = nil
        found = .nod
      } else {
        lastPitchSwing = second
      }
    }
    return found
  }

  private func isNod(_ down: SwingTracker.Swing, _ up: SwingTracker.Swing) -> Bool {
    guard down.delta <= -threshold, up.delta >= 0.5 * -down.delta,
          up.start == down.end,
          down.end - down.start <= longestNodSwing, up.end - up.start <= longestNodReturn,
          up.end - down.start <= longestNod else { return false }
    return range(\.yaw, from: down.start, to: up.end) <= -down.delta * purity
  }

  private func isShake(_ swings: [SwingTracker.Swing]) -> Bool {
    guard swings.count >= 2 else { return false }
    let pair = Array(swings.suffix(2))
    if isCrossingShake(pair[0], pair[1]) { return true }
    guard swings.count == 3 else { return false }
    return isBackAndForth(swings[0], swings[1], swings[2])
  }

  /// Out to one side, then past the start to the other by a comparable amount.
  private func isCrossingShake(_ first: SwingTracker.Swing, _ second: SwingTracker.Swing)
    -> Bool {
    guard alternate([first, second]), abs(first.delta) >= threshold * 0.6,
          abs(second.delta) >= threshold else { return false }
    let out = abs(first.delta)
    let past = abs(second.delta) - out
    guard past >= threshold * 0.3, min(out, past) >= 0.4 * max(out, past) else { return false }
    return pure([first, second])
  }

  /// Three swings back and forth, the middle one full size: a vigorous shake.
  private func isBackAndForth(_ first: SwingTracker.Swing, _ middle: SwingTracker.Swing,
                              _ last: SwingTracker.Swing) -> Bool {
    let swings = [first, middle, last]
    guard alternate(swings), abs(middle.delta) >= threshold,
          min(abs(first.delta), abs(last.delta)) >= 0.4 * abs(middle.delta) else {
      return false
    }
    return pure(swings)
  }

  /// Swings that follow on without a pause, alternate in direction and are quick enough.
  private func alternate(_ swings: [SwingTracker.Swing]) -> Bool {
    for (a, b) in zip(swings, swings.dropFirst()) {
      guard a.delta * b.delta < 0, b.start == a.end else { return false }
    }
    guard let first = swings.first, let last = swings.last,
          last.end - first.start <= longestShake else { return false }
    return swings.allSatisfy { $0.end - $0.start <= longestShakeSwing }
  }

  /// The head moved up and down clearly less than it swung from side to side.
  private func pure(_ swings: [SwingTracker.Swing]) -> Bool {
    guard let first = swings.first, let last = swings.last else { return false }
    let smallest = swings.map { abs($0.delta) }.min() ?? 0
    return range(\.pitch, from: first.start, to: last.end) <= smallest * purity
  }

  /// How far an axis moved, extreme to extreme, during a stretch of time.
  private func range(_ axis: KeyPath<Reading, Double>, from start: TimeInterval,
                     to end: TimeInterval) -> Double {
    let values = recent.filter { $0.time >= start && $0.time <= end }.map { $0[keyPath: axis] }
    guard let low = values.min(), let high = values.max() else { return 0 }
    return high - low
  }
}

/// Turns an angle that jumps between -pi and pi into one that changes smoothly, so a head
/// facing backwards in the tracker's coordinates does not look as if it spun around.
public struct AngleUnwrapper: Sendable {
  private var last: Double?
  private var total = 0.0

  public init() {}

  public mutating func reset() {
    last = nil
    total = 0
  }

  public mutating func add(_ angle: Double) -> Double {
    guard let previous = last else {
      last = angle
      total = angle
      return total
    }
    var step = angle - previous
    while step > .pi { step -= 2 * .pi }
    while step < -.pi { step += 2 * .pi }
    last = angle
    total += step
    return total
  }
}
