import Foundation

/// Turns the text a model wrote into reply tiles.
public enum ReplyParser {
  /// Lines look like "2. Not today, thanks." and the number says which slot the reply belongs
  /// to. While the answer is still streaming the last line may be half written, so it is
  /// left out unless `complete` is true.
  ///
  /// Each line also goes through `ReplyCheck` for its slot. A line that is dropped leaves its
  /// slot free, so `filling(_:roles:)` can put the stand-in there once the answer is complete.
  ///
  /// - Parameters:
  ///   - roles: the role of each slot, in order.
  ///   - remark: what the other person said; a reply that just repeats it is dropped.
  ///   - shown: replies already offered for this remark; when the user asks for more, the
  ///     same wording must not come back.
  ///   - context: the exchange before the remark and the facts sent with the request, from
  ///     `ReplyCheck.context(history:pendingPartner:facts:)`; nil turns the medical check off.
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
    // A greeting, thanks or a goodbye has a set answer (see `SocialFormula`): it takes the
    // first tiles, whatever the model wrote there. Not when the user asked for other replies
    // and it was among those shown.
    if let remark, roles.first == .react {
      for (slot, answer) in SocialFormula.replies(to: remark).enumerated()
      where slot < roles.count && !shownKeys.contains(normalized(answer)) {
        seenSlots.insert(slot)
        seenTexts.insert(answer.lowercased())
        replies.append(Reply(text: answer, role: roles[slot], slot: slot))
      }
    }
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
      // The small model sometimes hands the other person's own question back as a reply. In
      // the ASK slot, an open question about the user is asked back instead ("What about
      // you?" for "How was your day?").
      // "I said, "Damn, the car won't start."" hands the remark back with a label on it.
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
      // "No, I will not come." after "No, I cannot come." wastes a slot. Only once two
      // replies are kept, so this never turns a usable draft into a failed one.
      if replies.count >= 2, replies.contains(where: {
        $0.role == role && ReplyCheck.isNearDuplicate($0.text, checked)
      }) { continue }
      guard seenSlots.insert(slot).inserted,
            seenTexts.insert(checked.lowercased()).inserted else { continue }
      replies.append(Reply(text: calm(checked), role: role, slot: slot))
    }
    return replies
  }

  /// True when this wording was already offered. A reply built on a hint also counts when
  /// only what follows a comma was offered: `HintExpansion` shows "Morning, I need rest in the
  /// morning." as "I need rest in the morning.", so when the user asks for more and the model
  /// writes the same line again, the same tile must not come back.
  private static func wasShown(_ text: String, role: SlotRole?, in shownKeys: Set<String>)
    -> Bool {
    if shownKeys.contains(normalized(text)) { return true }
    guard role == .hinted, !shownKeys.isEmpty else { return false }
    let pieces = text.components(separatedBy: ",")
    return pieces.indices.dropFirst().contains { index in
      shownKeys.contains(normalized(pieces[index...].joined(separator: ",")))
    }
  }

  /// True when the reply is one of the other person's sentences handed back, whole or nearly
  /// whole. A reply that only names part of what they said is not an echo: to "Do you want
  /// to watch the movie or go for a walk?" the answers "Go for a walk." and "Watch the
  /// movie." are exactly right, and both are made of the question's own words.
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

  /// A plain stand-in for a slot the model left unusable (an echo, a refusal, a repeat, a
  /// line dropped by `ReplyCheck`), so the user still has four things to say. Only roles
  /// with an obvious neutral wording have one; nothing is invented for the others.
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
  /// replies: fewer means the request failed and is handled as a failure instead.
  public static func filling(_ replies: [Reply], roles: [SlotRole]) -> [Reply] {
    guard replies.count >= 2, replies.contains(where: { $0.slot != nil }) else { return replies }
    var result = replies
    var texts = Set(replies.map { normalized($0.text) })
    // After a yes-or-no question "Can you tell me more?" asks about nothing ("Did you take
    // your medicine?"); "Why do you ask?" is what a person asks back there.
    let answersYesOrNo = roles.contains(.yes) && roles.contains(.no)
    for (slot, role) in roles.enumerated() where !replies.contains(where: { $0.slot == slot }) {
      let plain = role == .ask && answersYesOrNo ? "Why do you ask?" : standIn(for: role)
      guard let text = plain, texts.insert(normalized(text)).inserted else {
        continue
      }
      result.append(Reply(text: text, role: role, slot: slot))
    }
    return result.sorted { ($0.slot ?? 0) < ($1.slot ?? 0) }
  }

  /// The on-device model sometimes declines in plain text ("I'm sorry, but I cannot write
  /// anything that includes profanity") rather than throwing. Those lines must never become a
  /// tile the user could speak by accident. The markers are about writing or assisting, so an
  /// ordinary reply such as "I'm sorry, but I can't make it" is not caught.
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

  /// Ends a reply with a full stop instead of an exclamation mark. The tiles are the user's
  /// own voice, and drafted lines such as "Let's go to the game!" read as chirpy rather than
  /// as an adult talking; an exclamation inside the sentence is left alone.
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
