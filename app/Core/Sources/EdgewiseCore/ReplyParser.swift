import Foundation

/// Turns the text a model wrote into reply tiles.
public enum ReplyParser {
  /// The replies in a model's numbered lines ("2. Not today, thanks."), each checked by
  /// `ReplyCheck` for its slot. A half-written last line is left out unless `complete`.
  /// Set answers to a greeting or an offer show while the model writes; a finished draft
  /// with no line of the model's own kept is empty, so the next model is asked.
  ///
  /// - Parameters:
  ///   - shown: replies already offered for this remark, whose wording must not come back.
  ///   - context: from `ReplyCheck.context(history:pendingPartner:facts:)`; nil turns the
  ///     medical check off.
  public static func parse(_ text: String, roles: [SlotRole], echoOf remark: String? = nil,
                           excluding shown: [String] = [], context: [String]? = nil,
                           complete: Bool) -> [Reply] {
    var lines = text.components(separatedBy: .newlines)
    if !complete, !text.hasSuffix("\n"), !lines.isEmpty { lines.removeLast() }
    let remarkSentences = remark.map(sentences) ?? []
    let shownKeys = Set(shown.map(normalized))

    var seenSlots = Set<Int>()
    var seenTexts = Set<String>()
    var replies: [Reply] = []
    // A greeting, thanks or a goodbye has a set answer that takes the first tiles, unless it
    // was already shown.
    if let remark, roles.first == .react {
      for (slot, answer) in SocialFormula.replies(to: remark).enumerated()
      where slot < roles.count && !shownKeys.contains(normalized(answer)) {
        seenSlots.insert(slot)
        seenTexts.insert(answer.lowercased())
        replies.append(Reply(text: answer, role: roles[slot], slot: slot))
      }
    }
    // An offer such as "Do you want me to …?" is accepted or declined with thanks; the model
    // tends to have the user take the offer on. Once anything was shown, "Different replies"
    // brings the model's own lines.
    if roles == RemarkKind.yesNo.roles, shownKeys.isEmpty, ReplyCheck.invitesThanks(remark) {
      for (slot, answer) in offerAnswers.enumerated() {
        seenSlots.insert(slot)
        seenTexts.insert(answer.lowercased())
        replies.append(Reply(text: answer, role: roles[slot], slot: slot))
      }
    }
    var keptLines = 0
    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard let digit = trimmed.first?.wholeNumberValue, (1 ... 4).contains(digit) else {
        continue
      }
      let slot = digit - 1
      let role = slot < roles.count ? roles[slot] : nil
      var body = String(trimmed.dropFirst().drop { ".):- ".contains($0) })
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
      // A line that hands the remark back is dropped; in the ASK slot an open question about
      // the user becomes "What about you?".
      let said = body.replacingOccurrences(of: #"^(?i)i said[,:]?\s*[\"“”']*"#, with: "",
                                           options: .regularExpression)
      if isEcho(normalized(body), of: remarkSentences)
        || (said != body && isEcho(normalized(said), of: remarkSentences)) {
        guard role == .ask, let remark, ReplyCheck.handsBack(remark) else { continue }
        body = ReplyCheck.sameQuestionBack
      }
      guard let checked = ReplyCheck.checked(body, role: role, answering: remark,
                                             context: context) else { continue }
      guard !checked.isEmpty, !wasShown(checked, role: role, in: shownKeys),
            !looksLikeRefusal(checked) else { continue }
      keptLines += 1
      // Only once two replies are kept, so this never turns a usable draft into a failed one.
      if replies.count >= 2, replies.contains(where: {
        $0.role == role && ReplyCheck.isNearDuplicate($0.text, checked)
      }) { continue }
      guard seenSlots.insert(slot).inserted,
            seenTexts.insert(checked.lowercased()).inserted else { continue }
      replies.append(Reply(text: calm(checked), role: role, slot: slot))
    }
    // A refusal or an empty answer under set answers is still a failed draft.
    return complete && keptLines == 0 ? [] : replies
  }

  /// The YES and NO answers to an offer.
  public static let offerAnswers = ["Yes, please.", "No, thank you."]

  /// Whether this wording was already offered, also as a hinted reply with the hint taken off
  /// by `HintExpansion`.
  private static func wasShown(_ text: String, role: SlotRole?, in shownKeys: Set<String>)
    -> Bool {
    if shownKeys.contains(normalized(text)) { return true }
    guard role == .hinted, !shownKeys.isEmpty else { return false }
    let pieces = text.components(separatedBy: ",")
    return pieces.indices.dropFirst().contains { index in
      shownKeys.contains(normalized(pieces[index...].joined(separator: ",")))
    }
  }

  /// Whether the reply is one of the other person's sentences handed back, whole or nearly
  /// whole. Naming one part of a choice is not an echo.
  static func isEcho(_ key: String, of remarkSentences: [String]) -> Bool {
    guard key.count >= 8 else { return false }
    return remarkSentences.contains { sentence in
      sentence.contains(key) && Double(key.count) >= 0.6 * Double(sentence.count)
    }
  }

  /// The remark split into sentences, each normalized.
  static func sentences(_ remark: String) -> [String] {
    remark.components(separatedBy: CharacterSet(charactersIn: ".?!\n"))
      .map(normalized)
      .filter { !$0.isEmpty }
  }

  /// A plain stand-in for a slot the model left unusable, or nil for a role with no obvious
  /// neutral wording.
  public static func standIn(for role: SlotRole) -> String? {
    switch role {
    case .yes: "Yes."
    case .no: "No."
    case .ask: "Can you tell me more?"
    case .unsure: "I'm not sure."
    case .neither: "Something else, please."
    case .react: "I see."
    case .first, .second, .answer, .feel, .next, .comment, .usual, .hinted: nil
    }
  }

  /// Fills empty slots with stand-ins once the model has finished. Needs at least two real
  /// replies: fewer means the request failed.
  ///
  /// - Parameter remark: what the replies answer; under an offer the question back moves on
  ///   instead of asking why it was made.
  public static func filling(_ replies: [Reply], roles: [SlotRole],
                             remark: String? = nil) -> [Reply] {
    guard replies.count >= 2, replies.contains(where: { $0.slot != nil }) else { return replies }
    var result = replies
    var texts = Set(replies.map { normalized($0.text) })
    // After a yes-or-no question "Can you tell me more?" asks about nothing.
    let answersYesOrNo = roles.contains(.yes) && roles.contains(.no)
    let askBack = ReplyCheck.invitesThanks(remark)
      ? "Could you also help me with something?" : "Why do you ask?"
    for (slot, role) in roles.enumerated() where !replies.contains(where: { $0.slot == slot }) {
      let plain = role == .ask && answersYesOrNo ? askBack : standIn(for: role)
      guard let text = plain, texts.insert(normalized(text)).inserted else {
        continue
      }
      result.append(Reply(text: text, role: role, slot: slot))
    }
    return result.sorted { ($0.slot ?? 0) < ($1.slot ?? 0) }
  }

  /// Whether the line is the model declining rather than a reply, which must never become a
  /// tile the user could speak by accident. An ordinary "I can't make it" is not caught.
  public static func looksLikeRefusal(_ text: String) -> Bool {
    let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
    return refusalMarkers.contains { lowered.contains($0) }
  }

  private static let refusalMarkers = [
    "cannot write", "can't write", "cannot provide", "can't provide", "cannot assist",
    "can't assist", "cannot fulfill", "can't fulfill", "cannot generate", "can't generate",
    "cannot help with that", "can't help with that", "anything else i can help",
    "as an ai", "offensive language", "includes profanity",
  ]

  /// Ends a reply with a full stop instead of an exclamation mark, which reads as chirpy
  /// rather than as an adult talking.
  public static func calm(_ text: String) -> String {
    var result = text
    while result.hasSuffix("!") { result.removeLast() }
    guard result.count < text.count else { return text }
    let trimmed = result.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return text }
    return trimmed.hasSuffix("?") || trimmed.hasSuffix(".") ? trimmed : trimmed + "."
  }

  /// Lowercased letters, digits and single spaces only, for comparing wording.
  public static func normalized(_ text: String) -> String {
    text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
      .split(separator: " ").joined(separator: " ")
  }
}
