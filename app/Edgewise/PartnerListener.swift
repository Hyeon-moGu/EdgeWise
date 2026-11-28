import AVFoundation
import Foundation
import Speech

/// Listens to the other person and turns their speech into text on this device, using
/// SpeechAnalyzer with volatile (still-changing) results so replies can be drafted before
/// they finish talking. Audio never leaves the device and is not stored.
@MainActor
final class PartnerListener: ObservableObject {
  enum State: Equatable {
    case off
    case preparing(String)
    case listening
    case failed(String)
  }

  @Published private(set) var state: State = .off

  /// Everything heard in the current stretch of speech so far; called repeatedly while the
  /// person is still talking.
  var onPartial: ((String) -> Void)?
  /// The finished stretch of speech, once they pause.
  var onFinal: ((String) -> Void)?

  var isOn: Bool {
    switch state {
    case .preparing, .listening: return true
    case .off, .failed: return false
    }
  }

  private let engine = AVAudioEngine()
  private var analyzer: SpeechAnalyzer?
  private var pump: AudioPump?
  private var resultsTask: Task<Void, Never>?
  private var commitTask: Task<Void, Never>?
  private var finalized = ""


  // MARK: - Control

  func start() async {
    guard !isOn else { return }
    state = .preparing("Starting…")
    do {
      guard await AVAudioApplication.requestRecordPermission() else {
        throw ListenerError.microphoneDenied
      }
      guard let locale = await SpeechTranscriber
        .supportedLocale(equivalentTo: Locale(identifier: "en-US")) else {
        throw ListenerError.unsupported
      }
      let transcriber = SpeechTranscriber(locale: locale,
                                          transcriptionOptions: [],
                                          reportingOptions: [.volatileResults, .fastResults],
                                          attributeOptions: [])
      if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
        state = .preparing("Downloading the English speech model…")
        try await request.downloadAndInstall()
      }
      guard let format = await SpeechAnalyzer
        .bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
        throw ListenerError.unsupported
      }

      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
      // While recording, system sounds are silenced by default, and the tick that says a nod
      // or a shake was seen is one. Someone answering with their head needs to hear it.
      try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
      try session.setActive(true)

      let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
      let input = engine.inputNode
      let inputFormat = input.outputFormat(forBus: 0)
      let pump = AudioPump(from: inputFormat, to: format, continuation: continuation)
      input.removeTap(onBus: 0)
      input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { buffer, _ in
        pump.push(buffer)
      }
      engine.prepare()
      try engine.start()

      let analyzer = SpeechAnalyzer(modules: [transcriber])
      try await analyzer.start(inputSequence: stream)
      self.analyzer = analyzer
      self.pump = pump

      resultsTask = Task { [weak self] in
        do {
          for try await result in transcriber.results {
            self?.handle(text: String(result.text.characters), isFinal: result.isFinal)
          }
        } catch {
          self?.fail(error)
        }
      }
      state = .listening
      print("[Listener] listening, input \(inputFormat.sampleRate) Hz -> \(format.sampleRate) Hz")
    } catch {
      fail(error)
    }
  }

  func stop() {
    teardown()
    state = .off
  }

  /// Drops microphone audio while the app itself is speaking, so it does not hear itself.
  func setPaused(_ paused: Bool) {
    pump?.setPaused(paused)
    #if DEBUG
      if Self.logsResults { print("[Listener] \(Self.stamp()) \(paused ? "paused" : "resumed")") }
    #endif
  }

  // MARK: - Results

  #if DEBUG
    /// Prints every result from the transcriber and every pause, timed, for `-live` runs.
    static var logsResults = false

    private static let clock: DateFormatter = {
      let formatter = DateFormatter()
      formatter.dateFormat = "HH:mm:ss.SSS"
      return formatter
    }()

    static func stamp() -> String { clock.string(from: Date()) }
  #endif

  private func handle(text: String, isFinal: Bool) {
    let piece = text.trimmingCharacters(in: .whitespacesAndNewlines)
    #if DEBUG
      if Self.logsResults {
        print("[Listener] \(Self.stamp()) \(isFinal ? "final" : "volatile"): \(piece)")
      }
    #endif
    if isFinal {
      if !piece.isEmpty {
        finalized = finalized.isEmpty ? piece : finalized + " " + piece
      }
      if !finalized.isEmpty { onPartial?(finalized) }
      scheduleCommit()
    } else {
      // Still talking: hold the turn open.
      commitTask?.cancel()
      let combined = [finalized, piece].filter { !$0.isEmpty }.joined(separator: " ")
      if !combined.isEmpty { onPartial?(combined) }
    }
  }

  private func scheduleCommit() {
    commitTask?.cancel()
    commitTask = Task { [weak self] in
      // How long a silence after finished speech counts as the end of their turn.
      try? await Task.sleep(for: AppConfig.shared.endOfTurnPause)
      guard !Task.isCancelled, let self else { return }
      let text = self.finalized
      self.finalized = ""
      if !text.isEmpty { self.onFinal?(text) }
    }
  }

  // MARK: - Teardown

  private func fail(_ error: Error) {
    print("[Listener] failed: \(error)")
    teardown()
    state = .failed(Self.message(for: error))
  }

  private func teardown() {
    commitTask?.cancel()
    resultsTask?.cancel()
    resultsTask = nil
    engine.inputNode.removeTap(onBus: 0)
    if engine.isRunning { engine.stop() }
    pump?.finish()
    pump = nil
    if let analyzer {
      Task { await analyzer.cancelAndFinishNow() }
    }
    analyzer = nil
    finalized = ""
  }

  private enum ListenerError: Error {
    case microphoneDenied
    case unsupported
  }

  private static func message(for error: Error) -> String {
    switch error {
    case ListenerError.microphoneDenied:
      return "Microphone access is off. Turn it on in Settings to listen."
    case ListenerError.unsupported:
      return "On-device speech recognition is not available on this device."
    default:
      return "Listening stopped. Tap Listen to try again."
    }
  }
}

/// Converts microphone buffers to the analyzer's format. Runs on the audio thread.
private final class AudioPump: @unchecked Sendable {
  private let converter: AVAudioConverter?
  private let target: AVAudioFormat
  private let continuation: AsyncStream<AnalyzerInput>.Continuation
  private let lock = NSLock()
  private var paused = false

  init(from source: AVAudioFormat, to target: AVAudioFormat,
       continuation: AsyncStream<AnalyzerInput>.Continuation) {
    self.target = target
    self.continuation = continuation
    converter = source == target ? nil : AVAudioConverter(from: source, to: target)
  }

  func setPaused(_ value: Bool) {
    lock.lock()
    paused = value
    lock.unlock()
  }

  func finish() {
    continuation.finish()
  }

  func push(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    let skip = paused
    lock.unlock()
    guard !skip else { return }

    guard let converter else {
      continuation.yield(AnalyzerInput(buffer: buffer))
      return
    }
    let ratio = target.sampleRate / buffer.format.sampleRate
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
    guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }

    var supplied = false
    var conversionError: NSError?
    let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
      if supplied {
        inputStatus.pointee = .noDataNow
        return nil
      }
      supplied = true
      inputStatus.pointee = .haveData
      return buffer
    }
    guard status != .error, output.frameLength > 0 else { return }
    continuation.yield(AnalyzerInput(buffer: output))
  }
}
