import Foundation

/// Describes how the user talks, from sentences they typed themselves, so drafted replies
/// can sound like them. Only typed sentences count: replies picked from the model's own
/// suggestions would just teach the model its own habits back.
public enum StyleProfile {
  /// Fewer samples than this say too little to describe anyone.
  public static let minimumSamples = 5

  /// A short description for the model, or nil when there is not enough to go on. It holds
  /// habits only, never the user's words, so it is safe to send to either model.
  public static func describe(_ samples: [String]) -> String? {
    let sentences = samples
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard sentences.count >= minimumSamples else { return nil }

    let wordLists = sentences.map(words)
    let total = Double(sentences.count)
    let averageLength = Double(wordLists.map(\.count).reduce(0, +)) / total

    var traits: [String] = []
    switch averageLength {
    case ..<4.5: traits.append("very short, about \(Int(averageLength.rounded())) words")
    case ..<9.5: traits.append("short, about \(Int(averageLength.rounded())) words")
    default: traits.append("fuller sentences, about \(Int(averageLength.rounded())) words")
    }

    let contracted = wordLists.filter { $0.contains(where: isContraction) }.count
    if Double(contracted) / total >= 0.3 {
      traits.append("uses contractions")
    } else if contracted == 0, averageLength >= 4 {
      traits.append("rarely uses contractions")
    }

    let casual = wordLists.filter { !casualWords.isDisjoint(with: $0) }.count
    if Double(casual) / total >= 0.25 {
      traits.append("casual words such as yeah, nope or okay")
    }

    let polite = wordLists.filter { !politeWords.isDisjoint(with: $0) }.count
    if Double(polite) / total >= 0.3 {
      traits.append("often says please or thanks")
    }

    let excited = sentences.filter { $0.contains("!") }.count
    if Double(excited) / total >= 0.3 {
      traits.append("often ends with an exclamation mark")
    }

    return "How the user talks: " + traits.joined(separator: "; ") + ". Write replies the same way."
  }

  /// A few of the user's own recent sentences, newest first, for the on-device model only.
  public static func examples(from samples: [String], limit: Int = 3) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for sample in samples.reversed() {
      let text = sample.trimmingCharacters(in: .whitespacesAndNewlines)
      let count = words(text).count
      guard (2 ... 12).contains(count), seen.insert(text.lowercased()).inserted else { continue }
      result.append(text)
      if result.count == limit { break }
    }
    return result
  }

  private static func words(_ text: String) -> [String] {
    text.lowercased()
      .replacingOccurrences(of: "’", with: "'")
      .split(whereSeparator: { !$0.isLetter && $0 != "'" })
      .map(String.init)
  }

  private static func isContraction(_ word: String) -> Bool {
    guard let apostrophe = word.firstIndex(of: "'") else { return false }
    return apostrophe != word.startIndex && word.index(after: apostrophe) != word.endIndex
  }

  private static let casualWords: Set<String> = [
    "yeah", "yep", "yup", "nope", "nah", "okay", "ok", "gonna", "wanna", "hey", "kinda",
    "sure", "cool",
  ]

  private static let politeWords: Set<String> = ["please", "thanks", "thank", "sorry"]
}
