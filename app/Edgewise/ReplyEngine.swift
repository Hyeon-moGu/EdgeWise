import FirebaseAILogic
import Foundation
import FoundationModels
import UIKit

enum ReplySource {
  case onDevice
  case cloud
}

struct Suggestion {
  let replies: [Reply]
  let source: ReplySource
  let seconds: Double
  /// Device-only facts that were relevant but left out because the request went to the cloud.
  let withheldFacts: Int
}

/// Drafts replies through Firebase AI Logic, on-device first.
///
/// Every remark gets a request of its own, carrying the last few lines of the conversation.
/// An earlier design kept one model session for the whole conversation; measured on iPadOS
/// 27, a long session drifted into earlier topics ("Should I open the window a little?" got
/// "Yes, I need more tea." after a question about tea), while a fresh request took about as
/// long (about 1.5 s for four lines).
///
/// Where each request runs follows what it carries:
/// - No device-only facts: Firebase's `HybridModel`, the on-device Apple model first and
///   Gemini in the cloud if the device cannot answer.
/// - Device-only facts: the on-device model alone. If it fails or declines, one cloud request
///   is made with those facts removed (and counted, so the screen can say so).
/// - The user can turn the cloud off (`cloudAllowed`); then nothing goes to Gemini.
///
/// Replies are streamed as four numbered lines and parsed as they arrive: structured output
/// on-device took 4 to 14 s on an M1 iPad, plain text about one.
final class ReplyEngine: @unchecked Sendable {
  private lazy var ai = FirebaseAI.firebaseAI(backend: .googleAI())

  /// Serializes every model request: a session answers one prompt at a time, and the
  /// on-device model slows to a crawl when two requests compete.
  private let gate = SerialGate()

  // How the user talks, learned from sentences they typed. Set from the main actor and read
  // inside the gate, so it sits behind a lock.
  private let styleLock = NSLock()
  private var styleSummary: String?
  private var styleExamples: [String] = []

  /// - Parameters:
  ///   - summary: habits only, no quoted words; goes into the instructions of every
  ///     request, whichever model runs it.
  ///   - examples: the user's own sentences; only ever given to the on-device model.
  func setStyle(summary: String?, examples: [String]) {
    styleLock.withLock {
      styleSummary = summary
      styleExamples = examples
    }
  }

  private static let minimumUsableReplies = 2

  /// Set by the debug self-test, which only uses fictional lines.
  static var logsRawOutput = false
  /// Debug self-test with `-hintcloud`: send hints to the cloud model, to compare.
  static var hintsGoToCloud = false

  enum EngineError: Error {
    /// Every model either failed or declined to draft replies.
    case noUsableReplies
    /// The request needed the cloud model, and the user has turned it off.
    case cloudOff
  }

  var onDeviceAvailable: Bool {
    FirebaseAI.SystemLanguageModel.default.isAvailable
  }

  /// UserDefaults key for the user's "Use the cloud model" switch (on unless turned off).
  static let cloudKey = "allowCloud"

  /// False when the user has turned the cloud model off. Then nothing is sent to Gemini:
  /// no fallback draft, no photo, no fact extraction.
  var cloudAllowed: Bool {
    UserDefaults.standard.object(forKey: Self.cloudKey) as? Bool ?? true
  }

  /// False only on a device without an on-device model while the cloud is turned off.
  var canExtractFacts: Bool { onDeviceAvailable || cloudAllowed }

  // MARK: - Instructions

  private static let defaultConversationInstructions = """
  You draft replies for a person who cannot speak, to say aloud in a live conversation. \
  Each reply is one complete sentence of 3 to 10 words in the user's own voice: first \
  person, plain spoken English, about what was just said, and using the notes about the \
  user when they fit. Never repeat what the other person said. Never invent facts, plans, \
  people or excuses. Never mention being an assistant or an AI.
  """

  /// Remote Config can replace the instructions without an app update.
  private static var conversationInstructions: String {
    AppConfig.shared.replyInstructions ?? defaultConversationInstructions
  }

  /// Restated at the end of every turn. Measured on the on-device model: with the format only
  /// in the instructions it drifted into echoing the other person; with one line per turn it
  /// kept the four numbered lines every time.
  ///
  /// On iPadOS 27 the model shrank its replies to one or two words ("Yes.", "Good.") once
  /// the format line no longer asked for sentences, so the length is restated here too.
  ///
  /// The remark being answered is quoted in it too: after a question the user left
  /// unanswered (tea or coffee), the model answered the next one ("Should I open the window
  /// a little?") with "Yes, I need more tea."
  private static func formatReminder(for kind: RemarkKind, answering remark: String?) -> String {
    "Give four replies the user could say\(target(remark)), numbered 1 to 4, one per line: \(kind.slotMeanings) \(sentenceRule)"
  }

  private static func formatReminder(for direction: Direction, answering remark: String?)
    -> String {
    "Give four different replies the user could say\(target(remark)), numbered 1 to 4, one per line, all of this kind: \(direction.kind). \(sentenceRule)"
  }

  private static func target(_ remark: String?) -> String {
    remark.map { " to \"\(RemarkKind.focus(of: $0))\"" } ?? ""
  }

  private static let sentenceRule = "Each is a full sentence of 3 to 10 words."

  private static let memoryInstructions = """
  You note lasting facts that a person states about themselves. Use only the words of the \
  user's reply; never add, guess or infer anything that is not said there. If the reply \
  states a lasting fact about the user (a person in their life, a preference, a routine, \
  a plan, their background), restate it as one short third-person sentence, for example: \
  Has a daughter named Emily. At most two lines, one fact per line. Start a line with \
  [private] if it is about health, medication, money, legal matters or family conflict. \
  If the reply states no lasting fact, answer with the single word: none
  """

  // MARK: - Warming up

  /// Loads the on-device model ahead of the first request with a tiny one, so the first
  /// real reply does not wait for it.
  func prepare() async {
    guard onDeviceAvailable else { return }
    _ = try? await gate.enqueue { [self] in
      let start = ContinuousClock.now
      let session = ai.generativeModelSession(model: onDeviceModel(), instructions: instructions())
      _ = try await session.respond(to: "Reply with the single word: ready")
      print("[ReplyEngine] on-device model ready: \(String(format: "%.1f", Self.elapsed(since: start))) s")
    }
  }

  /// The drafting instructions plus, when known, how the user talks.
  private func instructions() -> String {
    let summary = styleLock.withLock { styleSummary }
    return [Self.conversationInstructions, summary].compactMap { $0 }.joined(separator: "\n")
  }

  // MARK: - Reply suggestions

  /// Drafts four replies to the latest turn. `onPartial` is called with the replies finished
  /// so far while the answer is still streaming.
  ///
  /// - Parameters:
  ///   - history: the committed turns, oldest first; the last few are sent.
  ///   - pendingPartner: what the other person has said so far, if they are still talking.
  ///   - kind: the kind of remark being answered, which decides what each slot holds.
  ///   - direction: nil for the usual four slots, or the single kind the user asked for.
  ///   - hint: a word or two the user typed for what they mean; all four replies are then
  ///     built on it (see `HintExpansion`).
  ///   - facts: remembered facts relevant to this turn.
  ///   - avoid: replies already shown for this turn.
  func suggest(history: [Turn], pendingPartner: String?, kind: RemarkKind,
               direction: Direction?, hint: String? = nil, facts: [MemoryFact],
               avoid: [String],
               onPartial: @escaping @MainActor ([Reply]) -> Void) async throws -> Suggestion {
    try await gate.enqueue { [self] in
      let start = ContinuousClock.now
      let privateFacts = facts.filter { $0.tier == .deviceOnly }
      let shareableFacts = facts.filter { $0.tier == .shareable }
      let roles: [SlotRole]
      let reminder: String
      if let hint {
        roles = Array(repeating: .hinted, count: 4)
        let remark = pendingPartner ?? history.last { $0.speaker == .partner }?.text
        reminder = HintExpansion.request(for: hint, answering: remark)
      } else {
        roles = direction.map { Array(repeating: $0.role, count: 4) } ?? kind.roles
        // A photo is talked about, not answered; anything else quotes what is answered.
        let remark = kind == .scene ? nil
          : pendingPartner ?? history.last { $0.speaker == .partner }?.text
        reminder = direction.map { Self.formatReminder(for: $0, answering: remark) }
          ?? Self.formatReminder(for: kind, answering: remark)
      }

      if let hint {
        return try await hintDraft(hint, history: history, pendingPartner: pendingPartner,
                                   reminder: reminder, roles: roles, facts: facts,
                                   shareableFacts: shareableFacts, avoid: avoid,
                                   withheld: privateFacts.count, start: start,
                                   onPartial: onPartial)
      }

      if onDeviceAvailable {
        // Device-only facts pin the request to the device; without them the SDK's hybrid
        // model may fall back to the cloud by itself.
        let pinned = !privateFacts.isEmpty || !cloudAllowed
        let model: any LanguageModelProvider = pinned
          ? onDeviceModel()
          : HybridModel(primary: onDeviceModel(), secondary: cloudModel())
        do {
          let (replies, source) = try await draft(model: model, pinned: pinned,
                                                  history: history,
                                                  pendingPartner: pendingPartner,
                                                  reminder: reminder, roles: roles,
                                                  facts: facts, avoid: avoid,
                                                  onPartial: onPartial)
          if replies.count >= Self.minimumUsableReplies {
            return Suggestion(replies: replies, source: source,
                              seconds: Self.elapsed(since: start), withheldFacts: 0)
          }
          print("[ReplyEngine] \(pinned ? "on-device" : "hybrid") request declined")
        } catch {
          if Task.isCancelled { throw CancellationError() }
          print("[ReplyEngine] \(pinned ? "on-device" : "hybrid") request failed: \(String(describing: error).prefix(160))")
        }
      }

      // A request that was cancelled (the other person kept talking, so a newer draft has
      // replaced this one) must not go on to the cloud.
      try Task.checkCancellation()

      // One cloud request with the device-only facts removed, unless the cloud is off.
      guard cloudAllowed else { throw EngineError.cloudOff }
      let replies = try await cloudDraft(history: history, pendingPartner: pendingPartner,
                                         reminder: reminder, roles: roles, hint: nil,
                                         facts: shareableFacts, avoid: avoid)
      guard replies.count >= Self.minimumUsableReplies else {
        throw EngineError.noUsableReplies
      }
      await onPartial(replies)
      return Suggestion(replies: replies, source: .cloud, seconds: Self.elapsed(since: start),
                        withheldFacts: privateFacts.count)
    }
  }

  /// One self-contained request, streamed as four numbered lines.
  ///
  /// - Parameter pinned: true when the model is the on-device one alone; only then are the
  ///   user's own typed sentences included as examples of how they talk.
  private func draft(model: any LanguageModelProvider, pinned: Bool, history: [Turn],
                     pendingPartner: String?, reminder: String, roles: [SlotRole],
                     facts: [MemoryFact], avoid: [String],
                     onPartial: @escaping @MainActor ([Reply]) -> Void) async throws
    -> (replies: [Reply], source: ReplySource) {
    var lines: [String] = []
    if !facts.isEmpty {
      lines.append("Notes about the user: " + facts.map(\.text).joined(separator: " "))
    }
    let examples = pinned ? styleLock.withLock { styleExamples } : []
    if !examples.isEmpty {
      lines.append("Things the user has said before, to show how they talk (do not reuse them): "
        + examples.joined(separator: " / "))
    }
    lines.append(contentsOf: history.suffix(6).map(Self.promptLine))
    if let pendingPartner {
      lines.append("Other person: \(pendingPartner)")
    }
    if !avoid.isEmpty {
      lines.append("The user wants different replies from these: \(avoid.joined(separator: " | "))")
    }
    lines.append(reminder)

    let session = ai.generativeModelSession(model: model, instructions: instructions())
    let remark = pendingPartner ?? history.last { $0.speaker == .partner }?.text
    var text = ""
    var version = ""
    var emitted = 0
    for try await snapshot in session.streamResponse(to: lines.joined(separator: "\n")) {
      text = snapshot.content
      version = snapshot.rawResponse.modelVersion
      let finished = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: avoid,
                                       complete: false)
      if finished.count > emitted {
        emitted = finished.count
        await onPartial(finished)
      }
    }
    // When the request is cancelled the stream simply ends instead of throwing. Without this
    // check the half-written answer would be read as "the model declined", and a cloud
    // request started for a draft nobody was waiting for any more.
    try Task.checkCancellation()
    if Self.logsRawOutput {
      print("[ReplyEngine] raw: \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
    }
    let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: avoid,
                                   complete: true)
    let source: ReplySource = pinned ? .onDevice : Self.source(of: version)
    return (Self.finished(parsed, roles: roles, hint: nil), source)
  }

  /// The replies to show once the model has finished. For a hint: the ones built on it, and
  /// no stand-ins, since "Yes." is not what the user typed towards. Otherwise a slot the
  /// model left unusable gets a plain stand-in, so four tiles can still be shown.
  private static func finished(_ parsed: [Reply], roles: [SlotRole], hint: String?) -> [Reply] {
    if let hint { return HintExpansion.built(on: hint, from: parsed, complete: true) }
    return ReplyParser.filling(parsed, roles: roles)
  }

  // MARK: - Replies built on a hint

  /// Sentences built on the user's own words, from a session of their own.
  ///
  /// Not the conversation session: measured on iPadOS 27, a hint turn left its pattern in
  /// the session ("Morning, I'll check first.") and the next request copied it ("Morning, I
  /// want soup for Emily."). A separate session sees only the last few lines and the hint,
  /// and leaves the conversation session as it was. On-device first; the cloud only if that
  /// fails and the user allows it, without the device-only facts.
  private func hintDraft(_ hint: String, history: [Turn], pendingPartner: String?,
                         reminder: String, roles: [SlotRole], facts: [MemoryFact],
                         shareableFacts: [MemoryFact], avoid: [String], withheld: Int,
                         start: ContinuousClock.Instant,
                         onPartial: @escaping @MainActor ([Reply]) -> Void) async throws
    -> Suggestion {
    // Only notes about what the hint names: measured, notes placed just before the request
    // pulled every sentence towards them and away from the question.
    let hintFacts = FactRanker.relevant(to: hint, in: facts, limit: 2)
    let hintShareable = hintFacts.filter { $0.tier == .shareable }
    if onDeviceAvailable, !Self.hintsGoToCloud {
      do {
        var lines: [String] = []
        if !hintFacts.isEmpty {
          lines.append("Notes about the user: " + hintFacts.map(\.text).joined(separator: " "))
        }
        lines.append(contentsOf: history.suffix(4).map(Self.promptLine))
        if let pendingPartner { lines.append("Other person: \(pendingPartner)") }
        lines.append(reminder)
        let session = ai.generativeModelSession(model: onDeviceModel(),
                                                instructions: instructions())
        let remark = pendingPartner ?? history.last { $0.speaker == .partner }?.text
        var text = ""
        var emitted = 0
        for try await snapshot in session.streamResponse(to: lines.joined(separator: "\n")) {
          text = snapshot.content
          let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: avoid,
                                         complete: false)
          let fitting = HintExpansion.built(on: hint, from: parsed, complete: false)
          if fitting.count > emitted {
            emitted = fitting.count
            await onPartial(fitting)
          }
        }
        try Task.checkCancellation()
        if Self.logsRawOutput {
          print("[ReplyEngine] raw hint: \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
        }
        let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: avoid,
                                       complete: true)
        let replies = HintExpansion.built(on: hint, from: parsed, complete: true)
        if !replies.isEmpty {
          return Suggestion(replies: replies, source: .onDevice,
                            seconds: Self.elapsed(since: start), withheldFacts: 0)
        }
        print("[ReplyEngine] on-device hint declined")
      } catch {
        if Task.isCancelled { throw CancellationError() }
        print("[ReplyEngine] on-device hint failed: \(String(describing: error).prefix(160))")
      }
    }
    try Task.checkCancellation()
    guard cloudAllowed else { throw EngineError.cloudOff }
    let replies = try await cloudDraft(history: history, pendingPartner: pendingPartner,
                                       reminder: reminder, roles: roles, hint: hint,
                                       facts: hintShareable, avoid: avoid)
    guard !replies.isEmpty else { throw EngineError.noUsableReplies }
    await onPartial(replies)
    return Suggestion(replies: replies, source: .cloud, seconds: Self.elapsed(since: start),
                      withheldFacts: withheld)
  }

  // MARK: - Cloud fallback for replies

  /// A self-contained cloud request, used when the on-device session fails or declines. It
  /// carries its own context and asks for the same four numbered lines.
  private func cloudDraft(history: [Turn], pendingPartner: String?, reminder: String,
                          roles: [SlotRole], hint: String?, facts: [MemoryFact],
                          avoid: [String]) async throws -> [Reply] {
    var lines: [String] = []
    if !facts.isEmpty {
      lines.append("Notes about the user: " + facts.map(\.text).joined(separator: " "))
    }
    lines.append(contentsOf: history.suffix(6).map(Self.promptLine))
    if let pendingPartner {
      lines.append("Other person: \(pendingPartner)")
    }
    if !avoid.isEmpty {
      lines.append("Do not repeat these earlier suggestions: \(avoid.joined(separator: " | "))")
    }
    lines.append(reminder)
    let session = ai.generativeModelSession(model: cloudModel(), instructions: instructions())
    let text = try await session.respond(to: lines.joined(separator: "\n")).content
    let remark = pendingPartner ?? history.last { $0.speaker == .partner }?.text
    let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: avoid,
                                   complete: true)
    return Self.finished(parsed, roles: roles, hint: hint)
  }

  // MARK: - Photo (cloud only)

  /// Describes a photo and drafts things to say about it. The on-device model cannot take
  /// images, so this always goes to the cloud; no remembered facts are sent with the photo.
  /// The returned description is plain text, so the conversation can carry on on-device.
  func suggest(about image: UIImage, history: [Turn]) async throws
    -> (scene: String, suggestion: Suggestion) {
    guard cloudAllowed else { throw EngineError.cloudOff }
    let start = ContinuousClock.now
    var lines: [String] = []
    if !history.isEmpty {
      lines.append("Conversation so far:")
      lines.append(contentsOf: history.suffix(6).map(Self.promptLine))
      lines.append("")
    }
    lines.append("""
    The user took this photo to talk about what is in it with the person they are with. \
    Describe the photo in one sentence, then write four different things the user could say \
    about it: for example asking for something in it, commenting on it, or asking a question. \
    First person, at most 9 words each.
    """)
    let session = ai.generativeModelSession(
      model: cloudModel(),
      instructions: "You help a person who cannot speak talk about what they are looking at."
    )
    let photo = Self.jpegPart(image)
    let response = try await session.respond(to: lines.joined(separator: "\n"), photo,
                                             generating: SceneReplies.self)
    let scene = response.content.scene.trimmingCharacters(in: .whitespacesAndNewlines)
    var seen = Set<String>()
    let replies = response.content.replies
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && !ReplyParser.looksLikeRefusal($0) && seen.insert($0.lowercased()).inserted }
      .prefix(4)
      .map { Reply(text: $0) }
    guard replies.count >= Self.minimumUsableReplies else { throw EngineError.noUsableReplies }
    let suggestion = Suggestion(replies: replies, source: .cloud,
                                seconds: Self.elapsed(since: start), withheldFacts: 0)
    return (scene, suggestion)
  }

  /// Keeps the upload small: a 768-point JPEG is plenty for describing a scene, and a full
  /// camera photo would take seconds longer to send.
  private static func jpegPart(_ image: UIImage, maxSide: CGFloat = 768) -> InlineDataPart {
    let size = image.size
    let scale = min(1, maxSide / max(size.width, size.height, 1))
    let target = CGSize(width: size.width * scale, height: size.height * scale)
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: target))
    }
    let data = resized.jpegData(compressionQuality: 0.6) ?? Data()
    print("[ReplyEngine] photo upload: \(data.count / 1024) KB")
    return InlineDataPart(data: data, mimeType: "image/jpeg")
  }

  // MARK: - Memory extraction

  /// Pulls durable facts out of one exchange. Runs on-device when the model is available and
  /// never falls back from there; devices without it use the cloud model.
  func extractFacts(partner: String, spoken: String) async throws -> [FactParser.FoundFact] {
    try await gate.enqueue { [self] in
      guard canExtractFacts else { return [] }
      let prompt = """
      The other person said: "\(partner)"
      The user replied: "\(spoken)"
      """
      let model: any LanguageModelProvider = onDeviceAvailable ? onDeviceModel() : cloudModel()
      let session = ai.generativeModelSession(model: model,
                                              instructions: Self.memoryInstructions)
      let text = try await session.respond(to: prompt).content
      if Self.logsRawOutput {
        print("[ReplyEngine] raw facts: \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
      }
      // A small model sometimes makes a fact up. Keep only facts whose words appear in what
      // the user said, or in what the other person said when the user agreed with it.
      let source = FactParser.groundingSource(partner: partner, spoken: spoken)
      return FactParser.parse(text).filter { FactParser.isGrounded($0.text, in: source) }
    }
  }

  // MARK: - Firebase AI Logic plumbing

  private func onDeviceModel() -> FirebaseAI.SystemLanguageModel {
    // Permissive guardrails: an AAC user has to be able to talk about pain, medication and
    // strong feelings without the model refusing.
    FirebaseAI.SystemLanguageModel(useCase: .general,
                                   guardrails: .permissiveContentTransformations)
  }

  private func cloudModel() -> GeminiModel {
    ai.geminiModel(name: AppConfig.shared.cloudModelName)
  }

  private static func source(of modelVersion: String) -> ReplySource {
    modelVersion.lowercased().contains("apple") ? .onDevice : .cloud
  }

  private static func name(_ source: ReplySource) -> String {
    source == .onDevice ? "on-device" : "cloud"
  }

  private static func promptLine(_ turn: Turn) -> String {
    switch turn.speaker {
    case .partner: return "Other person: \(turn.text)"
    case .user: return "The user said: \(turn.text)"
    case .scene: return "The user is looking at: \(turn.text)"
    }
  }

  private static func elapsed(since start: ContinuousClock.Instant) -> Double {
    let duration = ContinuousClock.now - start
    return Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
  }
}

/// Runs operations one after another, in the order they were submitted. Cancelling the
/// caller cancels its operation, and the next one starts as soon as that has unwound.
actor SerialGate {
  private var tail: Task<Void, Never>?

  func enqueue<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws
    -> T {
    let previous = tail
    let task = Task<T, Error> {
      await previous?.value
      try Task.checkCancellation()
      return try await operation()
    }
    tail = Task { _ = try? await task.value }
    return try await withTaskCancellationHandler {
      try await task.value
    } onCancel: {
      task.cancel()
    }
  }
}
