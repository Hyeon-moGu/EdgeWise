import ARKit
import Foundation

/// One reading of the user's face.
struct FaceReading: Equatable {
  /// The camera frame's timestamp, in seconds.
  let time: TimeInterval
  /// Head angle up and down, in radians (looking down is negative).
  let pitch: Double
  /// Head angle left and right, in radians, continuous.
  let yaw: Double
  /// False when no face is in view; the other values mean nothing then.
  let tracked: Bool
}

/// Reads head angles from the front TrueDepth camera with ARKit face tracking, once per frame.
/// What they mean (a nod, a shake) is decided by the recognisers in EdgewiseCore.
///
/// Frames are analysed on the device and never stored or sent anywhere; only the few numbers
/// in `FaceReading` leave this class.
@MainActor
final class FaceSwitch: NSObject, ObservableObject, ARSessionDelegate {
  enum State: Equatable {
    case off
    case running
    case unsupported
    case failed(String)
  }

  @Published private(set) var state: State = .off
  @Published private(set) var faceVisible = false
  /// The latest reading, refreshed a few times a second for the practice screen.
  @Published private(set) var shown: FaceReading?

  var onReading: ((FaceReading) -> Void)?
  /// Called when the camera may not be used, after `state` says so.
  var onUnauthorized: (() -> Void)?

  static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

  private let session = ARSession()
  private var yaw = AngleUnwrapper()
  private var lastShown: TimeInterval = 0
  /// True between `start()` and `stop()`: tracking should be running.
  private var wanted = false
  private var retries = 0
  #if DEBUG
    private var recorder = FaceRecorder()
  #endif

  override init() {
    super.init()
    session.delegate = self
  }

  func start() {
    #if DEBUG
      if Self.usesStillFace {
        startStillFace()
        return
      }
    #endif
    guard Self.isSupported else {
      state = .unsupported
      return
    }
    let configuration = ARFaceTrackingConfiguration()
    configuration.maximumNumberOfTrackedFaces = 1
    configuration.providesAudioData = false
    // The vertical axis follows gravity, so "up and down" is a nod however the device is
    // turned or propped up.
    configuration.worldAlignment = .gravity
    session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    yaw.reset()
    wanted = true
    state = .running
  }

  func stop() {
    wanted = false
    session.pause()
    faceVisible = false
    shown = nil
    #if DEBUG
      recorder.flush()
      stillFaceLink?.invalidate()
      stillFaceLink = nil
      movement = nil
    #endif
    if state != .unsupported { state = .off }
  }

  // MARK: - ARSessionDelegate

  // The session has no delegate queue set, so ARKit calls these on the main queue. They are
  // handled there and then, in the order the frames arrive; a task per frame would not be
  // guaranteed to keep that order, and the recognisers depend on it.

  nonisolated func session(_: ARSession, didUpdate frame: ARFrame) {
    // Only numbers are taken from the frame; the frame itself is not kept.
    let time = frame.timestamp
    var forward: SIMD3<Double>?
    if let face = frame.anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first, face.isTracked {
      // The face's own z axis points out of the face, towards whoever it is looking at.
      let axis = face.transform.columns.2
      forward = SIMD3<Double>(Double(axis.x), Double(axis.y), Double(axis.z))
    }
    MainActor.assumeIsolated {
      self.deliver(time: time, forward: forward)
    }
  }

  nonisolated func session(_: ARSession, didFailWithError error: Error) {
    let unauthorized = (error as? ARError)?.code == .cameraUnauthorized
    MainActor.assumeIsolated {
      self.faceVisible = false
      guard !unauthorized else {
        self.state = .failed("Camera access is off. Turn it on in Settings to use nods and shakes.")
        self.onUnauthorized?()
        return
      }
      self.state = .failed("Face tracking stopped. Choose Tap only, then Nod or tap again.")
      // Someone who cannot touch the screen cannot turn it off and on again: try for them.
      guard self.wanted, self.retries < 3 else { return }
      self.retries += 1
      Task {
        try? await Task.sleep(for: .seconds(2))
        if self.wanted, case .failed = self.state { self.start() }
      }
    }
  }

  /// The camera was taken away (a photo was being taken, the app was in the background) and
  /// has been given back: start tracking afresh.
  nonisolated func sessionInterruptionEnded(_: ARSession) {
    MainActor.assumeIsolated {
      if self.wanted { self.start() }
    }
  }

  private func deliver(time: TimeInterval, forward: SIMD3<Double>?) {
    guard state == .running else { return }
    let reading: FaceReading
    if let forward {
      reading = FaceReading(time: time,
                            pitch: asin(max(-1, min(1, forward.y))),
                            yaw: yaw.add(atan2(forward.x, forward.z)), tracked: true)
    } else {
      yaw.reset()
      reading = FaceReading(time: time, pitch: 0, yaw: 0, tracked: false)
    }
    if reading.tracked { retries = 0 }
    #if DEBUG
      recorder.add(reading)
    #endif
    if faceVisible != reading.tracked { faceVisible = reading.tracked }
    // The practice screen does not need every frame.
    if time - lastShown > 0.1 {
      lastShown = time
      shown = reading
    }
    onReading?(reading)
  }

  #if DEBUG
    // MARK: - A face for recordings

    enum Movement {
      case nod, shake

      /// Keyframes as (seconds, pitch, yaw) in degrees: the movements the recogniser tests
      /// make up, a 15 degree nod and a 15 degree shake to each side.
      fileprivate var path: [(time: Double, pitch: Double, yaw: Double)] {
        switch self {
        case .nod: [(0, 0, 0), (0.22, -15, 0), (0.44, 0, 0)]
        case .shake: [(0, 0, 0), (0.18, 0, -15), (0.486, 0, 15), (0.666, 0, 0)]
        }
      }
    }

    /// Launched with `-stillface`, the camera stays off and a face that is always in view and
    /// looking straight at the screen stands in for it, so the hands-free screens can be
    /// recorded on a device nobody sits in front of. Its readings go through `deliver`, as the
    /// camera's do, and `perform` moves it through a nod or a shake.
    static let usesStillFace = ProcessInfo.processInfo.arguments.contains("-stillface")

    private var stillFaceLink: CADisplayLink?
    private var movement: (kind: Movement, start: TimeInterval)?

    func perform(_ kind: Movement) {
      movement = (kind, CACurrentMediaTime())
    }

    private func startStillFace() {
      stillFaceLink?.invalidate()
      let link = CADisplayLink(target: self, selector: #selector(stillFaceFrame))
      // The rate the camera delivers face anchors at.
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
      link.add(to: .main, forMode: .common)
      stillFaceLink = link
      yaw.reset()
      wanted = true
      state = .running
    }

    @objc private func stillFaceFrame(_ link: CADisplayLink) {
      let time = link.timestamp
      var pitch = 0.0
      var yawAngle = 0.0
      if let movement {
        let elapsed = time - movement.start
        let path = movement.kind.path
        if let end = path.firstIndex(where: { $0.time > elapsed }), end > 0 {
          let from = path[end - 1]
          let to = path[end]
          let fraction = (elapsed - from.time) / (to.time - from.time)
          pitch = from.pitch + (to.pitch - from.pitch) * fraction
          yawAngle = from.yaw + (to.yaw - from.yaw) * fraction
        } else if elapsed >= path.last?.time ?? 0 {
          self.movement = nil
        }
      }
      pitch *= .pi / 180
      yawAngle *= .pi / 180
      deliver(time: time, forward: SIMD3(cos(pitch) * sin(yawAngle), sin(pitch),
                                         cos(pitch) * cos(yawAngle)))
    }
  #endif
}

#if DEBUG
  /// Records every face reading to a CSV file when the app is launched with `-recordface`,
  /// so real movements can be replayed through the recognisers in EdgewiseCore. The file
  /// holds angles, never an image.
  private struct FaceRecorder {
    private let url: URL?
    private var lines: [String] = []

    init() {
      guard ProcessInfo.processInfo.arguments.contains("-recordface") else {
        url = nil
        return
      }
      let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      let file = folder.appendingPathComponent("face-\(Int(Date().timeIntervalSince1970)).csv")
      try? "time,pitch,yaw,tracked\n".write(to: file, atomically: true, encoding: .utf8)
      url = file
      print("[FaceRecorder] recording to \(file.lastPathComponent)")
    }

    mutating func add(_ reading: FaceReading) {
      guard url != nil else { return }
      lines.append(String(format: "%.4f,%.5f,%.5f,%d", reading.time, reading.pitch,
                          reading.yaw, reading.tracked ? 1 : 0))
      if lines.count >= 120 { flush() }
    }

    mutating func flush() {
      guard let url, !lines.isEmpty, let handle = try? FileHandle(forWritingTo: url) else {
        return
      }
      defer { try? handle.close() }
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
      lines.removeAll(keepingCapacity: true)
    }
  }
#endif
