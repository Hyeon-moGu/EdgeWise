import Foundation

/// What people say back to a greeting, thanks, a goodbye, an apology, sympathy, "I love you"
/// or a birthday or holiday wish.
///
/// These have a set answer, and a model asked to "react" and "say how the user feels" writes
/// around it ("I like this greeting."). The set answer goes in the first one or two tiles;
/// the model still writes the question and the next step.
///
/// Only a remark that is nothing but the formula counts: "Good morning, Sam!" does, "Good
/// morning! The nurse is running late." does not.
public enum SocialFormula {
  /// The replies for the first tile and, when there is a second set answer, the second.
  public static func replies(to remark: String) -> [String] {
    let sentences = remark
      .components(separatedBy: CharacterSet(charactersIn: ".!?;\n"))
      .map(tokens)
      .filter { !$0.isEmpty }
    guard sentences.count == 1 else { return [] }
    var original = sentences[0]
    // "Oh, good morning": what a speaker puts in front changes nothing.
    while let first = original.first, leading.contains(first.lowercased()) {
      original.removeFirst()
    }
    let all = original.map { $0.lowercased() }

    func tail(after count: Int, atMost limit: Int) -> [String]? {
      let rest = Array(all.dropFirst(count))
      // "Thanks, but I already ate." and "I love you too." are not the plain formula.
      guard rest.count <= limit, !rest.contains(where: turns.contains) else { return nil }
      return rest
    }
    func opens(_ pattern: [String]) -> Bool { Array(all.prefix(pattern.count)) == pattern }

    for (pattern, answers) in greetings where opens(pattern) {
      if tail(after: pattern.count, atMost: 2) != nil { return answers }
    }
    if all == ["morning"] { return ["Good morning.", "It's good to see you."] }
    if all == ["night"] || all == ["goodnight"] { return ["Good night.", "Sleep well."] }

    if opens(["thank", "you"]) || opens(["thanks"]) {
      let count = all.first == "thanks" ? 1 : 2
      if tail(after: count, atMost: 8) != nil { return ["You're welcome.", "Anytime."] }
    }

    if opens(["see", "you"]), let rest = tail(after: 2, atMost: 3) {
      // "See you on Sunday, Dad." -> "See you on Sunday."
      var kept: [String] = []
      if let first = rest.first, laterWords.contains(first) {
        kept = Array(original.dropFirst(2).prefix(["on", "next", "in", "this"].contains(first) ? 2 : 1))
      }
      return [(["See", "you"] + kept).joined(separator: " ") + ".", "Take care."]
    }
    for pattern in [["goodbye"], ["bye", "bye"], ["bye"]] where opens(pattern) {
      if tail(after: pattern.count, atMost: 2) != nil { return ["Goodbye.", "Take care."] }
    }
    if opens(["take", "care"]), tail(after: 2, atMost: 2) != nil {
      return ["You too.", "Thank you."]
    }
    if opens(["have", "a"]), all.count >= 4, ["good", "nice", "great", "lovely"].contains(all[2]),
       tail(after: 4, atMost: 2) != nil {
      return ["You too.", "Thank you."]
    }

    for (pattern, answer) in affection where opens(pattern) {
      if tail(after: pattern.count, atMost: 3) != nil { return [answer] }
    }
    for (pattern, answer) in occasions where opens(pattern) {
      if tail(after: pattern.count, atMost: 2) != nil { return [answer] }
    }

    // "Sorry, what did you say?" asks something; the model answers that.
    if !remark.contains("?"), let count = sorryLength(all),
       !all.dropFirst(count).contains(where: questionWords.contains) {
      if isSympathy(Array(all.dropFirst(count))) {
        if tail(after: count, atMost: 6) != nil { return ["Thank you."] }
      } else if tail(after: count, atMost: 5) != nil {
        return ["That's okay.", "No problem."]
      }
    }
    return []
  }

  /// How many words lead up to and include "sorry": "Sorry", "I'm so sorry", "I am sorry".
  private static func sorryLength(_ words: [String]) -> Int? {
    var index = words.starts(with: ["i", "am"]) ? 2 : ["i'm", "im"].contains(words.first) ? 1 : 0
    while index < words.count, ["so", "very", "really", "truly", "terribly"].contains(words[index]) {
      index += 1
    }
    return index < words.count && words[index] == "sorry" ? index + 1 : nil
  }

  /// Sorry for what happened to the user, not for what the speaker did: "to hear", or the
  /// user straight after ("for your loss", "you are in pain"). "Sorry I woke you" apologizes.
  private static func isSympathy(_ rest: [String]) -> Bool {
    if rest.starts(with: ["to", "hear"]) { return true }
    let next = ["for", "about", "that"].contains(rest.first) ? rest.dropFirst().first : rest.first
    return ["you", "your", "you're"].contains(next)
  }

  /// Whether `text` is one of the set answers to `remark`, so it is not counted as repeating
  /// the remark ("Good morning." to "Good morning!").
  public static func isSetAnswer(_ text: String, to remark: String?) -> Bool {
    guard let remark else { return false }
    let key = ReplyParser.normalized(text)
    return replies(to: remark).contains { ReplyParser.normalized($0) == key }
  }

  /// Words with their capitals, without punctuation; apostrophes made straight.
  private static func tokens(_ sentence: String) -> [String] {
    sentence.replacingOccurrences(of: "’", with: "'")
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
      .map(String.init)
  }

  private static let leading: Set<String> = ["oh", "well", "okay", "ok", "and", "so", "hey"]

  /// Words that turn a formula into something else.
  private static let turns: Set<String> = ["but", "not", "no", "too", "if", "because", "though"]

  private static let questionWords: Set<String> = [
    "what", "who", "where", "when", "why", "how", "which", "pardon",
  ]

  private static let laterWords: Set<String> = [
    "tomorrow", "later", "soon", "tonight", "then", "on", "next", "in", "this",
  ]

  private static let greetings: [([String], [String])] = [
    (["good", "morning"], ["Good morning.", "It's good to see you."]),
    (["good", "afternoon"], ["Good afternoon.", "It's good to see you."]),
    (["good", "evening"], ["Good evening.", "It's good to see you."]),
    (["good", "night"], ["Good night.", "Sleep well."]),
    (["sleep", "well"], ["Good night.", "You too."]),
    (["sleep", "tight"], ["Good night.", "You too."]),
    (["sweet", "dreams"], ["Good night.", "You too."]),
    (["hello"], ["Hello.", "It's good to see you."]),
    (["hi"], ["Hello.", "It's good to see you."]),
  ]

  private static let affection: [([String], String)] = [
    (["i", "love", "you"], "I love you too."),
    (["love", "you"], "I love you too."),
    (["i", "miss", "you"], "I miss you too."),
    (["i", "missed", "you"], "I missed you too."),
    (["miss", "you"], "I miss you too."),
    (["missed", "you"], "I missed you too."),
  ]

  private static let occasions: [([String], String)] = [
    (["happy", "birthday"], "Thank you."),
    (["merry", "christmas"], "Merry Christmas."),
    (["happy", "new", "year"], "Happy New Year."),
    (["happy", "thanksgiving"], "Happy Thanksgiving."),
  ]
}
