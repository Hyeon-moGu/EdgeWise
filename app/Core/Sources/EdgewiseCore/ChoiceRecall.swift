import Foundation

/// What the user said in reply to a remark, kept so the same answer can be offered again.
public struct PastChoice: Codable, Equatable, Identifiable, Sendable {
  public var id = UUID()
  /// What the other person said.
  public var remark: String
  /// What the user chose to say back.
  public var reply: String
  /// The tile slot it was picked from, if it came from a tile.
  public var slot: Int?
  /// How many times this reply was given to remarks like this one.
  public var count: Int
  public var lastUsed: Date

  public init(remark: String, reply: String, slot: Int?, count: Int = 1, lastUsed: Date) {
    self.remark = remark
    self.reply = reply
    self.slot = slot
    self.count = count
    self.lastUsed = lastUsed
  }
}

/// Learning from what the user picks. When someone says something close to a remark the user
/// has answered before, that answer comes back at once as a tile: no model is involved, so it
/// is instant, works offline, and is in the user's own proven words. The more the app is
/// used, the more of everyday conversation it covers this way.
public enum ChoiceRecall {
  /// Two remarks this alike (0 to 1) count as the same kind of moment.
  public static let threshold = 0.5

  /// How alike two remarks are, by the words that carry their meaning. Everyday verbs and
  /// question words count for half, so "go to the game" and "go to the store" stay apart
  /// while "want for dinner" and "like for dinner" come together.
  public static func similarity(_ first: String, _ second: String) -> Double {
    let a = weights(first)
    let b = weights(second)
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    var shared = 0.0
    var total = 0.0
    for key in Set(a.keys).union(b.keys) {
      let weight = max(a[key] ?? 0, b[key] ?? 0)
      total += weight
      if a[key] != nil, b[key] != nil { shared += weight }
    }
    return total > 0 ? shared / total : 0
  }

  /// The earlier reply that best fits this remark, or nil. The remark must be of the same
  /// kind (a yes/no answer is never offered for an open question).
  public static func recall(for remark: String, in choices: [PastChoice]) -> PastChoice? {
    let kind = RemarkKind.classify(remark)
    return choices
      .filter { RemarkKind.classify($0.remark) == kind }
      .map { (choice: $0, similarity: similarity(remark, $0.remark)) }
      .filter { $0.similarity >= threshold }
      .max { left, right in
        // Closest first, then most used, then most recent.
        (left.similarity, Double(left.choice.count), left.choice.lastUsed.timeIntervalSince1970)
          < (right.similarity, Double(right.choice.count), right.choice.lastUsed.timeIntervalSince1970)
      }?
      .choice
  }

  /// The list after noting that `reply` was given to `remark`. The same reply to a similar
  /// remark is counted again rather than stored twice; the oldest entries go past `limit`.
  public static func recording(_ choices: [PastChoice], remark: String, reply: String,
                               slot: Int?, now: Date = Date(), limit: Int = 300)
    -> [PastChoice] {
    let trimmedRemark = remark.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedReply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedRemark.isEmpty, !trimmedReply.isEmpty else { return choices }

    var result = choices
    let replyKey = ReplyParser.normalized(trimmedReply)
    if let index = result.firstIndex(where: {
      ReplyParser.normalized($0.reply) == replyKey
        && similarity($0.remark, trimmedRemark) >= threshold
    }) {
      result[index].count += 1
      result[index].lastUsed = now
      if result[index].slot == nil { result[index].slot = slot }
    } else {
      result.append(PastChoice(remark: trimmedRemark, reply: trimmedReply, slot: slot,
                               lastUsed: now))
    }
    if result.count > limit {
      result.sort { $0.lastUsed < $1.lastUsed }
      result.removeFirst(result.count - limit)
    }
    return result
  }

  /// Puts the recalled reply in its slot among the model's replies (see `tile(for:)` for
  /// which slot that is). A model reply with the same wording or in the same slot gives way
  /// to it.
  public static func merge(recalled: Reply?, with model: [Reply]) -> [Reply] {
    guard let recalled else { return model }
    let key = ReplyParser.normalized(recalled.text)
    var result = model.filter {
      $0.slot != recalled.slot && ReplyParser.normalized($0.text) != key
    }
    result.append(recalled)
    return result.sorted { ($0.slot ?? 0) < ($1.slot ?? 0) }
  }

  /// The tile for a recalled choice. A reply picked from a tile goes back where it was picked
  /// from. A typed reply has no slot of its own: for a yes/no question or a choice the first
  /// two slots mean one side or the other, so it goes in the last slot ("something else");
  /// otherwise it goes first.
  public static func tile(for choice: PastChoice) -> Reply {
    Reply(text: choice.reply, role: .usual, slot: choice.slot ?? typedSlot(for: choice.remark))
  }

  private static func typedSlot(for remark: String) -> Int {
    switch RemarkKind.classify(remark) {
    case .yesNo, .choice: return 3
    case .open, .statement, .scene: return 0
    }
  }

  // MARK: - Words

  private static func weights(_ text: String) -> [String: Double] {
    var result: [String: Double] = [:]
    let words = text.lowercased()
      .replacingOccurrences(of: "’", with: "'")
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { !$0.isEmpty }
    for word in words where !ignored.contains(word) {
      let stem = word.count > 4 ? String(word.prefix(4)) : word
      let weight = light.contains(word) || light.contains(stem) ? 0.5 : 1.0
      result[stem] = max(result[stem] ?? 0, weight)
    }
    return result
  }

  /// Words that say nothing about what the remark is about.
  private static let ignored: Set<String> = [
    "the", "a", "an", "you", "your", "yours", "do", "did", "does", "is", "are", "am", "to",
    "of", "for", "and", "or", "it", "this", "that", "have", "has", "had", "i", "me", "my",
    "we", "us", "our", "on", "in", "at", "with", "be", "been", "was", "were", "will",
    "would", "can", "could", "should", "today", "now", "again", "please", "some", "any",
    "s", "t", "m", "re", "ll", "d", "ve", "so", "just", "then", "there", "here", "up",
  ]

  /// Words that carry a little meaning but turn up in many unrelated remarks.
  private static let light: Set<String> = [
    "what", "how", "why", "where", "when", "who", "which", "want", "like", "go", "going",
    "get", "got", "need", "think", "know", "feel", "feeling", "well", "okay", "ok", "good",
    "fine", "alright", "new", "take", "taken", "took", "come", "make", "say", "said",
  ]
}
