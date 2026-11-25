import Foundation

/// The question offered after a yes-or-no question was answered with a nod or a shake ("Say
/// this too?").
///
/// It is written once the answer is known, so it fits the answer given. The request holds
/// only the question and the answer, and runs while the answer is being spoken.
public enum QuestionBack {
  public static let instructions = """
  You help a person who cannot speak keep a conversation going. They answer questions with \
  a nod or a shake of the head. You suggest one short question they could ask next.
  """

  /// The request for one question, with the format last, where the small model keeps it.
  public static func prompt(remark: String, answer: String) -> String {
    """
    The other person asked: "\(remark)"
    The user answered: "\(answer)"
    Write one question the user could ask the other person next. It follows on from the \
    answer, is about the other person or what happens next, and does not ask the same thing \
    again. Write only the question, 3 to 9 words.
    """
  }

  /// The question to offer from what the model wrote, or nil when none fits; the user has
  /// already answered, so no offer is better than a wrong one.
  public static func parse(_ raw: String, remark: String, answer: String) -> String? {
    guard let line = raw.components(separatedBy: .newlines)
      .map(cleaned)
      .first(where: { !$0.isEmpty }) else { return nil }
    guard line.hasSuffix("?"), !ReplyParser.looksLikeRefusal(line) else { return nil }
    let words = plainWords(line)
    guard (2 ... 14).contains(words.count) else { return nil }
    // Only the user knows whether they took it or are tired: "Did I take it after lunch?".
    if let first = words.first, ["i", "i'm"].contains(words.dropFirst().first ?? ""),
       ownOpeners.contains(first) {
      return nil
    }
    // The model can write the helper's question ("How can I help you now?"), so a question
    // in the first person is kept only when it asks for something.
    let firstPerson: Set<String> = ["i", "me", "my", "i'm", "i'll", "i've", "i'd", "mine"]
    if words.contains(where: firstPerson.contains), !asksForSomething(words) { return nil }
    // The other person's question again, as it was or turned round.
    let remarkSentences = ReplyParser.sentences(remark)
    let key = ReplyParser.normalized(line)
    if ReplyParser.isEcho(key, of: remarkSentences)
      || ReplyParser.isEcho(ReplyParser.normalized(turnedRound(line)), of: remarkSentences) {
      return nil
    }
    // The same checks as any question tile, with the answer as what came before it.
    return ReplyCheck.checked(line, role: .ask, answering: remark, context: [answer])
  }

  /// Without numbering, quotes or a label: "1. ", "\"…\"", "Question: …".
  private static func cleaned(_ line: String) -> String {
    var text = line.trimmingCharacters(in: .whitespaces)
    if let label = text.range(of: #"^(?i:question|q)\s*:\s*"#, options: .regularExpression) {
      text.removeSubrange(label)
    }
    if let number = text.range(of: #"^[0-9]+[.):]\s*"#, options: .regularExpression) {
      text.removeSubrange(number)
    }
    return text.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'* ").union(.whitespaces))
  }

  /// Whether the user asks for something ("Can I have …"), the one fitting first-person question.
  private static func asksForSomething(_ words: [String]) -> Bool {
    guard words.count >= 3, words[1] == "i" else { return false }
    switch words[0] {
    case "can", "could", "may": return ["have", "get", "go", "sit", "see", "talk"].contains(words[2])
    case "do", "should": return ["need", "have"].contains(words[2])
    default: return false
    }
  }

  /// Openers of a question about the user's own past or state: "Did I", "Am I".
  private static let ownOpeners: Set<String> = ["did", "am", "was", "have", "had"]

  private static func plainWords(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
      .components(separatedBy: CharacterSet.letters.union(.decimalDigits)
        .union(CharacterSet(charactersIn: "'")).inverted)
      .filter { !$0.isEmpty }
  }

  /// "Did you sleep well?" as the user would say it: "Did I sleep well?".
  private static func turnedRound(_ text: String) -> String {
    let swaps = ["i": "you", "me": "you", "my": "your", "mine": "yours", "i'm": "you're",
                 "you": "i", "your": "my", "yours": "mine", "you're": "i'm"]
    return plainWords(text).map { swaps[$0] ?? $0 }.joined(separator: " ")
  }
}
