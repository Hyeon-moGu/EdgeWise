import AudioToolbox
import Combine
import Foundation

/// Choosing what to say without touching the screen or holding a gaze on it.
///
/// Two of the three ways are signals with a meaning: a nod is yes and a shake is no, or, for
/// someone who cannot move their head, one deliberate blink is yes and two are no. When the
/// other person asked a yes-or-no question the signal says the matching reply; otherwise one
/// reply is offered at a time (yes says it, no shows the next). Everything between a face
/// reading and "say this" is `FaceSignalProcessor` in EdgewiseCore, which is tested on a Mac;
/// this class only connects it to the camera, the settings and the screen.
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
        "A nod means yes and a shake means no. If you were asked a yes-or-no question, a nod says the YES reply and a shake says the NO reply. Otherwise replies are offered one at a time: nod to say it, shake to see the next."
      case .blinks:
        "Close both eyes for about half a second: once means yes, twice means no. If you were asked a yes-or-no question, that says the YES or NO reply. Otherwise replies are offered one at a time: one blink says it, two show the next."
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

  @Published private(set) var isEnabled = false
  @Published private(set) var method: Method
  /// Seconds each item stays highlighted (Tap anywhere).
  @Published private(set) var interval: Double
  /// How small a head movement counts, 0 (only large ones) to 1 (very small ones).
  @Published private(set) var sensitivity: Double
  /// Seconds a reply is shown as about to be said, during which it can be taken back.
  @Published private(set) var confirmDelay: Double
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
  private var loop: Task<Void, Never>?
  private var cancellables = Set<AnyCancellable>()

  private enum Key {
    static let enabled = "scan.enabled"
    static let method = "access.method"
    static let interval = "scan.interval"
    static let sensitivity = "access.sensitivity"
    static let confirmDelay = "access.confirmDelay"
  }

  init() {
    let defaults = UserDefaults.standard
    let saved = defaults.string(forKey: Key.method).flatMap(Method.init(rawValue:))
    method = saved ?? (FaceSwitch.isSupported ? .nodShake : .tapScan)
    let savedInterval = defaults.double(forKey: Key.interval)
    interval = Self.intervalRange.contains(savedInterval) ? savedInterval : 1.4
    sensitivity = defaults.object(forKey: Key.sensitivity) as? Double ?? 0.5
    let savedDelay = defaults.double(forKey: Key.confirmDelay)
    confirmDelay = Self.confirmRange.contains(savedDelay) ? savedDelay : 1.6
    Self.countdown = confirmDelay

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

  func setEnabled(_ enabled: Bool) {
    isEnabled = enabled
    UserDefaults.standard.set(enabled, forKey: Key.enabled)
    applyMethod()
  }

  func setMethod(_ newValue: Method) {
    method = newValue
    UserDefaults.standard.set(newValue.rawValue, forKey: Key.method)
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

  func setConfirmDelay(_ seconds: Double) {
    confirmDelay = min(max(seconds, Self.confirmRange.lowerBound), Self.confirmRange.upperBound)
    UserDefaults.standard.set(confirmDelay, forKey: Key.confirmDelay)
    processor.confirmDelay = confirmDelay
    Self.countdown = confirmDelay
  }

  /// From about 11 degrees (only a clear nod) down to about 3 (for someone with very little
  /// head movement); the middle of the slider is 7.
  static func headThreshold(for sensitivity: Double) -> Double {
    let degrees = 11 - 8 * min(max(sensitivity, 0), 1)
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

  private func applyMethod() {
    // Whatever was highlighted or counting down belonged to the previous way of choosing.
    processor = FaceSignalProcessor(method: method == .blinks ? .blinks : .nodShake,
                                    confirmDelay: confirmDelay)
    processor.headThreshold = Self.headThreshold(for: sensitivity)
    pendingID = nil
    focusID = nil
    answersDirectly = false
    faceTooSteep = false
    if usesSignals { processor.setTargets(targets) }
    if method.usesFace, isEnabled || practising {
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
  ///   - replyCount: how many of the ids, from the front, are replies; the rest are buttons.
  ///   - yes, no: the replies that say yes and no to a yes-or-no question, or nil.
  ///
  /// The ids carry the replies' words, so when a tile's words change it is a new item and
  /// anything pointed at the old one is dropped.
  func setTargets(_ ids: [String], replyCount: Int, yes: String?, no: String?) {
    let new = GestureSelection.Targets(ids: ids, replyCount: replyCount, yes: yes, no: no)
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
    let output = processor.process(sample, open: isEnabled && !paused && isWindowOpen())
    if let input = output.recognised { lastRecognised = Recognised(input: input, at: Date()) }
    if faceTooSteep != processor.isSteep { faceTooSteep = processor.isSteep }
    publishSelection()
    for event in output.events {
      switch event {
      case .armed, .offered:
        AudioServicesPlaySystemSound(1104)
      case .cancelled:
        break
      case let .select(id):
        selections.send(id)
      }
    }
  }

  /// Copies what the processor has decided to the published properties the screen draws.
  private func publishSelection() {
    guard usesSignals else {
      if pendingID != nil { pendingID = nil }
      if answersDirectly { answersDirectly = false }
      return
    }
    let offered = paused ? nil : processor.selection.offered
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

    /// Shows the countdown on one item without a camera, for design captures.
    func showPendingForSnapshot(_ id: String) {
      isEnabled = true
      method = .nodShake
      forcedPending = id
      publishSelection()
    }
  #endif
}
