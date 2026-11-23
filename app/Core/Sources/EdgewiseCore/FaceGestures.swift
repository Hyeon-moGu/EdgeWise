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

/// Recognises a nod (yes) and a shake (no) from the head's up-down and left-right angles.
///
/// - A nod is one quick down-and-up movement. Up-and-down does not count: glancing up at the
///   person across the table and back is exactly that movement.
/// - A shake is a quick movement to one side and then about as far to the other. One turn to
///   the side and back is not a shake: that is what looking at someone beside you looks like.
/// - A movement that goes about as far on the other axis is neither.
/// - More bobs right after a nod are the same nod, and more swings after a shake are the
///   same shake. The other gesture is never held back, so a shake can take a nod back at once.
public struct HeadGestureRecognizer: Sendable {
  public enum Gesture: Equatable, Sendable {
    case nod, shake
  }

  /// How far the head must move, in radians. Smaller suits people with little movement.
  public var threshold: Double {
    didSet {
      pitch.threshold = threshold
      yaw.threshold = threshold
    }
  }

  /// The two halves of a shake must fall within this long.
  public var shakeWindow: TimeInterval = 1.6
  /// After a gesture, the same gesture does not count again for this long, and for as long
  /// as the same movement carries on.
  public var quietTime: TimeInterval = 0.5
  /// A nod, down and back up, takes no longer than this.
  public var longestNod: TimeInterval = 0.9
  /// The other axis may move at most this fraction of the gesture's own size.
  public var purity = 0.75

  private var pitch: ExcursionDetector
  private var yaw: ExcursionDetector
  private var lastSide: ExcursionDetector.Excursion?
  private var nodQuietUntil: TimeInterval = 0
  private var shakeQuietUntil: TimeInterval = 0
  /// Recent deviations on both axes, to check what the other axis did during a movement.
  private var recent: [Reading] = []

  private struct Reading: Sendable {
    let time: TimeInterval
    let pitch: Double
    let yaw: Double
  }

  /// About 7 degrees: a clear nod is 10 to 25.
  public static let defaultThreshold = 0.12

  public init(threshold: Double = HeadGestureRecognizer.defaultThreshold) {
    self.threshold = threshold
    pitch = ExcursionDetector(threshold: threshold)
    yaw = ExcursionDetector(threshold: threshold)
  }

  public mutating func reset() {
    pitch.reset()
    yaw.reset()
    lastSide = nil
    recent = []
    nodQuietUntil = 0
    shakeQuietUntil = 0
  }

  /// Feeds one sample of the head's angles in radians. `yaw` must be continuous (see
  /// `AngleUnwrapper`). Returns a gesture at the moment it completes.
  public mutating func add(time: TimeInterval, pitch pitchAngle: Double,
                           yaw yawAngle: Double) -> Gesture? {
    let nodded = pitch.add(pitchAngle, at: time)
    let turned = yaw.add(yawAngle, at: time)
    recent.append(Reading(time: time, pitch: pitch.deviation, yaw: yaw.deviation))
    recent.removeAll { time - $0.time > shakeWindow + 0.5 }
    if let last = lastSide, time - last.start > shakeWindow { lastSide = nil }
    // A long shake or a string of bobs is one gesture, however long it goes on.
    if time < nodQuietUntil, nodded != nil { nodQuietUntil = time + quietTime }
    if time < shakeQuietUntil, turned != nil { shakeQuietUntil = time + quietTime }

    if let turned, time >= shakeQuietUntil {
      if let first = lastSide, first.direction != turned.direction,
         turned.end - first.start <= shakeWindow {
        lastSide = nil
        let size = min(first.peak, turned.peak)
        // Both halves about the same size: a big turn to look at someone, overshooting a
        // little on the way back, is not a shake.
        let comparable = size >= 0.5 * max(first.peak, turned.peak)
        if comparable, largest(\.pitch, from: first.start, to: turned.end) <= size * purity {
          shakeQuietUntil = time + quietTime
          return .shake
        }
      } else {
        lastSide = turned
      }
    }

    if let nodded, time >= nodQuietUntil, nodded.direction < 0,
       nodded.end - nodded.start <= longestNod,
       largest(\.yaw, from: nodded.start, to: nodded.end) <= nodded.peak * purity {
      nodQuietUntil = time + quietTime
      lastSide = nil
      return .nod
    }
    return nil
  }

  private func largest(_ axis: KeyPath<Reading, Double>, from start: TimeInterval,
                       to end: TimeInterval) -> Double {
    recent.filter { $0.time >= start && $0.time <= end }.map { abs($0[keyPath: axis]) }.max() ?? 0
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
  public var shortest: TimeInterval = 0.45
  public var longest: TimeInterval = 1.5

  private var closedSince: TimeInterval?

  public init() {}

  public mutating func reset() {
    closedSince = nil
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
