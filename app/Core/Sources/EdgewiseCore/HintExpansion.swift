import Foundation

/// Building replies from a word or two the user typed.
///
/// Suggested replies are a guess at what the user wants to say. When the guess is wrong, the
/// only way out used to be typing the whole sentence, which by eye gaze takes about a minute
/// while the conversation moves on. A single word takes a few seconds. With a hint the user
/// supplies the meaning and the model only supplies the wording: "morning" becomes "Can we
/// go in the morning?".
public enum HintExpansion {
  /// Longer text is cut at a word boundary; a hint is a few words, not a paragraph.
  public static let maximumLength = 60

  /// The hint as it goes into a prompt: one line, no quotation marks, single spaces, not too
  /// long. Nil when nothing usable was typed.
  public static func clean(_ text: String) -> String? {
    let unquoted = text.components(separatedBy: CharacterSet(charactersIn: "\"“”")).joined()
    var words = unquoted.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
    guard !words.isEmpty else { return nil }
    while words.count > 1, words.joined(separator: " ").count > maximumLength {
      words.removeLast()
    }
    return String(words.joined(separator: " ").prefix(maximumLength))
  }

  /// The two lines that end the prompt. The last line keeps the wording the on-device model
  /// was measured to follow ("... the user could say, numbered 1 to 4, one per line"): it held
  /// the format only when that line closed every turn.
  ///
  /// Measured on iPadOS 27, each wording in turn:
  /// - "The user typed these words for what they want to say": the on-device model handed
  ///   the words back four times ("Morning." x4) and Gemini read "morning" as a greeting.
  /// - "The user's idea for a reply": full sentences, but each started with the word
  ///   ("Morning, I'll check first.").
  /// - The same with a worked example: the example was copied, in shape ("I want morning
  ///   now, can we wait?") or word for word ("I'm too tired now, can we go later.").
  /// - No example, "use the idea inside the answer": the model drifted to the notes about
  ///   the user and stopped answering the question ("Morning, I watch Mariners games").
  /// - The remark quoted in the last line (kept): the sentences answered the question, but
  ///   most put the idea in front ("Morning, I can come tomorrow.").
  /// - Listing the words and saying "never at the start": no better, and the answers
  ///   wandered off the question again ("Morning, I want tea in the morning.").
  /// The small model's phrasing is the limit here, not the wording of the request.
  public static func request(for hint: String, answering remark: String?) -> String {
    let target = remark.map { "to \"\(clean($0) ?? $0)\"" } ?? "to the other person"
    return """
    The user's answer must include this idea: "\(hint)"
    Give four different replies the user could say \(target), numbered 1 to 4, one per line, each a full sentence of 5 to 12 words that answers it and includes the idea.
    """
  }

  /// True when the reply carries at least one of the hint's meaningful words ("morning" in
  /// "Can we go in the morning?"). A hint with no such word ("ok") cannot be checked, so
  /// every reply counts.
  public static func uses(_ reply: String, hint: String) -> Bool {
    let wanted = stems(hint)
    return wanted.isEmpty || !wanted.isDisjoint(with: stems(reply))
  }

  /// The replies to show for a hint.
  ///
  /// A small model sometimes ignores the hint for some of its lines, or hands the hint back
  /// unchanged. Replies that carry the hint's words are kept and the others dropped. If none
  /// carries them once the answer is complete, the model either paraphrased ("ate" for "eat")
  /// or ignored the hint; that cannot be told apart here, so all are shown rather than none.
  /// While the answer is still streaming only the ones known to fit are shown, so a tile
  /// never appears and then disappears.
  ///
  /// The hint glued in front of a reply is removed first. Measured on iPadOS 27: most hint
  /// replies put the hint first, as a label rather than as part of the sentence ("Soup Emily,
  /// I like chicken soup.", "Morning, I need rest in the morning."); they are shown as "I
  /// like chicken soup." and "I need rest in the morning." "Morning, I can come tomorrow." is
  /// left alone: without its first word it no longer carries the hint. The repair depends on
  /// the reply alone, so a tile reads the same while streaming and once complete. A reply
  /// that reads like an earlier one after the repair is left out, so no two tiles are the same.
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
  /// Only the hint itself, followed by a comma, is removed ("Morning, no, I stay home this
  /// morning." -> "No, I stay home this morning."), and only when the rest is a sentence of
  /// at least three words that still carries the hint. Nothing else in the reply changes.
  ///
  /// "Carries the hint" is stricter here than in `uses`: the rest must have one of the
  /// hint's own words, whole. A hint with no word that can be checked ("no", "ok") stays
  /// where it is: "No, thank you very much." for the hint "no" must not become "Thank you
  /// very much." And "Rest, I need the restroom now." keeps its first word, the only place
  /// where it says "rest".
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

  // MARK: - Words

  private static func stems(_ text: String) -> Set<String> {
    Set(words(text).map { $0.count > 4 ? String($0.prefix(4)) : $0 })
  }

  /// True when the text has one of the hint's meaningful words as a whole word, give or take
  /// a final "s" ("mornings" for "morning"). False for a hint with no such word.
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
