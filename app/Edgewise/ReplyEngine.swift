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
/// One conversation is one model session. Firebase's `HybridModel` chooses the model when the
/// session starts: the on-device Apple model where it is available, Gemini in the cloud
/// otherwise. After the first exchange the SDK no longer switches models, so the engine knows
/// which side the conversation runs on and applies the privacy rule to it: device-only facts
/// are added to prompts only when the session is on-device.
///
/// What can reach the cloud: when the on-device session fails or declines, one request with
/// the last few lines of the conversation and the shareable facts; a photo the user takes;
/// and, on a device without an on-device model, everything. The user can turn the cloud off
/// (`cloudAllowed`), after which none of these are sent.
///
/// Why one session and plain text: measured on an M1 iPad, a fresh prompt with structured
/// (JSON-constrained) output took 4 to 14 seconds, while the next turn of an existing session
/// streamed as plain text showed its first words in about 0.3 seconds and finished in about
/// one. Replies are therefore streamed as four numbered lines and parsed as they arrive.
final class ReplyEngine: @unchecked Sendable {
  private lazy var ai = FirebaseAI.firebaseAI(backend: .googleAI())

  /// Serializes every model request: a session answers one prompt at a time, and the
  /// on-device model slows to a crawl when two requests compete.
  private let gate = SerialGate()

  // Conversation session state. Only touched inside `gate` operations.
  private var session: GenerativeModelSession?
  private var sessionSource: ReplySource = .cloud
  private var sentTurns = Set<UUID>()
  private var sentFacts = Set<UUID>()
  private var turnsInSession = 0
  /// Whether the session was started with the cloud allowed. A session started under the
  /// other setting is replaced before it is used again.
  private var sessionAllowsCloud = true

  // How the user talks, learned from sentences they typed. Set from the main actor and read
  // inside the gate, so it sits behind a lock.
  private let styleLock = NSLock()
  private var styleSummary: String?
  private var styleExamples: [String] = []
  private var sentStyleExamples = false

  /// - Parameters:
  ///   - summary: habits only, no quoted words; goes into the instructions of the next
  ///     session, whichever model runs it.
  ///   - examples: the user's own sentences; given once per session, and only to an
  ///     on-device session.
  func setStyle(summary: String?, examples: [String]) {
    styleLock.withLock {
      styleSummary = summary
      styleExamples = examples
    }
  }

  /// The on-device context window is small (4,096 tokens); start a new session well before
  /// a long conversation fills it.
  private static let maximumTurnsPerSession = 18
  /// Past this many turns the session is replaced at the next quiet moment (right after the
  /// user has spoken), so the few seconds a new session takes do not fall inside a request.
  private static let renewAfterTurns = 12
  private static let minimumUsableReplies = 2

  /// Set by the debug self-test, which only uses fictional lines.
  static var logsRawOutput = false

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
  Replies are short, first person, plain spoken English, at most 8 words, and never repeat \
  what the other person said. Never invent facts, plans, people or excuses. Never mention \
  being an assistant or an AI.
  """

  /// Remote Config can replace the instructions without an app update.
  private static var conversationInstructions: String {
    AppConfig.shared.replyInstructions ?? defaultConversationInstructions
  }

  /// Restated at the end of every turn. Measured on the on-device model: with the format only
  /// in the instructions it drifted into echoing the other person; with one line per turn it
  /// kept the four numbered lines every time.
  private static func formatReminder(for kind: RemarkKind) -> String {
    "Give four replies the user could say, numbered 1 to 4, one per line: \(kind.slotMeanings)"
  }

  private static func formatReminder(for direction: Direction) -> String {
    "Give four different replies the user could say, numbered 1 to 4, one per line, all of this kind: \(direction.kind)."
  }

  private static let memoryInstructions = """
  You note lasting facts that a person states about themselves. Use only the words of the \
  user's reply; never add, guess or infer anything that is not said there. If the reply \
  states a lasting fact about the user (a person in their life, a preference, a routine, \
  a plan, their background), restate it as one short third-person sentence, for example: \
  Has a daughter named Emily. At most two lines, one fact per line. Start a line with \
  [private] if it is about health, medication, money, legal matters or family conflict. \
  If the reply states no lasting fact, answer with the single word: none
  """

  // MARK: - Conversation session

  /// Starts the conversation session ahead of the first request, so the wait for the model to
  /// load and read its instructions happens when nobody is waiting for a reply.
  func prepare() async {
    _ = try? await gate.enqueue { [self] in try await ensureSession() }
  }

  /// Replaces a session that is getting long, while nobody is waiting for replies.
  func renewIfAging() async {
    _ = try? await gate.enqueue { [self] in
      guard session != nil, turnsInSession >= Self.renewAfterTurns else { return }
      session = nil
      try await ensureSession()
    }
  }

  /// Forgets the conversation and starts a new session.
  func resetConversation() async {
    _ = try? await gate.enqueue { [self] in
      session = nil
      try await ensureSession()
    }
  }

  private func ensureSession() async throws {
    let allowCloud = cloudAllowed
    if session != nil, turnsInSession < Self.maximumTurnsPerSession,
       sessionAllowsCloud == allowCloud {
      return
    }
    session = nil
    guard allowCloud || onDeviceAvailable else { throw EngineError.cloudOff }
    let start = ContinuousClock.now
    // With the cloud turned off the session is given the on-device model alone, so there is
    // no cloud model for it to fall back to.
    let fresh = allowCloud
      ? ai.generativeModelSession(
        model: HybridModel(primary: onDeviceModel(), secondary: cloudModel()),
        instructions: instructions()
      )
      : ai.generativeModelSession(model: onDeviceModel(), instructions: instructions())
    // The first exchange decides which model this conversation runs on. It is a made-up
    // line, so it is safe whichever side answers, and it leaves the model one example of the
    // format in its own words.
    let response = try await fresh.respond(
      to: "Other person: Is this seat taken?\n\(Self.formatReminder(for: .yesNo))"
    )
    sessionSource = allowCloud ? Self.source(of: response.rawResponse.modelVersion) : .onDevice
    sessionAllowsCloud = allowCloud
    session = fresh
    sentTurns = []
    sentFacts = []
    sentStyleExamples = false
    turnsInSession = 0
    print("[ReplyEngine] conversation session ready: \(Self.name(sessionSource)), \(String(format: "%.1f", Self.elapsed(since: start))) s")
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
  ///   - history: the committed turns, oldest first. Only turns the session has not seen yet
  ///     are sent.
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
        reminder = HintExpansion.request(for: hint)
      } else {
        roles = direction.map { Array(repeating: $0.role, count: 4) } ?? kind.roles
        reminder = direction.map(Self.formatReminder(for:)) ?? Self.formatReminder(for: kind)
      }
      // The user asked for these words in particular, so even one fitting reply is an answer.
      let enough = hint == nil ? Self.minimumUsableReplies : 1

      do {
        try await ensureSession()
        let allowed = sessionSource == .onDevice ? facts : shareableFacts
        let replies = try await streamTurn(history: history, pendingPartner: pendingPartner,
                                           reminder: reminder, roles: roles, hint: hint,
                                           facts: allowed, avoid: avoid, onPartial: onPartial)
        if replies.count >= enough {
          return Suggestion(replies: replies, source: sessionSource,
                            seconds: Self.elapsed(since: start),
                            withheldFacts: sessionSource == .cloud ? privateFacts.count : 0)
        }
        print("[ReplyEngine] \(Self.name(sessionSource)) session declined")
      } catch {
        if Task.isCancelled { throw CancellationError() }
        // Context window full, guardrail error, model busy: drop the session so the next
        // request starts a clean one.
        print("[ReplyEngine] session failed, starting over next time: \(String(describing: error).prefix(160))")
        session = nil
      }

      // A request that was cancelled (the other person kept talking, so a newer draft has
      // replaced this one) must not go on to the cloud.
      try Task.checkCancellation()

      // One-off cloud request with the device-only facts removed, unless the user has turned
      // the cloud off. Only worth trying when the conversation was on-device; a failed cloud
      // session would fail here too.
      guard cloudAllowed else { throw EngineError.cloudOff }
      guard sessionSource == .onDevice || session == nil else {
        throw EngineError.noUsableReplies
      }
      let replies = try await cloudDraft(history: history, pendingPartner: pendingPartner,
                                         reminder: reminder, roles: roles, hint: hint,
                                         facts: shareableFacts, avoid: avoid)
      guard replies.count >= enough else {
        throw EngineError.noUsableReplies
      }
      await onPartial(replies)
      return Suggestion(replies: replies, source: .cloud, seconds: Self.elapsed(since: start),
                        withheldFacts: privateFacts.count)
    }
  }

  /// One turn of the conversation session, streamed as four numbered lines.
  private func streamTurn(history: [Turn], pendingPartner: String?, reminder: String,
                          roles: [SlotRole], hint: String?, facts: [MemoryFact],
                          avoid: [String],
                          onPartial: @escaping @MainActor ([Reply]) -> Void) async throws
    -> [Reply] {
    guard let session else { throw EngineError.noUsableReplies }
    let newFacts = facts.filter { !sentFacts.contains($0.id) }
    let newTurns = history.filter { !sentTurns.contains($0.id) }

    // The user's own sentences go to an on-device session only, once.
    let examples = sessionSource == .onDevice && !sentStyleExamples
      ? styleLock.withLock { styleExamples } : []

    var lines: [String] = []
    if !newFacts.isEmpty {
      lines.append("Notes about the user: " + newFacts.map(\.text).joined(separator: " "))
    }
    if !examples.isEmpty {
      lines.append("Things the user has said before, to show how they talk (do not reuse them): "
        + examples.joined(separator: " / "))
    }
    lines.append(contentsOf: newTurns.map(Self.promptLine))
    if let pendingPartner {
      lines.append("Other person: \(pendingPartner)")
    }
    // A hint already says what the user wants instead, so the general line is left out.
    if newTurns.isEmpty && pendingPartner == nil && hint == nil || !avoid.isEmpty {
      lines.append("The user wants different replies from the ones before.")
    }
    lines.append(reminder)

    let remark = pendingPartner ?? history.last { $0.speaker == .partner }?.text
    var text = ""
    var emitted = 0
    for try await snapshot in session.streamResponse(to: lines.joined(separator: "\n")) {
      text = snapshot.content
      var finished = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: avoid,
                                       complete: false)
      if let hint {
        finished = HintExpansion.built(on: hint, from: finished, complete: false)
      }
      if finished.count > emitted {
        emitted = finished.count
        await onPartial(finished)
      }
    }
    // When the request is cancelled the stream simply ends instead of throwing. Without this
    // check the half-written answer was read as "the model declined": the turn was counted,
    // and a cloud request was started for a draft nobody was waiting for any more.
    try Task.checkCancellation()
    if Self.logsRawOutput {
      print("[ReplyEngine] raw: \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
    }
    // Only now does the session's history contain these turns and facts.
    sentTurns.formUnion(newTurns.map(\.id))
    sentFacts.formUnion(newFacts.map(\.id))
    if !examples.isEmpty { sentStyleExamples = true }
    turnsInSession += 1
    let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: avoid,
                                   complete: true)
    return Self.finished(parsed, roles: roles, hint: hint)
  }

  /// The replies to show once the model has finished. For a hint: the ones built on it, and
  /// no stand-ins, since "Yes." is not what the user typed towards. Otherwise a slot the
  /// model left unusable gets a plain stand-in, so four tiles can still be shown.
  private static func finished(_ parsed: [Reply], roles: [SlotRole], hint: String?) -> [Reply] {
    if let hint { return HintExpansion.built(on: hint, from: parsed, complete: true) }
    return ReplyParser.filling(parsed, roles: roles)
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
