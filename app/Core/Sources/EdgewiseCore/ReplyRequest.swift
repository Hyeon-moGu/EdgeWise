import Foundation

/// One request for replies to the latest remark: what is sent, and how the answer is read.
///
/// Built the same way for every model and every caller, so the wording and the facts a
/// request carries are decided, and tested, here.
public struct ReplyRequest: Sendable {
  /// The request's contents; `DraftPrompt.text(_:for:in:)` writes it for each model.
  public let draft: DraftRequest
  /// The roles of the four slots, in order.
  public let roles: [SlotRole]
  /// What the replies answer: what the other person is still saying, or their last remark.
  public let remark: String?
  /// Words the user typed for what they mean; every reply is built on them.
  public let hint: String?

  /// - Parameters:
  ///   - pendingPartner: What the other person has said so far, if they are still talking.
  ///   - direction: The single kind of reply the user asked for, or nil for the usual slots.
  ///   - facts: The remembered facts relevant to the remark and the hint, of both tiers.
  ///   - hintNamesPrivateFact: The hint shares a word with a device-only fact, of all facts
  ///     (`FactRanker.namesDeviceOnlyFact`).
  ///   - hintAnswers: The remark a hint answers (`HintExpansion.remark(answeredIn:)`); nil
  ///     takes the last thing the other person said.
  ///   - avoid: Replies already shown for this remark.
  ///   - avoidDrawsOnPrivateFacts: A reply in `avoid` was drafted with a device-only fact in
  ///     view, so a request that may reach the cloud does not name them.
  public init(history: [Turn], pendingPartner: String?, kind: RemarkKind,
              direction: Direction?, hint: String?, facts: [MemoryFact],
              hintNamesPrivateFact: Bool = false, hintAnswers: String? = nil,
              avoid: [String], avoidDrawsOnPrivateFacts: Bool = false) {
    let last = pendingPartner ?? history.last { $0.speaker == .partner }?.text
    let remark = hint == nil ? last : hintAnswers ?? last
    let reminder: String
    let requestFacts: [MemoryFact]
    if let hint {
      reminder = HintExpansion.request(for: hint, answering: remark)
      // Only facts about what the hint names: facts placed just before the request pull
      // every sentence towards them and away from the question.
      requestFacts = FactRanker.relevant(to: hint, in: facts, limit: 2)
    } else {
      // A photo is talked about, not answered; anything else quotes what is answered.
      let answering = kind == .scene ? nil : remark
      reminder = direction.map { DraftPrompt.reminder(for: $0, answering: answering) }
        ?? DraftPrompt.reminder(for: kind, answering: answering)
      requestFacts = facts
    }
    draft = DraftRequest(history: history, pendingPartner: pendingPartner,
                         facts: requestFacts, avoid: avoid,
                         avoidDrawsOnPrivateFacts: avoidDrawsOnPrivateFacts, reminder: reminder,
                         isHint: hint != nil,
                         hintNamesPrivateFact: hint != nil && hintNamesPrivateFact)
    roles = Self.roles(for: kind, direction: direction, isHint: hint != nil)
    self.remark = remark
    self.hint = hint
  }

  /// The roles of the four slots: all `hinted` for a hint, all one kind for a direction,
  /// otherwise the remark's own.
  public static func roles(for kind: RemarkKind, direction: Direction?, isHint: Bool)
    -> [SlotRole] {
    if isHint { return Array(repeating: .hinted, count: 4) }
    return direction.map { Array(repeating: $0.role, count: 4) } ?? kind.roles
  }

  /// Whether a finished draft has enough to show: two replies, or for a hint one sentence
  /// built on it. Fewer, and the next model is asked.
  public func isUsable(_ replies: [Reply]) -> Bool {
    hint == nil ? replies.count >= Self.minimumUsableReplies : !replies.isEmpty
  }

  /// The fewest replies a draft without a hint needs, as `ReplyParser.filling` does.
  public static let minimumUsableReplies = 2
}

extension DraftPrompt {
  /// The format line closing every request, quoting the remark: without it the on-device
  /// model echoes the other person, answers in one word or answers an earlier question.
  public static func reminder(for kind: RemarkKind, answering remark: String?) -> String {
    "Give four replies the user could say\(target(remark)), numbered 1 to 4, one per line: "
      + "\(kind.slotMeanings) \(sentenceRule)"
  }

  /// The format line for four replies of one kind.
  public static func reminder(for direction: Direction, answering remark: String?) -> String {
    "Give four different replies the user could say\(target(remark)), numbered 1 to 4, "
      + "one per line, all of this kind: \(direction.kind). \(sentenceRule)"
  }

  private static func target(_ remark: String?) -> String {
    remark.map { " to \"\(RemarkKind.focus(of: $0))\"" } ?? ""
  }

  private static let sentenceRule = "Each is a full sentence of 3 to 10 words."

  /// The drafting instructions followed, when known, by how the user talks.
  public static func instructions(_ base: String, style: String?) -> String {
    [base, style].compactMap { $0 }.joined(separator: "\n")
  }

  // MARK: - Photo

  /// The instructions for describing a photo and drafting things to say about it.
  public static let photoInstructions =
    "You help a person who cannot speak talk about what they are looking at."

  /// The text sent with a photo. Like every request to the cloud it leaves out the lines
  /// that stay on the device, and no remembered facts go with it.
  public static func photo(history: [Turn]) -> String {
    var lines: [String] = []
    let shared = history.filter { !$0.staysOnDevice }
    if !shared.isEmpty {
      lines.append("Conversation so far:")
      lines.append(contentsOf: shared.suffix(cloudHistoryLines).map(promptLine))
      lines.append("")
    }
    lines.append("""
    The user took this photo to talk about what is in it with the person they are with. \
    Describe the photo in one sentence, then write four different things the user could say \
    about it: for example asking for something in it, commenting on it, or asking a question. \
    First person, at most 9 words each.
    """)
    return lines.joined(separator: "\n")
  }
}

extension ReplySource {
  /// Where a step's answer came from: the device for a device-only step, otherwise as the
  /// model version says ("apple" for the on-device model).
  public init(after step: RoutePlan.Step, modelVersion: String) {
    self = step == .device || modelVersion.lowercased().contains("apple") ? .onDevice : .cloud
  }
}
