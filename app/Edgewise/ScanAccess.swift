import AudioToolbox
import Combine
import Foundation

/// Choosing what to say without touching the screen or holding a gaze on it.
///
/// Two of the three ways are signals with a meaning: a nod is yes and a shake is no, or, for
/// someone who cannot move their head, one deliberate blink is yes and two are no. When the
/// other person asked a yes-or-no question the signal says the matching reply; otherwise one
/// reply is offered at a time (yes says it, no shows the next), and nothing moves until the
/// user does. Everything between a face reading and "say this" is `FaceSignalProcessor` in
/// EdgewiseCore, which is tested on a Mac; this class only connects it to the camera, the
/// settings and the screen.
///
/// The third way is classic scanning for a single switch: items are highlighted in turn and
/// a tap anywhere on the screen (or a switch that acts as a tap) picks the highlighted one.
@MainActor
final class ScanAccess: ObservableObject {
  enum Method: String, CaseIterable, Identifiable {
    case nodShake, blinks, tapScan

    var id: String { rawValue }

    var title: String {
      switch self {
      case .nodShake: "Nod and shake"
      case .blinks: "Blinks"
      case .tapScan: "Tap anywhere"
      }
    }

    /// True for the two ways that watch the face with the front camera.
    var usesFace: Bool { self != .tapScan }

    /// The ways offered in Access. Blinks are left out: tried on a device, a deliberate
    /// blink (0.27 to 0.55 s) could not be told reliably from a natural one, and looking down
    /// at the screen also reads as closed eyes. The code stays for the debug practice script.
    static var offered: [Method] { [.nodShake, .tapScan] }

    /// What the yes signal is called on screen.
    var yesName: String {
      switch self {
      case .nodShake: "Nod"
      case .blinks: "1 blink"
      case .tapScan: "Tap"
      }
    }

    /// What the no signal is called on screen.
    var noName: String {
      switch self {
      case .nodShake: "Shake"
      case .blinks: "2 blinks"
      case .tapScan: ""
      }
    }

    var explanation: String {
      switch self {
      case .nodShake:
        "A nod means yes and a shake means no. If you were asked a yes-or-no question, a nod says the YES reply and a shake says the NO reply. Otherwise one reply at a time asks “Say this?”: nod to say it, or shake for the next one. Nothing moves until you do. After the replies comes None of these, which opens other replies, a way to ask for a yes-or-no question, your phrases and Help. To say something new of your own, someone needs to open Type for you."
      case .blinks:
        "Close both eyes until the top of the screen says “Now open your eyes”, then open them: once means yes, twice means no. If you were asked a yes-or-no question, that says the YES or NO reply. Otherwise replies are offered one at a time: one blink says it, two show the next."
      case .tapScan:
        "The replies and buttons are highlighted one after another. Touch the screen anywhere when the one you want is highlighted; where you touch does not matter."
      }
    }
  }

  /// A signal that was just recognised, for the practice screen.
  struct Recognised: Equatable {
    let input: AnswerSignals.Input
    let at: Date
  }

  /// What the user is told while making a signal, so they can see whether it is working.
  /// Without it, a blink that was too short and one that counted looked the same.
  enum Feedback: Equatable {
    /// Eyes closed, not yet long enough to count.
    case keepClosed
    /// Eyes closed long enough: opening them now counts as a blink.
    case openNow
    /// A nod, shake or blink was just seen. `counted` is false when signals are not taken
    /// at the moment (the other person is talking, replies are being written).
    case seen(AnswerSignals.Input, counted: Bool)
  }

  @Published private(set) var isEnabled = false
  @Published private(set) var method: Method
  /// Seconds each item stays highlighted (Tap anywhere).
  @Published private(set) var interval: Double
  /// How small a head movement counts, 0 (only large ones) to 1 (very small ones).
  @Published private(set) var sensitivity: Double
  /// Seconds a reply is shown as about to be said, during which it can be taken back.
  @Published private(set) var confirmDelay: Double
  /// Whether a question to ask back is offered once a yes-or-no question was answered with
  /// a nod or a shake ("Say this too?"). Off unless turned on: the small on-device model
  /// writes it, and of 84 it wrote on the iPad many were ones nobody would ask ("Does the
  /// window need cleaning?", "Why are you here right now?"); a nod says what is on offer.
  @Published private(set) var offersQuestionBack: Bool
  /// The item highlighted right now: the one a tap would pick, or the reply being offered.
  @Published private(set) var focusID: String?
  /// The item about to be chosen; it is chosen when the countdown ends unless taken back.
  @Published private(set) var pendingID: String?
  /// True when a yes or a no answers the other person's question straight away.
  @Published private(set) var answersDirectly = false
  /// True while the face is needed and not in view.
  @Published private(set) var needsFace = false
  /// True while the face points too steeply up or down for signals to be read.
  @Published private(set) var faceTooSteep = false
  @Published private(set) var problem: String?
  @Published private(set) var lastRecognised: Recognised?
  @Published private(set) var feedback: Feedback?
  /// While pointing is being set up: the corner tile whose nod is awaited (0 top-left,
  /// 3 bottom-right).
  @Published private(set) var calibrationTile: Int?
  /// Shown when setting up did not work and is starting again.
  @Published private(set) var calibrationProblem: String?
  /// True once pointing is set up: turning the face toward a tile and nodding says it.
  @Published private(set) var pointingReady = false

  /// Emits the id of the item that was chosen.
  let selections = PassthroughSubject<String, Never>()
  let faceSwitch = FaceSwitch()

  /// Whether signals may count at this moment; asked each time a face reading arrives. The
  /// conversation sets it: not while the other person is talking, replies are being written
  /// or the app is speaking.
  var isWindowOpen: () -> Bool = { true }

  /// The countdown's length, for the ring drawn round the item about to be chosen.
  private(set) static var countdown = 1.6
  static let confirmRange = 1.0 ... 3.0
  static let intervalRange = 0.8 ... 3.0

  private var targets = GestureSelection.Targets()
  private var paused = false
  /// True while the settings screen is open, so the signals can be tried with choosing off.
  private var practising = false
  private var processor = FaceSignalProcessor()
  /// A tap this soon after the highlight jumped back to the first item is not counted: it
  /// was aimed at whatever was highlighted a moment before.
  private var tapGuardUntil = Date.distantPast
  /// The last signal seen, shown for a moment.
  private var seen: (feedback: Feedback, until: TimeInterval)?
  private var calibration: PointerCalibration?
  private var loop: Task<Void, Never>?
  private var cancellables = Set<AnyCancellable>()

  private enum Key {
    static let enabled = "scan.enabled"
    static let method = "access.method"
    static let interval = "scan.interval"
    static let sensitivity = "access.sensitivity"
    static let confirmDelay = "access.confirmDelay"
    static let questionBack = "access.questionBack"
    static let pointer = "access.pointer"
  }

  init() {
    let defaults = UserDefaults.standard
    let saved = defaults.string(forKey: Key.method).flatMap(Method.init(rawValue:))
    let usable = saved.flatMap { Method.offered.contains($0) ? $0 : .nodShake }
    method = usable ?? (FaceSwitch.isSupported ? .nodShake : .tapScan)
    let savedInterval = defaults.double(forKey: Key.interval)
    interval = Self.intervalRange.contains(savedInterval) ? savedInterval : 1.4
    sensitivity = defaults.object(forKey: Key.sensitivity) as? Double ?? 0.5
    let savedDelay = defaults.double(forKey: Key.confirmDelay)
    confirmDelay = Self.confirmRange.contains(savedDelay) ? savedDelay : 1.6
    offersQuestionBack = defaults.bool(forKey: Key.questionBack)
    Self.countdown = confirmDelay
    // Pointing with the face is switched off: tried on a device, turning the face down to a
    // lower tile is the first half of a nod, and replies were said that were not chosen. The
    // code stays; a saved set-up is not used.
    defaults.removeObject(forKey: Key.pointer)
    calibration = nil
    pointingReady = false

    faceSwitch.onReading = { [weak self] reading in self?.process(reading) }
    faceSwitch.$faceVisible
      .removeDuplicates()
      .sink { [weak self] visible in
        guard let self else { return }
        self.needsFace = self.isEnabled && self.method.usesFace && !visible
      }
      .store(in: &cancellables)
    faceSwitch.$state
      .removeDuplicates()
      .sink { [weak self] state in
        switch state {
        case let .failed(message): self?.problem = message
        case .unsupported:
          self?.problem = "This device has no face-tracking camera. Use Tap anywhere instead."
        case .off, .running: self?.problem = nil
        }
      }
      .store(in: &cancellables)

    isEnabled = defaults.bool(forKey: Key.enabled)
    applyMethod()
  }

  // MARK: - Settings

  /// - Parameter remembered: false for a test run, which must not leave the app answering
  ///   to nods the next time it is opened.
  func setEnabled(_ enabled: Bool, remembered: Bool = true) {
    isEnabled = enabled
    if remembered { UserDefaults.standard.set(enabled, forKey: Key.enabled) }
    applyMethod()
  }

  func setMethod(_ newValue: Method, remembered: Bool = true) {
    method = newValue
    if remembered { UserDefaults.standard.set(newValue.rawValue, forKey: Key.method) }
    applyMethod()
  }

  func setInterval(_ seconds: Double) {
    interval = min(max(seconds, Self.intervalRange.lowerBound), Self.intervalRange.upperBound)
    UserDefaults.standard.set(interval, forKey: Key.interval)
    restartLoop()
  }

  func setSensitivity(_ value: Double) {
    sensitivity = min(max(value, 0), 1)
    UserDefaults.standard.set(sensitivity, forKey: Key.sensitivity)
    processor.headThreshold = Self.headThreshold(for: sensitivity)
  }

  /// - Parameter remembered: false for a test run (see `setEnabled`).
  func setOffersQuestionBack(_ offers: Bool, remembered: Bool = true) {
    offersQuestionBack = offers
    if remembered { UserDefaults.standard.set(offers, forKey: Key.questionBack) }
  }

  func setConfirmDelay(_ seconds: Double) {
    confirmDelay = min(max(seconds, Self.confirmRange.lowerBound), Self.confirmRange.upperBound)
    UserDefaults.standard.set(confirmDelay, forKey: Key.confirmDelay)
    processor.confirmDelay = confirmDelay
    Self.countdown = confirmDelay
  }

  /// How far the head must swing, extreme to extreme: from about 13 degrees (only a clear
  /// nod) down to about 3 (for someone with very little head movement). The middle of the
  /// slider is 8, which caught every deliberate nod and shake in a recorded session and
  /// none of the glances.
  static func headThreshold(for sensitivity: Double) -> Double {
    let degrees = 13 - 10 * min(max(sensitivity, 0), 1)
    return degrees * .pi / 180
  }

  /// Keeps the camera running while the settings screen is open, so the signals can be
  /// tried there whether or not hands-free choosing is switched on.
  func setPractising(_ value: Bool) {
    guard practising != value else { return }
    practising = value
    applyMethod()
  }

  private var usesSignals: Bool { isEnabled && method.usesFace }

  // MARK: - Pointing

  /// Starts setting up pointing: face the top-left tile and nod, then the bottom-right one
  /// and nod. Turns nodding on if it was off, since setting up is done by nodding.
  func startCalibration() {
    calibrationProblem = nil
    calibrationTile = 0
    if !isEnabled || method != .nodShake {
      method = .nodShake
      UserDefaults.standard.set(method.rawValue, forKey: Key.method)
      isEnabled = true
      UserDefaults.standard.set(true, forKey: Key.enabled)
    }
    applyMethod()
  }

  func cancelCalibration() {
    calibrationTile = nil
    calibrationProblem = nil
    processor.cancelCalibration()
  }

  /// Forgets the set-up: nods and shakes work as before, without pointing.
  func turnOffPointing() {
    calibration = nil
    pointingReady = false
    UserDefaults.standard.removeObject(forKey: Key.pointer)
    processor.calibration = nil
  }

  private func calibrated(_ update: FaceSignalProcessor.CalibrationUpdate) {
    switch update {
    case let .step(corner):
      calibrationTile = corner == 0 ? 0 : 3
      calibrationProblem = nil
      AudioServicesPlaySystemSound(1104)
    case let .done(made):
      calibration = made
      pointingReady = true
      calibrationTile = nil
      if let data = try? JSONEncoder().encode(made) {
        UserDefaults.standard.set(data, forKey: Key.pointer)
      }
      AudioServicesPlaySystemSound(1105)
      #if DEBUG
        print(String(format: "[Access] pointing set up: half up-down %.1f°, half left-right %.1f°",
                     made.halfPitch * 180 / .pi, made.halfYaw * 180 / .pi))
      #endif
    case .failed:
      calibrationTile = 0
      calibrationProblem = "Those two were too close together. Turn your face further toward each corner."
    }
  }

  private func applyMethod() {
    // Whatever was highlighted or counting down belonged to the previous way of choosing.
    processor = FaceSignalProcessor(method: method == .blinks ? .blinks : .nodShake,
                                    confirmDelay: confirmDelay)
    processor.headThreshold = Self.headThreshold(for: sensitivity)
    processor.calibration = calibration
    // Setting up pointing carries on across a change (the Access sheet closing), from the top.
    if calibrationTile != nil {
      processor.startCalibration()
      calibrationTile = 0
    }
    pendingID = nil
    focusID = nil
    feedback = nil
    seen = nil
    answersDirectly = false
    faceTooSteep = false
    if usesSignals { processor.setTargets(targets) }
    if method.usesFace, isEnabled || practising || calibrationTile != nil {
      faceSwitch.start()
      needsFace = isEnabled && !faceSwitch.faceVisible
    } else {
      faceSwitch.stop()
      needsFace = false
    }
    publishSelection()
    restartLoop()
  }

  // MARK: - What can be chosen

  /// The items that can be chosen right now, in the order they are visited or offered.
  ///
  /// - Parameters:
  ///   - replyCount: how many of the ids, from the front, are replies; the rest are buttons
  ///     and the way out.
  ///   - yes, no: the replies that say yes and no to a yes-or-no question, or nil.
  ///   - immediate: the items that say nothing aloud, chosen without a countdown.
  ///
  /// The ids carry the replies' words, so when a tile's words change it is a new item and
  /// anything pointed at the old one is dropped.
  func setTargets(_ ids: [String], replyCount: Int, yes: String?, no: String?,
                  immediate: Set<String> = [], tiles: [String?] = [], skip: String? = nil,
                  waitsForNo: Bool = false) {
    let new = GestureSelection.Targets(ids: ids, replyCount: replyCount, yes: yes, no: no,
                                       immediate: immediate, tiles: tiles, skip: skip,
                                       waitsForNo: waitsForNo)
    guard new != targets else { return }
    targets = new
    if usesSignals {
      processor.setTargets(new)
      publishSelection()
    } else {
      // Start again from the top when what is on screen changes, so replies come first.
      focusID = isEnabled && !paused ? ids.first : nil
      tapGuardUntil = Date().addingTimeInterval(0.4)
      restartLoop()
    }
  }

  /// Stops everything while something covers the screen (a sheet, the camera).
  func setPaused(_ value: Bool) {
    guard paused != value else { return }
    paused = value
    if !usesSignals {
      focusID = isEnabled && !paused ? targets.ids.first : nil
      tapGuardUntil = Date().addingTimeInterval(0.4)
      restartLoop()
    }
    publishSelection()
  }

  // MARK: - Signals from the face

  private func process(_ reading: FaceReading) {
    guard method.usesFace else { return }
    let sample = FaceSample(time: reading.time, pitch: reading.pitch, yaw: reading.yaw,
                            eyesClosed: reading.eyesClosed, tracked: reading.tracked)
    let open = isEnabled && !paused && isWindowOpen()
    let output = processor.process(sample, open: open)
    if let update = output.calibration { calibrated(update) }
    if let input = output.recognised { lastRecognised = Recognised(input: input, at: Date()) }
    #if DEBUG
      // What happened and when, for reading back after a hands-free test session.
      if let input = output.recognised {
        print(String(format: "[Access] %.2f recognised %@%@", reading.time, "\(input)",
                     open ? "" : " (not counting now)"))
      }
      for event in output.events {
        print(String(format: "[Access] %.2f %@", reading.time, "\(event)"))
      }
    #endif
    if faceTooSteep != processor.isSteep { faceTooSteep = processor.isSteep }
    updateFeedback(at: reading.time, recognised: output.recognised, counted: open)
    publishSelection()
    for event in output.events {
      switch event {
      case .armed, .offered:
        AudioServicesPlaySystemSound(1104)
      case .cancelled:
        break
      case let .select(id):
        // What is said aloud is heard; a list opening at once gets the tick instead.
        if targets.immediate.contains(id) { AudioServicesPlaySystemSound(1104) }
        selections.send(id)
      }
    }
  }

  private func updateFeedback(at time: TimeInterval, recognised: AnswerSignals.Input?,
                              counted: Bool) {
    if let input = recognised {
      seen = (.seen(input, counted: counted), time + 1.5)
    }
    var next: Feedback?
    if let held = processor.eyesClosedFor, held >= 0.12 {
      let lengths = processor.blinkLengths
      if held < lengths.lowerBound {
        next = .keepClosed
      } else if held <= lengths.upperBound {
        next = .openNow
      }
    }
    if next == nil, let seen, time < seen.until { next = seen.feedback }
    if feedback != next { feedback = next }
  }

  /// Copies what the processor has decided to the published properties the screen draws.
  private func publishSelection() {
    guard usesSignals else {
      if pendingID != nil { pendingID = nil }
      if answersDirectly { answersDirectly = false }
      return
    }
    // The tile the face points at shows as highlighted; otherwise the one on offer.
    let pointed = processor.pointedTile.flatMap { processor.selection.tile(at: $0) }
    let offered = paused ? nil : pointed ?? processor.selection.offered
    if focusID != offered { focusID = offered }
    if pendingID != processor.selection.pending { pendingID = processor.selection.pending }
    if answersDirectly != processor.selection.answersDirectly {
      answersDirectly = processor.selection.answersDirectly
    }
    #if DEBUG
      if let forcedPending {
        pendingID = forcedPending
        answersDirectly = true
      }
      if let forcedOffer {
        focusID = forcedOffer
        answersDirectly = false
      }
    #endif
  }

  // MARK: - Scanning with a tap

  /// The tap: pick whatever is highlighted.
  func select() {
    guard tapSelects, Date() >= tapGuardUntil, let id = focusID else { return }
    AudioServicesPlaySystemSound(1104)
    selections.send(id)
    focusID = targets.ids.first
    restartLoop()
  }

  /// A tap anywhere counts as the select signal when that is the chosen way.
  var tapSelects: Bool { isEnabled && !paused && method == .tapScan }

  private func restartLoop() {
    loop?.cancel()
    guard isEnabled, method == .tapScan else { return }
    guard !paused, !targets.ids.isEmpty else {
      focusID = nil
      return
    }
    if focusID == nil || !targets.ids.contains(focusID ?? "") { focusID = targets.ids.first }
    loop = Task { [weak self] in
      while !Task.isCancelled {
        guard let seconds = self?.interval else { return }
        try? await Task.sleep(for: .seconds(seconds))
        if Task.isCancelled { return }
        self?.advance()
      }
    }
  }

  private func advance() {
    let ids = targets.ids
    guard !ids.isEmpty else { return }
    let index = focusID.flatMap { ids.firstIndex(of: $0) } ?? -1
    focusID = ids[(index + 1) % ids.count]
  }

  #if DEBUG
    private var forcedPending: String?
    private var forcedOffer: String?

    /// Shows one item on offer ("Say this?") without a camera, for design captures.
    func showOfferForSnapshot(_ id: String) {
      isEnabled = true
      method = .nodShake
      forcedOffer = id
      publishSelection()
    }

    /// Shows the countdown on one item without a camera, for design captures.
    func showPendingForSnapshot(_ id: String) {
      isEnabled = true
      method = .nodShake
      forcedPending = id
      publishSelection()
    }
  #endif
}
