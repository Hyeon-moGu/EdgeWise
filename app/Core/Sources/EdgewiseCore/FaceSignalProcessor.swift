import Foundation

/// One reading of the user's face from a tracker.
public struct FaceSample: Equatable, Sendable {
  /// Seconds, on any steady clock.
  public let time: TimeInterval
  /// Head angle up and down in radians (looking down is negative).
  public let pitch: Double
  /// Head angle left and right in radians, continuous.
  public let yaw: Double
  /// False when no face is in view; the other values mean nothing then.
  public let tracked: Bool

  public init(time: TimeInterval, pitch: Double, yaw: Double, tracked: Bool) {
    self.time = time
    self.pitch = pitch
    self.yaw = yaw
    self.tracked = tracked
  }
}

/// Everything between a face reading and "say this": recognising the movement, deciding
/// whether signals count right now, and choosing. It lives here, away from the camera and
/// the screen, so the whole path can be run on a Mac against made-up movements or against a
/// recording of real ones.
public struct FaceSignalProcessor: Sendable {
  public struct Output: Equatable, Sendable {
    /// What was recognised in this reading, whether or not it was allowed to count.
    public var recognised: AnswerSignals.Signal?
    public var events: [GestureSelection.Event] = []
  }

  /// How far the head must move, in radians.
  public var headThreshold: Double {
    get { head.threshold }
    set { head.threshold = newValue }
  }

  /// Beyond this the face points too nearly straight up or down for left-right to be read
  /// (lying back under the device, or bent over a device lying flat): signals stop.
  public var steepLimit = 65.0 * .pi / 180

  public private(set) var selection: GestureSelection
  /// True while the face is in view but pointing too steeply for signals to be read.
  public private(set) var isSteep = false

  private var head = HeadGestureRecognizer()
  private var accepting = false
  private var lastTime: TimeInterval = 0

  public init(confirmDelay: TimeInterval = 1.6) {
    selection = GestureSelection(confirmDelay: confirmDelay)
  }

  public var confirmDelay: TimeInterval {
    get { selection.confirmDelay }
    set { selection.confirmDelay = newValue }
  }

  public mutating func setTargets(_ targets: GestureSelection.Targets) {
    selection.setTargets(targets, at: lastTime)
  }

  /// Feeds one reading.
  ///
  /// - Parameter open: whether signals may count right now. They do not while the other
  ///   person is talking, while replies are being drafted, while the app itself is speaking
  ///   or while something covers the screen: a nod while listening is not an answer.
  public mutating func process(_ sample: FaceSample, open: Bool) -> Output {
    lastTime = sample.time
    guard sample.tracked else {
      // A half-made movement must not count when the face comes back into view.
      isSteep = false
      head.reset()
      return Output(recognised: nil, events: stop())
    }
    guard abs(sample.pitch) <= steepLimit else {
      isSteep = true
      head.reset()
      return Output(recognised: nil, events: stop())
    }
    isSteep = false

    var signal: AnswerSignals.Signal?
    switch head.add(time: sample.time, pitch: sample.pitch, yaw: sample.yaw) {
    case .nod: signal = .yes
    case .shake: signal = .no
    case nil: break
    }

    guard open else {
      return Output(recognised: signal, events: stop())
    }
    if !accepting {
      accepting = true
      selection.resume(at: sample.time)
    }
    var events: [GestureSelection.Event] = []
    if let signal { events += selection.handle(signal, at: sample.time) }
    events += selection.tick(at: sample.time)
    return Output(recognised: signal, events: events)
  }

  /// Signals stopped counting: an answer that was waiting is dropped.
  private mutating func stop() -> [GestureSelection.Event] {
    accepting = false
    guard selection.pending != nil else { return [] }
    selection.suspend()
    return [.cancelled]
  }
}
