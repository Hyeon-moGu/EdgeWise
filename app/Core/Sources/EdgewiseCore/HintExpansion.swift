import Foundation

/// Building replies from a word or two the user typed.
///
/// When the suggestions are wrong, typing a whole sentence by eye gaze is slow; a single word
/// is fast. The user supplies the meaning and the model only the wording: "morning" becomes
/// "Can we go in the morning?".
public enum HintExpansion {
  /// The longest hint kept; longer text is cut at a word boundary.
  public static let maximumLength = 60

  /// The hint as it goes into a prompt, on one line without quotation marks, or nil.
  public static func clean(_ text: String) -> String? {
    let unquoted = text.components(separatedBy: CharacterSet(charactersIn: "\"“”")).joined()
    var words = unquoted.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
    guard !words.isEmpty else { return nil }
    while words.count > 1, words.joined(separator: " ").count > maximumLength {
      words.removeLast()
    }
    return String(words.joined(separator: " ").prefix(maximumLength))
  }

  /// The two lines that end the prompt. The last line keeps the format wording and quotes the
  /// remark; there is no worked example, since the small model copies one.
  public static func request(for hint: String, answering remark: String?) -> String {
    let target = remark.map { "to \"\(clean($0) ?? $0)\"" } ?? "to the other person"
    return """
    The user's answer must include this idea: "\(hint)"
    Give four different replies the user could say \(target), numbered 1 to 4, one per line, each a full sentence of 5 to 12 words that answers it and includes the idea.
    """
  }

  /// Whether the reply carries one of the hint's meaningful words; always true for a hint
  /// with none ("ok").
  public static func uses(_ reply: String, hint: String) -> Bool {
    let wanted = stems(hint)
    return wanted.isEmpty || !wanted.isDisjoint(with: stems(reply))
  }

  /// The replies to show for a hint.
  ///
  /// Replies that carry the hint's words are kept. If none does once the answer is complete,
  /// all are shown, since a paraphrase ("ate" for "eat") cannot be told from an ignored hint.
  public static func built(on hint: String, from replies: [Reply], complete: Bool) -> [Reply] {
    let hintKey = ReplyParser.normalized(hint)
    var seen = Set<String>()
    let sentences = replies.filter { ReplyParser.normalized($0.text) != hintKey }
      .map { reply in
        let text = unglued(reply.text, hint: hint)
        return text == reply.text ? reply : Reply(text: text, role: reply.role, slot: reply.slot)
      }
      .filter { seen.insert($0.text.lowercased()).inserted }
    let fitting = sentences.filter { uses($0.text, hint: hint) }
    if !fitting.isEmpty || !complete { return fitting }
    return sentences
  }

  /// The reply without the hint the model glued in front of it, or the reply unchanged.
  ///
  /// Only the hint followed by a comma is removed, and only when the rest is a sentence of at
  /// least three words that still has one of the hint's words, whole: "Rest, I need the
  /// restroom." keeps its first word.
  public static func unglued(_ reply: String, hint: String) -> String {
    let hintKey = ReplyParser.normalized(hint)
    guard !hintKey.isEmpty else { return reply }
    let pieces = reply.components(separatedBy: ",")
    for count in 1 ..< pieces.count {
      let front = pieces[..<count].joined(separator: " ")
      guard ReplyParser.normalized(front) == hintKey else { continue }
      let rest = pieces[count...].joined(separator: ",").trimmingCharacters(in: .whitespaces)
      guard rest.split(whereSeparator: \.isWhitespace).count >= 3, names(rest, wordOf: hint) else {
        return reply
      }
      return rest.prefix(1).uppercased() + rest.dropFirst()
    }
    return reply
  }

  /// Whether tiles built on a hint for `original` still fit after the other person says
  /// `remark`: a statement ("Take your time.") or the same question again keeps them, a new
  /// question does not.
  public static func outlasts(_ remark: String, builtFor original: String?) -> Bool {
    if RemarkKind.classify(remark) == .statement { return true }
    guard let original else { return false }
    let asked = ReplyParser.normalized(RemarkKind.focus(of: original))
    // "Okay?" after the question presses for its answer; "Sorry, what …?" asks it again.
    return ReplyParser.normalized(RemarkKind.focus(of: remark)).hasSuffix(asked)
      || ReplyParser.normalized(RemarkKind.focus(of: original + " " + remark)) == asked
  }

  /// The remark a hint answers: the other person's latest question since the user last
  /// spoke, or else their latest remark. "Take your time." after the question does not take
  /// its place, so the question asked again keeps the hinted tiles.
  public static func remark(answeredIn turns: [Turn]) -> String? {
    var latest: String?
    for turn in turns.reversed() {
      guard turn.speaker == .partner else { break }
      if RemarkKind.classify(turn.text) != .statement { return turn.text }
      if latest == nil { latest = turn.text }
    }
    return latest
  }

  // MARK: - Words

  private static func stems(_ text: String) -> Set<String> {
    Set(words(text).map { $0.count > 4 ? String($0.prefix(4)) : $0 })
  }

  /// Whether the text has one of the hint's meaningful words, whole, give or take a final "s".
  private static func names(_ text: String, wordOf hint: String) -> Bool {
    let present = Set(words(text))
    return words(hint).contains { word in
      present.contains(word) || present.contains(word + "s")
        || (word.hasSuffix("s") && present.contains(String(word.dropLast())))
    }
  }

  /// Lowercased words of three letters or more that are not fillers.
  private static func words(_ text: String) -> [String] {
    text.lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { $0.count >= 3 && !fillers.contains($0) }
  }

  /// Words that turn up in any sentence and so say nothing about whether the hint was used.
  private static let fillers: Set<String> = [
    "the", "and", "for", "with", "you", "your", "about", "some", "that", "this", "can",
    "are", "was", "have", "has", "but", "please", "want", "like", "from", "what",
  ]
}
