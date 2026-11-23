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
  /// 0 is open and 1 is closed: the less closed of the two eyes.
  let eyesClosed: Double
  /// False when no face is in view; the other values mean nothing then.
  let tracked: Bool
}

/// Reads head angles and eye closure from the front TrueDepth camera, about 60 times a
/// second. What they mean (a nod, a shake, a deliberate blink) is decided by the recognisers
/// in EdgewiseCore, which are tested without a camera.
///
/// Uses ARKit face tracking. Frames are analysed on the device and never stored or sent
/// anywhere; only the few numbers in `FaceReading` leave this class.
@MainActor
final class FaceSwitch: NSObject, ObservableObject, ARSessionDelegate {
  enum State: Equatable {
    case off
    case running
    case unsupported
    case failed(String)
  }

  @Published private(set) var state: State = .off
  /// True while a face is in view of the camera.
  @Published private(set) var faceVisible = false
  /// The latest reading, refreshed a few times a second for the practice screen.
  @Published private(set) var shown: FaceReading?

  /// Called with every reading.
  var onReading: ((FaceReading) -> Void)?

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
    var eyesClosed = 0.0
    if let face = frame.anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first, face.isTracked {
      // The face's own z axis points out of the face, towards whoever it is looking at.
      let axis = face.transform.columns.2
      forward = SIMD3<Double>(Double(axis.x), Double(axis.y), Double(axis.z))
      let shapes = face.blendShapes
      eyesClosed = min(shapes[.eyeBlinkLeft]?.doubleValue ?? 0,
                       shapes[.eyeBlinkRight]?.doubleValue ?? 0)
    }
    MainActor.assumeIsolated {
      self.deliver(time: time, forward: forward, eyesClosed: eyesClosed)
    }
  }

  nonisolated func session(_: ARSession, didFailWithError error: Error) {
    let unauthorized = (error as? ARError)?.code == .cameraUnauthorized
    MainActor.assumeIsolated {
      self.faceVisible = false
      guard !unauthorized else {
        self.state = .failed("Camera access is off. Turn it on in Settings to answer with your face.")
        return
      }
      self.state = .failed("Face tracking stopped. Turn it off and on again.")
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

  private func deliver(time: TimeInterval, forward: SIMD3<Double>?, eyesClosed: Double) {
    guard state == .running else { return }
    let reading: FaceReading
    if let forward {
      reading = FaceReading(time: time,
                            pitch: asin(max(-1, min(1, forward.y))),
                            yaw: yaw.add(atan2(forward.x, forward.z)),
                            eyesClosed: eyesClosed, tracked: true)
    } else {
      yaw.reset()
      reading = FaceReading(time: time, pitch: 0, yaw: 0, eyesClosed: 0, tracked: false)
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
}

#if DEBUG
  /// Records every face reading to a CSV file when the app is launched with `-recordface`,
  /// so real movements can be replayed through the recognisers in EdgewiseCore on a Mac and
  /// the thresholds set from data instead of by feel. Debug builds only; the file holds
  /// angles and eye closure, never an image.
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
      try? "time,pitch,yaw,eyesClosed,tracked\n".write(to: file, atomically: true, encoding: .utf8)
      url = file
      print("[FaceRecorder] recording to \(file.lastPathComponent)")
    }

    mutating func add(_ reading: FaceReading) {
      guard url != nil else { return }
      lines.append(String(format: "%.4f,%.5f,%.5f,%.3f,%d", reading.time, reading.pitch,
                          reading.yaw, reading.eyesClosed, reading.tracked ? 1 : 0))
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
