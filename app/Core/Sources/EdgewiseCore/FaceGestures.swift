import Foundation

// Recognising a nod, a shake and a deliberate blink from numbers a face tracker reports many
// times a second. Everything here is plain arithmetic on (time, angle) samples, so it can be
// tested on a Mac with made-up movements and needs no camera.

/// Finds an "excursion" on one axis: the value leaves where it was resting, and comes back
/// soon after. A nod is one on the up-down axis; a shake is two opposite ones on the
/// left-right axis.
///
/// Where the head rests is followed slowly, so sitting differently or looking at another
/// part of the screen does not count as a movement, and a slow turn (to look at someone) is
/// not mistaken for a quick deliberate one.
public struct ExcursionDetector: Sendable {
  public struct Excursion: Equatable, Sendable {
    /// +1 or -1: which way the value went.
    public let direction: Int
    /// How far it went from rest, as a positive number.
    public let peak: Double
    public let start: TimeInterval
    public let end: TimeInterval
  }

  /// How far from rest counts as having moved. Within half of this the value is "at rest".
  public var threshold: Double
  /// Out and back must take no longer than this; anything slower is not a gesture.
  public var longest: TimeInterval = 1.2
  /// How quickly the resting position follows slow drift (time constant, seconds).
  public var drift: TimeInterval = 0.4

  private enum Phase: Sendable {
    case rest
    case out(direction: Int)
    /// Moved away and stayed: wait for the resting position to catch up.
    case settling
  }

  private var phase = Phase.rest
  private var baseline: Double?
  private var lastTime: TimeInterval = 0
  private var lastRest: TimeInterval = 0
  private var leftRest: TimeInterval = 0
  private var peak = 0.0

  public init(threshold: Double) {
    self.threshold = threshold
  }

  /// How far the latest value was from rest (signed), for checking the other axis.
  public private(set) var deviation = 0.0

  public mutating func reset() {
    phase = .rest
    baseline = nil
    deviation = 0
  }

  /// Feeds one sample. Returns an excursion at the moment it completes.
  public mutating func add(_ value: Double, at time: TimeInterval) -> Excursion? {
    guard let base = baseline else {
      baseline = value
      lastTime = time
      lastRest = time
      return nil
    }
    let elapsed = max(time - lastTime, 0)
    lastTime = time
    let follow = 1 - exp(-elapsed / drift)
    deviation = value - base

    switch phase {
    case .rest:
      if abs(deviation) < threshold / 2 {
        baseline = base + deviation * follow
        lastRest = time
      } else if abs(deviation) >= threshold {
        phase = .out(direction: deviation > 0 ? 1 : -1)
        peak = deviation
        leftRest = lastRest
      } else {
        // Between rest and "moved": the head has settled a little to one side, as it does
        // when the eyes go to another tile. Rest follows, but slowly, so the start of a real
        // movement is not absorbed. Without this the resting position stayed wrong and the
        // next nod was missed.
        baseline = base + deviation * (1 - exp(-elapsed / (drift * 2.5)))
      }
      return nil

    case let .out(direction):
      if deviation * Double(direction) > peak * Double(direction) { peak = deviation }
      if time - leftRest > longest {
        phase = .settling
        return nil
      }
      if abs(deviation) < threshold / 2 {
        // Back where it started.
        phase = .rest
        lastRest = time
        return Excursion(direction: direction, peak: abs(peak), start: leftRest, end: time)
      }
      if deviation * Double(direction) <= -threshold {
        // Went straight through to the other side (a fast shake seen at a low frame rate).
        let done = Excursion(direction: direction, peak: abs(peak), start: leftRest, end: time)
        phase = .out(direction: -direction)
        peak = deviation
        leftRest = time
        return done
      }
      return nil

    case .settling:
      // The head has moved somewhere and stayed there: make that the new resting position.
      baseline = base + deviation * follow
      if abs(value - (baseline ?? value)) < threshold / 2 {
        phase = .rest
        lastRest = time
      }
      return nil
    }
  }
}

/// Follows one axis (up-down or left-right) as a series of swings: from where a movement
/// starts to where it turns back or stops. A swing is measured from extreme to extreme, not
/// from a resting position, so small quick nods (5 degrees each way, a fifth of a second
/// apart) count by their full size, and a head that has drifted a little does not shift
/// what counts.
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
        // Still: the swing that follows starts from here and now.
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

/// Recognises a nod (yes) and a shake (no) from the head's up-down and left-right angles,
/// as patterns of swings (see `SwingTracker`).
///
/// - A nod is a quick swing down followed at once by a swing back up. Up and then down does
///   not count: glancing up at the person across the table and back is exactly that
///   movement. Stopping at the bottom does not count either: that is looking down at the
///   screen.
/// - A shake is either a swing to one side and then past the starting point to the other,
///   or three swings back and forth, within a few seconds, so slow and vigorous shakes both
///   count. Turning to look at someone and back reaches only one side, and is not a shake.
/// - A movement that goes about as far on the other axis is neither.
/// - More bobs right after a nod are the same nod, and more swings after a shake are the
///   same shake. The other gesture is never held back, so a shake can take a nod back at once.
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

  /// The swing down of a nod takes no longer than this; the swing back up, which often
  /// overshoots, no longer than `longestNodReturn`; the whole nod no longer than `longestNod`.
  /// Measured: one deliberate nod went down 10 degrees in 0.3 s and up 24 in 0.8 s.
  public var longestNodSwing: TimeInterval = 0.6
  public var longestNodReturn: TimeInterval = 0.9
  public var longestNod: TimeInterval = 1.3
  /// Each swing of a shake, and the whole shake.
  public var longestShakeSwing: TimeInterval = 1.3
  public var longestShake: TimeInterval = 2.8
  /// After a gesture, the same gesture does not count again for this long, and for as long
  /// as the same movement carries on.
  public var quietTime: TimeInterval = 0.5
  /// The other axis may move at most this fraction of the gesture's own size.
  public var purity = 0.75

  private var pitch: SwingTracker
  private var yaw: SwingTracker
  private var lastPitchSwing: SwingTracker.Swing?
  /// The last two left-right swings, oldest first.
  private var yawSwings: [SwingTracker.Swing] = []
  private var nodQuietUntil: TimeInterval = 0
  private var shakeQuietUntil: TimeInterval = 0
  /// When the gesture last reported began: for a nod, the start of its swing down.
  public private(set) var lastGestureStart: TimeInterval = 0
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

  /// Feeds one sample of the head's angles in radians. `yaw` must be continuous (see
  /// `AngleUnwrapper`). Returns a gesture at the moment it completes.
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
        lastGestureStart = candidates.suffix(3).first?.start ?? time
        yawSwings = []
        found = .shake
      } else {
        yawSwings = Array(candidates.suffix(2))
      }
    }
    if let second = pitchSwing {
      if found == nil, let first = lastPitchSwing, time >= nodQuietUntil, isNod(first, second) {
        nodQuietUntil = time + quietTime
        lastGestureStart = first.start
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

  /// `swings` are the latest left-right swings, oldest first, the newest just ended.
  private func isShake(_ swings: [SwingTracker.Swing]) -> Bool {
    guard swings.count >= 2 else { return false }
    let pair = Array(swings.suffix(2))
    if isCrossingShake(pair[0], pair[1]) { return true }
    guard swings.count == 3 else { return false }
    return isBackAndForth(swings[0], swings[1], swings[2])
  }

  /// Out to one side, then back past where it started to the other, by a comparable amount.
  /// A big turn that only overshoots a little on the way back is not one.
  private func isCrossingShake(_ first: SwingTracker.Swing, _ second: SwingTracker.Swing)
    -> Bool {
    guard alternate([first, second]), abs(first.delta) >= threshold * 0.6,
          abs(second.delta) >= threshold else { return false }
    let out = abs(first.delta)
    let past = abs(second.delta) - out
    guard past >= threshold * 0.3, min(out, past) >= 0.4 * max(out, past) else { return false }
    return pure([first, second])
  }

  /// Three swings back and forth with no pause, the middle one full size and the outer two
  /// comparable to it: a vigorous shake, wherever it is centred.
  private func isBackAndForth(_ first: SwingTracker.Swing, _ middle: SwingTracker.Swing,
                              _ last: SwingTracker.Swing) -> Bool {
    let swings = [first, middle, last]
    guard alternate(swings), abs(middle.delta) >= threshold,
          min(abs(first.delta), abs(last.delta)) >= 0.4 * abs(middle.delta) else {
      return false
    }
    return pure(swings)
  }

  /// Consecutive (no pause between), alternating in direction, each and all quick enough.
  private func alternate(_ swings: [SwingTracker.Swing]) -> Bool {
    for (a, b) in zip(swings, swings.dropFirst()) {
      guard a.delta * b.delta < 0, b.start == a.end else { return false }
    }
    guard let first = swings.first, let last = swings.last,
          last.end - first.start <= longestShake else { return false }
    return swings.allSatisfy { $0.end - $0.start <= longestShakeSwing }
  }

  /// The head did not move up and down about as much at the same time.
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

/// Recognises a deliberate blink: both eyes closed for longer than a natural blink (0.1 to
/// 0.4 seconds) but not for so long that the eyes are simply resting. It is reported when the
/// eyes open again, so the user sees what it did.
public struct BlinkRecognizer: Sendable {
  /// 0 is open and 1 is closed; at or above this the eyes count as closed.
  public var closedLevel = 0.7
  /// Must drop below this to count as open again, so a flutter is not two blinks.
  public var openLevel = 0.4
  /// Measured on a device: natural blinks stayed under about 0.25 s; deliberate ones, made
  /// without any guidance, lasted 0.27 to 0.55 s. The screen says when the eyes have been
  /// closed long enough, so this need not be generous.
  public var shortest: TimeInterval = 0.35
  public var longest: TimeInterval = 1.5

  private var closedSince: TimeInterval?

  public init() {}

  public mutating func reset() {
    closedSince = nil
  }

  /// How long the eyes have been closed, or nil while they are open.
  public func closedFor(at time: TimeInterval) -> TimeInterval? {
    closedSince.map { time - $0 }
  }

  /// Feeds how closed the eyes are (the less closed of the two). True when a deliberate
  /// blink has just ended.
  public mutating func add(time: TimeInterval, closed: Double) -> Bool {
    if let since = closedSince {
      guard closed < openLevel else { return false }
      closedSince = nil
      let held = time - since
      return held >= shortest && held <= longest
    }
    if closed >= closedLevel { closedSince = time }
    return false
  }
}

/// Turns an angle that jumps between -pi and pi into one that changes smoothly, so a head
/// facing "backwards" in the tracker's coordinates does not look like it spun around.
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
