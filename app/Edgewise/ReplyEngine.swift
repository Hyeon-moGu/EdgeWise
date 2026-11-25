import FirebaseAILogic
import Foundation
import FoundationModels
import UIKit

struct Suggestion {
  let replies: [Reply]
  let source: ReplySource
  let seconds: Double
  /// Device-only facts that were relevant but left out because the request could reach the
  /// cloud.
  let withheldFacts: Int
  /// Remembered facts that were in the request.
  let factsUsed: Int
  /// Why the replies came from `source`.
  let reason: RouteReason
  /// True when a device-only fact was in the request these replies were drafted from, so
  /// whichever of them is said stays out of later requests to the cloud.
  var drawsOnPrivateFacts = false
  /// What the model wrote, before any check; for the debug evaluation.
  var rawText = ""
  /// The facts that were in the request; for the debug evaluation.
  var sentFacts: [String] = []
}

/// Drafts replies through Firebase AI Logic, on-device first.
///
/// Every remark gets a request of its own, carrying the last few lines of the conversation.
/// An earlier design kept one model session for the whole conversation; measured on iPadOS
/// 27, a long session drifted into earlier topics ("Should I open the window a little?" got
/// "Yes, I need more tea." after a question about tea), while a fresh request took about as
/// long (about 1.5 s for four lines).
///
/// Where each request runs is decided by `RoutePlan`, and what it carries by `DraftPrompt`
/// (both in EdgewiseCore, with tests):
/// - An ordinary draft: Firebase's `HybridModel`, the on-device Apple model first and Gemini
///   if the device cannot answer. With a device-only fact relevant, the on-device model alone.
/// - "Different replies" or a hint: the user has said the on-device draft is not what they
///   mean, so Gemini is asked first, through `HybridModel` with the device behind it.
/// - A request that may reach Gemini never carries a device-only fact; those left out are
///   counted, so the screen can say so.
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

  /// - Parameter summary: habits only, no quoted words; goes into the instructions of every
  ///   request, whichever model runs it. The typed sentences themselves are not sent to any
  ///   model (see `DraftPrompt`).
  func setStyle(summary: String?) {
    styleLock.withLock { styleSummary = summary }
  }

  private static let minimumUsableReplies = 2

  // Switches for the debug runs. In a release build they are constants, so nothing can
  // turn on printing of what the models wrote.
  #if DEBUG
    /// Set by the debug self-test, which only uses fictional lines.
    static var logsRawOutput = false
    /// Debug self-test with `-hintdevice`: draft hints on the device first, to compare.
    static var hintsStayOnDevice = false
    /// Debug evaluation with `-trialwording`: ask with `RemarkKind.trialSlotMeanings`, to
    /// compare the two wordings.
    static var usesTrialWording = false
  #else
    static let logsRawOutput = false
    static let hintsStayOnDevice = false
    static let usesTrialWording = false
  #endif

  /// How long a reply request may wait for Gemini to send anything before the on-device model
  /// takes over. Measured cloud drafts took 1.6 to 5.0 s, and 12.5 s once at the start of a
  /// run (see `prepare()`). The SDK applies it to the connection, so it limits silence, not
  /// the whole answer; `cloudStepLimit` limits the whole answer.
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

  /// False when the user has turned the cloud model off. Then nothing is sent to Gemini:
  /// no fallback draft, no photo, no fact extraction.
  var cloudAllowed: Bool {
    UserDefaults.standard.object(forKey: Self.cloudKey) as? Bool ?? true
  }

  /// Learning facts from what the user says needs the on-device model. Without it the user's
  /// own sentences would have to go to the cloud to be read, and what is learned from them
  /// is exactly what the app promises to keep on the device.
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
  /// A short code for the wording of every request, so two evaluation runs can be told apart
  /// when the wording changed (FNV-1a, stable across launches unlike `hashValue`).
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

  /// Loads the on-device model ahead of the first request with a tiny one, so the first
  /// real reply does not wait for it. When the cloud is allowed, Gemini is woken the same way
  /// with a request that carries nothing from the conversation: the first cloud call of a run
  /// was measured at 5.0 and 12.5 s, against about 2 s after that.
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
          // Said as it is: "ready" after a 20 s time-out hid a cloud that was not answering.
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
  ///   - askedForDifferent: the user chose "Different replies" after seeing a draft.
  ///   - facts: remembered facts relevant to this turn.
  ///   - avoid: replies already shown for this turn.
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
        // Only notes about what the hint names: measured, notes placed just before the
        // request pulled every sentence towards them and away from the question.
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
        // A request that was cancelled (the other person kept talking, so a newer draft has
        // replaced this one) must not go on to another model.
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

  /// Runs `operation`, giving up with `EngineError.timedOut` after `limit`. A slow trickle
  /// from the cloud resets the SDK's own time limit with every piece, so this one counts from
  /// the start.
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

  /// One self-contained request, streamed as four numbered lines. Its text comes from
  /// `DraftPrompt`, which leaves out what must not reach the cloud.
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
    // When the request is cancelled the stream simply ends instead of throwing. Without this
    // check the half-written answer would be read as "the model declined", and another model
    // asked for a draft nobody was waiting for any more.
    try Task.checkCancellation()
    let source: ReplySource = step == .device ? .onDevice : Self.source(of: version)
    if Self.logsRawOutput {
      // Which remembered facts went with the request: an odd reply is often one of these
      // pushed into an answer it has nothing to do with.
      let sent = DraftPrompt.facts(request, for: step).map(\.text)
      if !sent.isEmpty { print("[ReplyEngine] facts sent: \(sent.joined(separator: " | "))") }
      print("[ReplyEngine] raw\(hint == nil ? "" : " hint"): \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
      print("[ReplyEngine] route: \(step), answered \(Self.name(source))")
    }
    let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: request.avoid,
                                   context: context, complete: true)
    return (Self.finished(parsed, roles: roles, hint: hint), source, text)
  }

  /// The replies to show once the model has finished. For a hint: the ones built on it, and
  /// no stand-ins, since "Yes." is not what the user typed towards. Otherwise a slot the
  /// model left unusable gets a plain stand-in, so four tiles can still be shown.
  private static func finished(_ parsed: [Reply], roles: [SlotRole], hint: String?) -> [Reply] {
    if let hint { return HintExpansion.built(on: hint, from: parsed, complete: true) }
    return ReplyParser.filling(parsed, roles: roles)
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

  /// Pulls durable facts out of one exchange, on the device only. A device without the
  /// on-device model learns nothing (see `canExtractFacts`).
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
      // A small model sometimes makes a fact up. Keep only facts whose words appear in what
      // the user said, or in what the other person said when the user agreed with it; and
      // of those that rest on a yes alone, only the kinds that last.
      return FactParser.kept(FactParser.parse(text), partner: partner, spoken: spoken)
    }
  }

  // MARK: - Question back

  /// One question to offer after a yes-or-no answer, written now that the answer is known
  /// (see `QuestionBack`). On the device only: the answer can name a fact that stays on the
  /// iPad, and without the model the question drafted with the replies is used instead. Nil
  /// when nothing usable came back.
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

  /// Gemini, named by Remote Config. The time limit makes a stalled cloud request fail, so
  /// `HybridModel` can move to the device instead of leaving the user waiting.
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
