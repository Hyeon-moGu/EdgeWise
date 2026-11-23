import AVFoundation
import Foundation

/// Speaks the chosen reply aloud. Needs no language model, so it works even when every
/// model is unavailable.
@MainActor
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
  @Published private(set) var isSpeaking = false
  @Published private(set) var voiceName = ""

  /// Set while live listening owns the audio session (play and record), so speaking does not
  /// switch it to playback-only and cut the microphone off.
  var sharesRecordingSession = false

  private let synthesizer = AVSpeechSynthesizer()
  private var voice: AVSpeechSynthesisVoice?
  /// The utterance being spoken now. Starting a new one cancels the old one, and the old
  /// one's "cancelled" callback arrives after the new one has started: without this it
  /// marked the app as silent while it was still talking, the microphone opened, and the
  /// app transcribed its own voice as the other person.
  private var current: ObjectIdentifier?
  private var watchdog: Task<Void, Never>?

  override init() {
    super.init()
    synthesizer.delegate = self
    refreshVoice()
  }

  func speak(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if !sharesRecordingSession {
      try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio,
                                                       options: [.duckOthers])
      try? AVAudioSession.sharedInstance().setActive(true)
    }
    if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    let utterance = AVSpeechUtterance(string: trimmed)
    utterance.voice = voice
    let id = ObjectIdentifier(utterance)
    current = id
    isSpeaking = true
    synthesizer.speak(utterance)

    // If the "finished" callback never comes, the microphone would stay muted for good.
    // Speech runs at roughly three words a second; allow far longer than that.
    watchdog?.cancel()
    let limit = 6 + Double(trimmed.split(separator: " ").count) * 1.5
    watchdog = Task { [weak self] in
      try? await Task.sleep(for: .seconds(limit))
      if !Task.isCancelled { self?.ended(id) }
    }
  }

  private func ended(_ id: ObjectIdentifier) {
    guard current == id else { return }
    current = nil
    watchdog?.cancel()
    isSpeaking = false
  }

  /// Asks for access to the user's Personal Voice, then picks the best voice available.
  func requestPersonalVoice() {
    AVSpeechSynthesizer.requestPersonalVoiceAuthorization { [weak self] _ in
      Task { @MainActor in self?.refreshVoice() }
    }
  }

  /// Personal Voice if the user granted access, otherwise the highest-quality English voice.
  func refreshVoice() {
    let voices = AVSpeechSynthesisVoice.speechVoices()
    let personal = voices.first { $0.voiceTraits.contains(.isPersonalVoice) }
    let english = voices
      .filter { $0.language == "en-US" }
      .max { $0.quality.rawValue < $1.quality.rawValue }
    voice = personal ?? english ?? AVSpeechSynthesisVoice(language: "en-US")
    voiceName = personal != nil ? "Personal Voice" : (voice?.name ?? "System voice")
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer,
                                     didFinish utterance: AVSpeechUtterance) {
    let id = ObjectIdentifier(utterance)
    Task { @MainActor in self.ended(id) }
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer,
                                     didCancel utterance: AVSpeechUtterance) {
    let id = ObjectIdentifier(utterance)
    Task { @MainActor in self.ended(id) }
  }
}
