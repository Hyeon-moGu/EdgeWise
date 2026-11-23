import Foundation

/// Turns the text a model wrote into reply tiles.
public enum ReplyParser {
  /// Lines look like "2. Not today, thanks." and the number says which slot the reply belongs
  /// to. While the answer is still streaming the last line may be half written, so it is
  /// left out unless `complete` is true.
  ///
  /// - Parameters:
  ///   - roles: the role of each slot, in order.
  ///   - remark: what the other person said; a reply that just repeats it is dropped.
  ///   - shown: replies already offered for this remark; when the user asks for more, the
  ///     same wording must not come back.
  public static func parse(_ text: String, roles: [SlotRole], echoOf remark: String? = nil,
                           excluding shown: [String] = [], complete: Bool) -> [Reply] {
    var lines = text.components(separatedBy: .newlines)
    if !complete, !text.hasSuffix("\n"), !lines.isEmpty { lines.removeLast() }
    let remarkSentences = remark.map(sentences) ?? []
    let shownKeys = Set(shown.map(normalized))

    var seenSlots = Set<Int>()
    var seenTexts = Set<String>()
    var replies: [Reply] = []
    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard let digit = trimmed.first?.wholeNumberValue, (1 ... 4).contains(digit) else {
        continue
      }
      let slot = digit - 1
      let body = String(trimmed.dropFirst().drop { ".):- ".contains($0) })
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
      // The small model sometimes hands the other person's own question back as a reply.
      let key = normalized(body)
      let echoes = isEcho(key, of: remarkSentences)
      guard !body.isEmpty, !echoes, !shownKeys.contains(key), !looksLikeRefusal(body),
            seenSlots.insert(slot).inserted,
            seenTexts.insert(body.lowercased()).inserted else { continue }
      replies.append(Reply(text: body, role: slot < roles.count ? roles[slot] : nil,
                           slot: slot))
    }
    return replies
  }

  /// True when the reply is one of the other person's sentences handed back, whole or nearly
  /// whole. A reply that only names part of what they said is not an echo: to "Do you want
  /// to watch the movie or go for a walk?" the answers "Go for a walk." and "Watch the
  /// movie." are exactly right, and both are made of the question's own words.
  private static func isEcho(_ key: String, of remarkSentences: [String]) -> Bool {
    guard key.count >= 8 else { return false }
    return remarkSentences.contains { sentence in
      sentence.contains(key) && Double(key.count) >= 0.6 * Double(sentence.count)
    }
  }

  /// The remark split into sentences, each normalized.
  private static func sentences(_ remark: String) -> [String] {
    remark.components(separatedBy: CharacterSet(charactersIn: ".?!\n"))
      .map(normalized)
      .filter { !$0.isEmpty }
  }

  /// A plain stand-in for a slot the model left unusable (an echo, a refusal, a repeat), so
  /// the user still has four things to say. Only roles with an obvious neutral wording have
  /// one; nothing is invented for the others.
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
    for (slot, role) in roles.enumerated() where !replies.contains(where: { $0.slot == slot }) {
      guard let text = standIn(for: role), texts.insert(normalized(text)).inserted else {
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

  /// Lowercased letters, digits and single spaces only, for comparing wording.
  public static func normalized(_ text: String) -> String {
    text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
      .split(separator: " ").joined(separator: " ")
  }
}
