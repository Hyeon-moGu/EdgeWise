import Foundation

/// One reading of the user's face from a tracker.
public struct FaceSample: Equatable, Sendable {
  /// Seconds, on any steady clock.
  public let time: TimeInterval
  /// Head angle up and down in radians; looking down is negative.
  public let pitch: Double
  /// Head angle left and right in radians, continuous.
  public let yaw: Double
  /// Whether a face is in view; when it is not, the other values mean nothing.
  public let tracked: Bool

  public init(time: TimeInterval, pitch: Double, yaw: Double, tracked: Bool) {
    self.time = time
    self.pitch = pitch
    self.yaw = yaw
    self.tracked = tracked
  }
}

/// Everything between a face reading and "say this": recognising the movement, deciding
/// whether signals count right now, and choosing. Kept apart from the camera and the screen,
/// it runs as well on made-up movements or a recording of real ones.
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

  /// The steepest pitch at which signals are read. Beyond it, as when lying back under the
  /// device or bent over one lying flat, left and right cannot be told apart reliably.
  public var steepLimit = 65.0 * .pi / 180

  public private(set) var selection: GestureSelection
  /// Whether the face is in view but pointing too steeply for signals to be read.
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
  /// - Parameter open: Whether signals may count right now. They do not while the other
  ///   person is talking, replies are being drafted, the app is speaking or something covers
  ///   the screen: a nod while listening is not an answer.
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

  /// Stops signals counting and drops a waiting answer.
  private mutating func stop() -> [GestureSelection.Event] {
    accepting = false
    guard selection.pending != nil else { return [] }
    selection.suspend()
    return [.cancelled]
  }
}
