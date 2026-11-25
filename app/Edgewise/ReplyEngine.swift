import FirebaseAILogic
import Foundation
import FoundationModels
import UIKit

struct Suggestion {
  let replies: [Reply]
  let source: ReplySource
  let seconds: Double
  /// Relevant device-only facts left out because the request could reach the cloud.
  let withheldFacts: Int
  let factsUsed: Int
  /// Why the replies came from `source`.
  let reason: RouteReason
  /// True when a device-only fact was in the request these replies were drafted from, so
  /// whichever of them is said stays out of later requests to the cloud.
  var drawsOnPrivateFacts = false
  /// What the model wrote, before any check; for the debug evaluation.
  var rawText = ""
  var sentFacts: [String] = []
}

/// Drafts replies through Firebase AI Logic, on-device first.
///
/// Each remark gets a fresh session with only the last few lines of the conversation: a
/// session kept for a whole conversation drifts back into earlier topics.
///
/// `RoutePlan` decides where a request runs and `DraftPrompt` what it carries:
/// - An ordinary draft: `HybridModel`, on-device Apple model first, Gemini behind it. With a
///   device-only fact relevant, the on-device model alone.
/// - After "Different replies" or a hint: Gemini first, the on-device model behind it, since
///   the user has said the on-device draft is not what they mean.
/// - A request that may reach Gemini never carries a device-only fact.
/// - With the cloud turned off (`cloudAllowed`), nothing goes to Gemini.
///
/// Replies stream as four numbered plain-text lines, parsed as they arrive so tiles appear
/// early; structured output is far slower on the device.
final class ReplyEngine: @unchecked Sendable {
  private lazy var ai = FirebaseAI.firebaseAI(backend: .googleAI())

  /// Serializes model requests: the on-device model slows to a crawl when two compete.
  private let gate = SerialGate()

  // Set on the main actor and read inside the gate, hence the lock.
  private let styleLock = NSLock()
  private var styleSummary: String?

  /// Sets how the user talks: habits only, no quoted words, sent with every request to either
  /// model. The sentences the user typed are never sent.
  func setStyle(summary: String?) {
    styleLock.withLock { styleSummary = summary }
  }

  private static let minimumUsableReplies = 2

  // Debug switches; constants in release, so nothing can print what the models wrote.
  #if DEBUG
    /// Set by the debug self-test, which only uses fictional lines.
    static var logsRawOutput = false
    /// Set by `-hintdevice`: draft hints on the device first, for comparison.
    static var hintsStayOnDevice = false
    /// Set by `-trialwording`: ask with `RemarkKind.trialSlotMeanings`, for comparison.
    static var usesTrialWording = false
  #else
    static let logsRawOutput = false
    static let hintsStayOnDevice = false
    static let usesTrialWording = false
  #endif

  /// How long Gemini may stay silent before the on-device model takes over. It limits
  /// silence, not the whole answer; `cloudStepLimit` does that.
  private static let cloudReplyTimeout: TimeInterval = 6
  private static let cloudPhotoTimeout: TimeInterval = 20
  /// The longest a step that asks the cloud first may take in all, device fallback included.
  private static let cloudStepLimit: Duration = .seconds(10)

  enum EngineError: Error {
    /// Every model either failed or declined to draft replies.
    case noUsableReplies
    /// The request needed the cloud model, and the user has turned it off.
    case cloudOff
    /// A step that asks the cloud first ran past `cloudStepLimit`.
    case timedOut
  }

  var onDeviceAvailable: Bool {
    FirebaseAI.SystemLanguageModel.default.isAvailable
  }

  /// UserDefaults key for the user's "Use the cloud model" switch (on unless turned off).
  static let cloudKey = "allowCloud"

  /// False when the user has turned the cloud off; then nothing at all is sent to Gemini.
  var cloudAllowed: Bool {
    UserDefaults.standard.object(forKey: Self.cloudKey) as? Bool ?? true
  }

  /// Facts are learned on the device only: what is learned from the user's own sentences is
  /// what the app promises to keep there.
  var canExtractFacts: Bool { onDeviceAvailable }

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

  /// A stable FNV-1a code for the wording of every request, to tell evaluation runs apart.
  static var requestFingerprint: String {
    let kinds: [RemarkKind] = [.yesNo, .choice, .open, .statement, .scene]
    let parts = [conversationInstructions, memoryInstructions,
                 HintExpansion.request(for: "word", answering: "Remark?")]
      + kinds.map { formatReminder(for: $0, answering: "Remark?") }
      + Direction.allCases.map { formatReminder(for: $0, answering: "Remark?") }
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in parts.joined(separator: "\n").utf8 {
      hash ^= UInt64(byte)
      hash = hash &* 0x0000_0100_0000_01b3
    }
    return String(hash, radix: 16)
  }

  /// The format line closing every request, quoting the remark: without it the on-device
  /// model echoes the other person, answers in one word or answers an earlier question.
  private static func formatReminder(for kind: RemarkKind, answering remark: String?) -> String {
    let meanings = usesTrialWording ? kind.trialSlotMeanings : kind.slotMeanings
    return "Give four replies the user could say\(target(remark)), numbered 1 to 4, one per line: \(meanings) \(sentenceRule)"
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

  /// Warms both models with tiny requests so the first real reply does not wait; the cloud
  /// one carries nothing from the conversation.
  func prepare() async {
    if cloudAllowed {
      Task.detached { [self] in
        let start = ContinuousClock.now
        let session = ai.generativeModelSession(model: cloudModel(timeout: Self.cloudPhotoTimeout),
                                                instructions: "Reply with one word.")
        do {
          _ = try await session.respond(to: "Reply with the single word: ready")
          print("[ReplyEngine] cloud model ready: \(String(format: "%.1f", Self.elapsed(since: start))) s")
        } catch {
          print("[ReplyEngine] cloud model not reached after \(String(format: "%.1f", Self.elapsed(since: start))) s: \(String(describing: error).prefix(120))")
        }
      }
    }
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

  /// Drafts four replies to the latest turn, calling `onPartial` with those finished so far.
  ///
  /// - Parameters:
  ///   - pendingPartner: What the other person has said so far, if they are still talking.
  ///   - direction: The single kind of reply the user asked for, or nil for the usual slots.
  ///   - hint: Words the user typed for what they mean; every reply is built on them.
  ///   - avoid: Replies already shown for this turn.
  func suggest(history: [Turn], pendingPartner: String?, kind: RemarkKind,
               direction: Direction?, hint: String? = nil, askedForDifferent: Bool = false,
               facts: [MemoryFact], avoid: [String],
               onPartial: @escaping @MainActor ([Reply]) -> Void) async throws -> Suggestion {
    try await gate.enqueue { [self] in
      let start = ContinuousClock.now
      let remark = pendingPartner ?? history.last { $0.speaker == .partner }?.text
      let roles: [SlotRole]
      let reminder: String
      let requestFacts: [MemoryFact]
      if let hint {
        roles = Array(repeating: .hinted, count: 4)
        reminder = HintExpansion.request(for: hint, answering: remark)
        // Only facts about what the hint names: facts placed just before the request pull
        // every sentence towards them and away from the question.
        requestFacts = FactRanker.relevant(to: hint, in: facts, limit: 2)
      } else {
        roles = direction.map { Array(repeating: $0.role, count: 4) } ?? kind.roles
        // A photo is talked about, not answered; anything else quotes what is answered.
        let answering = kind == .scene ? nil : remark
        reminder = direction.map { Self.formatReminder(for: $0, answering: answering) }
          ?? Self.formatReminder(for: kind, answering: answering)
        requestFacts = facts
      }
      let request = DraftRequest(history: history, pendingPartner: pendingPartner,
                                 facts: requestFacts,
                                 avoid: avoid, reminder: reminder, isHint: hint != nil)
      guard let plan = RoutePlan.decide(
        onDeviceAvailable: onDeviceAvailable, cloudAllowed: cloudAllowed,
        privateFactsRelevant: request.hasPrivateFacts, askedForDifferent: askedForDifferent,
        hint: hint != nil && !Self.hintsStayOnDevice
      ) else { throw EngineError.cloudOff }

      for step in plan.steps {
        // A cancelled request (a newer draft replaced it) must not go on to another model.
        try Task.checkCancellation()
        do {
          let limit = step == .cloudThenDevice || step == .cloud ? Self.cloudStepLimit : nil
          let (replies, source, raw) = try await Self.within(limit) { [self] in
            try await draft(request, step: step, plan: plan, roles: roles, remark: remark,
                            hint: hint, onPartial: onPartial)
          }
          let usable = hint == nil ? replies.count >= Self.minimumUsableReplies : !replies.isEmpty
          if usable {
            return Suggestion(replies: replies, source: source,
                              seconds: Self.elapsed(since: start),
                              withheldFacts: DraftPrompt.withheld(request, for: step),
                              factsUsed: DraftPrompt.facts(request, for: step).count,
                              reason: plan.reason(after: step, ranOn: source),
                              drawsOnPrivateFacts: DraftPrompt.facts(request, for: step)
                                .contains { $0.tier == .deviceOnly },
                              rawText: raw,
                              sentFacts: DraftPrompt.facts(request, for: step).map(\.text))
          }
          print("[ReplyEngine] \(step) request declined")
        } catch {
          if Task.isCancelled { throw CancellationError() }
          print("[ReplyEngine] \(step) request failed: \(String(describing: error).prefix(160))")
        }
      }
      throw plan.reason == .cloudOff ? EngineError.cloudOff : EngineError.noUsableReplies
    }
  }

  /// Runs `operation`, throwing `EngineError.timedOut` once `limit` has passed since the
  /// start; the SDK's own limit restarts with every streamed piece.
  private static func within<T: Sendable>(_ limit: Duration?,
                                          _ operation: @escaping @Sendable () async throws -> T)
    async throws -> T {
    guard let limit else { return try await operation() }
    return try await withThrowingTaskGroup(of: T.self) { group in
      group.addTask { try await operation() }
      group.addTask {
        try await Task.sleep(for: limit)
        throw EngineError.timedOut
      }
      defer { group.cancelAll() }
      guard let first = try await group.next() else { throw EngineError.timedOut }
      return first
    }
  }

  /// Sends one request to the models `step` allows and parses the answer as it streams.
  private func draft(_ request: DraftRequest, step: RoutePlan.Step, plan: RoutePlan,
                     roles: [SlotRole], remark: String?, hint: String?,
                     onPartial: @escaping @MainActor ([Reply]) -> Void) async throws
    -> (replies: [Reply], source: ReplySource, raw: String) {
    let model: any LanguageModelProvider
    switch step {
    case .device: model = onDeviceModel()
    case .deviceThenCloud: model = HybridModel(primary: onDeviceModel(), secondary: cloudModel())
    case .cloudThenDevice: model = HybridModel(primary: cloudModel(), secondary: onDeviceModel())
    case .cloud: model = cloudModel()
    }
    let session = ai.generativeModelSession(model: model, instructions: instructions())
    // Sentences built on a hint are judged by `HintExpansion` instead of the slot checks.
    let context = hint == nil
      ? ReplyCheck.context(history: request.history, pendingPartner: request.pendingPartner,
                           facts: DraftPrompt.facts(request, for: step))
      : nil
    var text = ""
    var version = ""
    var emitted = 0
    let prompt = DraftPrompt.text(request, for: step, in: plan)
    for try await snapshot in session.streamResponse(to: prompt) {
      text = snapshot.content
      version = snapshot.rawResponse.modelVersion
      let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark,
                                     excluding: request.avoid, context: context,
                                     complete: false)
      let shown = hint.map { HintExpansion.built(on: $0, from: parsed, complete: false) }
        ?? parsed
      if shown.count > emitted {
        emitted = shown.count
        await onPartial(shown)
      }
    }
    // A cancelled stream ends instead of throwing. Without this check the half-written answer
    // would count as declined, and another model would be asked for a draft nobody awaits.
    try Task.checkCancellation()
    let source: ReplySource = step == .device ? .onDevice : Self.source(of: version)
    if Self.logsRawOutput {
      // An odd reply is often a sent fact pushed into an answer it has nothing to do with.
      let sent = DraftPrompt.facts(request, for: step).map(\.text)
      if !sent.isEmpty { print("[ReplyEngine] facts sent: \(sent.joined(separator: " | "))") }
      print("[ReplyEngine] raw\(hint == nil ? "" : " hint"): \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
      print("[ReplyEngine] route: \(step), answered \(Self.name(source))")
    }
    let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: request.avoid,
                                   context: context, complete: true)
    return (Self.finished(parsed, roles: roles, hint: hint), source, text)
  }

  /// The replies to show once the model has finished: for a hint only those built on it;
  /// otherwise every slot, with a plain stand-in where the model's line was unusable.
  private static func finished(_ parsed: [Reply], roles: [SlotRole], hint: String?) -> [Reply] {
    if let hint { return HintExpansion.built(on: hint, from: parsed, complete: true) }
    return ReplyParser.filling(parsed, roles: roles)
  }

  // MARK: - Photo (cloud only)

  /// Describes a photo and drafts things to say about it, always in the cloud since the
  /// on-device model cannot take images; no remembered facts go with the photo.
  func suggest(about image: UIImage, history: [Turn]) async throws
    -> (scene: String, suggestion: Suggestion) {
    guard cloudAllowed else { throw EngineError.cloudOff }
    let start = ContinuousClock.now
    var lines: [String] = []
    if history.contains(where: { !$0.staysOnDevice }) {
      lines.append("Conversation so far:")
      // Like every request to the cloud, without the lines that stay on the device.
      lines.append(contentsOf: history.filter { !$0.staysOnDevice }
        .suffix(DraftPrompt.cloudHistoryLines).map(DraftPrompt.promptLine))
      lines.append("")
    }
    lines.append("""
    The user took this photo to talk about what is in it with the person they are with. \
    Describe the photo in one sentence, then write four different things the user could say \
    about it: for example asking for something in it, commenting on it, or asking a question. \
    First person, at most 9 words each.
    """)
    let session = ai.generativeModelSession(
      model: cloudModel(timeout: Self.cloudPhotoTimeout),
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
      .map { Reply(text: ReplyParser.calm($0)) }
    guard replies.count >= Self.minimumUsableReplies else { throw EngineError.noUsableReplies }
    let suggestion = Suggestion(replies: replies, source: .cloud,
                                seconds: Self.elapsed(since: start), withheldFacts: 0,
                                factsUsed: 0, reason: .photo)
    return (scene, suggestion)
  }

  /// Shrinks the photo to a small JPEG: plenty for describing a scene, and quick to send.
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

  /// Pulls durable facts out of one exchange, on the device only (see `canExtractFacts`).
  func extractFacts(partner: String, spoken: String) async throws -> [FactParser.FoundFact] {
    try await gate.enqueue { [self] in
      guard canExtractFacts else { return [] }
      let prompt = """
      The other person said: "\(partner)"
      The user replied: "\(spoken)"
      """
      let session = ai.generativeModelSession(model: onDeviceModel(),
                                              instructions: Self.memoryInstructions)
      let text = try await session.respond(to: prompt).content
      if Self.logsRawOutput {
        print("[ReplyEngine] raw facts: \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
      }
      // A small model sometimes makes a fact up, so only facts grounded in what was said are
      // kept; of those resting on a yes alone, only the kinds that last.
      return FactParser.kept(FactParser.parse(text), partner: partner, spoken: spoken)
    }
  }

  // MARK: - Question back

  /// Writes a question to offer after a yes-or-no answer, or nil. On the device only, since
  /// the answer can name a fact that stays on the device.
  func questionBack(remark: String, answer: String) async throws -> String? {
    guard onDeviceAvailable else { return nil }
    return try await gate.enqueue { [self] in
      let session = ai.generativeModelSession(model: onDeviceModel(),
                                              instructions: QuestionBack.instructions)
      let text = try await session.respond(
        to: QuestionBack.prompt(remark: remark, answer: answer)).content
      try Task.checkCancellation()
      if Self.logsRawOutput {
        print("[ReplyEngine] raw question back: \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
      }
      return QuestionBack.parse(text, remark: remark, answer: answer).map(ReplyParser.calm)
    }
  }

  // MARK: - Firebase AI Logic plumbing

  private func onDeviceModel() -> FirebaseAI.SystemLanguageModel {
    // Permissive guardrails: an AAC user has to be able to talk about pain, medication and
    // strong feelings without the model refusing.
    FirebaseAI.SystemLanguageModel(useCase: .general,
                                   guardrails: .permissiveContentTransformations)
  }

  /// Gemini, named by Remote Config; the timeout lets `HybridModel` fall back to the device.
  private func cloudModel(timeout: TimeInterval = ReplyEngine.cloudReplyTimeout) -> GeminiModel {
    ai.geminiModel(name: AppConfig.shared.cloudModelName,
                   requestOptions: RequestOptions(timeout: timeout))
  }

  private static func source(of modelVersion: String) -> ReplySource {
    modelVersion.lowercased().contains("apple") ? .onDevice : .cloud
  }

  static func name(_ source: ReplySource) -> String {
    source == .onDevice ? "on-device" : "cloud"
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
