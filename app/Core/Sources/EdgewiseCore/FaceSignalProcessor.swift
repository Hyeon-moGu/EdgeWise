import Foundation

/// One reading of the user's face from a tracker.
public struct FaceSample: Equatable, Sendable {
  /// Seconds, on any steady clock.
  public let time: TimeInterval
  /// Head angle up and down in radians (looking down is negative).
  public let pitch: Double
  /// Head angle left and right in radians, continuous.
  public let yaw: Double
  /// 0 is open and 1 is closed: the less closed of the two eyes.
  public let eyesClosed: Double
  /// False when no face is in view; the other values mean nothing then.
  public let tracked: Bool

  public init(time: TimeInterval, pitch: Double, yaw: Double, eyesClosed: Double,
              tracked: Bool) {
    self.time = time
    self.pitch = pitch
    self.yaw = yaw
    self.eyesClosed = eyesClosed
    self.tracked = tracked
  }
}

/// Everything between a face reading and "say this": recognising the movement, deciding
/// whether signals count right now, and choosing. It lives here, away from the camera and
/// the screen, so the whole path can be run on a Mac against made-up movements or against a
/// recording of real ones.
public struct FaceSignalProcessor: Sendable {
  public enum Method: Sendable {
    /// A nod is yes and a shake is no.
    case nodShake
    /// One deliberate blink is yes and two are no.
    case blinks
  }

  public struct Output: Equatable, Sendable {
    /// What was recognised in this reading, whether or not it was allowed to count.
    public var recognised: AnswerSignals.Input?
    public var events: [GestureSelection.Event] = []
  }

  public var method: Method {
    didSet { resetRecognisers() }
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
  private var blink = BlinkRecognizer()
  private var accepting = false
  private var lastTime: TimeInterval = 0

  public init(method: Method = .nodShake, confirmDelay: TimeInterval = 1.6) {
    self.method = method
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
      resetRecognisers()
      return Output(recognised: nil, events: stop())
    }
    guard abs(sample.pitch) <= steepLimit else {
      isSteep = true
      resetRecognisers()
      return Output(recognised: nil, events: stop())
    }
    isSteep = false

    var input: AnswerSignals.Input?
    switch method {
    case .nodShake:
      switch head.add(time: sample.time, pitch: sample.pitch, yaw: sample.yaw) {
      case .nod: input = .yes
      case .shake: input = .no
      case nil: break
      }
    case .blinks:
      if blink.add(time: sample.time, closed: sample.eyesClosed) { input = .blink }
    }

    guard open else { return Output(recognised: input, events: stop()) }
    if !accepting {
      accepting = true
      selection.resume(at: sample.time)
    }
    var events: [GestureSelection.Event] = []
    if let input { events += selection.handle(input, at: sample.time) }
    events += selection.tick(at: sample.time)
    return Output(recognised: input, events: events)
  }

  /// Signals stopped counting: an answer that was waiting is dropped.
  private mutating func stop() -> [GestureSelection.Event] {
    accepting = false
    guard selection.pending != nil else { return [] }
    selection.suspend()
    return [.cancelled]
  }

  private mutating func resetRecognisers() {
    head.reset()
    blink.reset()
  }
}
