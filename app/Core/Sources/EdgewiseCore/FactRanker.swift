import Foundation
import NaturalLanguage

/// Picks the few remembered facts that relate to what was just said, so prompts stay short
/// and unrelated facts are not dragged into replies. Runs entirely on the device.
///
/// A fact is used only if it shares a meaningful word with the remark ("Emily", "coffee") or
/// belongs to the same everyday topic (a question about medicine and a fact about a pill
/// schedule). Apple's sentence embedding only orders the facts that qualify: measured on its
/// own it pulled a medication fact into "How was your day?" and missed it for "Did you take
/// your medicine?".
public enum FactRanker {
  public struct Score {
    public let fact: MemoryFact
    /// 2: shares a word with the remark. 1: same topic only.
    public let strength: Int
    /// Embedding distance, used to order facts of equal strength (smaller is closer).
    public let distance: Double
  }

  private static let embedding = NLEmbedding.sentenceEmbedding(for: .english)

  /// Every fact that qualifies, strongest and closest first.
  public static func scores(for remark: String, in facts: [MemoryFact]) -> [Score] {
    let trimmed = remark.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let remarkStems = stems(trimmed)
    let remarkTopics = topics(trimmed)
    return facts.compactMap { fact -> Score? in
      let sharesWord = !remarkStems.isDisjoint(with: stems(fact.text))
      let sharesTopic = !remarkTopics.isDisjoint(with: topics(fact.text))
      guard sharesWord || sharesTopic else { return nil }
      let distance = embedding?.distance(between: trimmed, and: fact.text,
                                         distanceType: .cosine) ?? 1
      return Score(fact: fact, strength: sharesWord ? 2 : 1, distance: distance)
    }
    .sorted { ($0.strength, -$0.distance) > ($1.strength, -$1.distance) }
  }

  /// The facts to put in the prompt: every word match, at most two topic-only matches.
  public static func relevant(to remark: String, in facts: [MemoryFact],
                              limit: Int = 4) -> [MemoryFact] {
    let all = scores(for: remark, in: facts)
    let strong = all.filter { $0.strength == 2 }
    let topical = all.filter { $0.strength == 1 }.prefix(2)
    return Array((strong + topical).prefix(limit)).map(\.fact)
  }

  // MARK: - Words

  /// Meaningful words reduced to a short stem, so "game" matches "games" and "teach" matches
  /// "teacher".
  static func stems(_ text: String) -> Set<String> {
    Set(words(text).filter { !stopWords.contains($0) }.map(stem))
  }

  private static func words(_ text: String) -> [String] {
    text.lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { $0.count >= 3 }
  }

  private static func stem(_ word: String) -> String {
    word.count > 4 ? String(word.prefix(4)) : word
  }

  private static let stopWords: Set<String> = [
    "the", "and", "you", "for", "are", "was", "not", "but", "can", "did", "how", "day",
    "get", "got", "has", "had", "her", "his", "him", "its", "let", "may", "our", "out",
    "own", "say", "she", "too", "use", "way", "who", "why", "yes", "any", "all", "one",
    "two", "that", "this", "with", "have", "from", "your", "about", "would", "like", "want",
    "know", "just", "what", "when", "where", "there", "their", "they", "them", "will",
    "been", "were", "does", "going", "today", "really", "think", "could", "should", "after",
    "before", "again", "over", "into", "some", "every", "name", "named", "take", "takes",
    "gets", "home", "time", "times", "still", "then", "than", "also", "much", "very",
  ]

  // MARK: - Topics

  enum Topic: Hashable {
    case health, family, food, leisure, work
  }

  /// Everyday topics a remark or a fact touches, from a small word list.
  static func topics(_ text: String) -> Set<Topic> {
    var found = Set<Topic>()
    for word in words(text) {
      for (topic, prefixes) in topicWords where prefixes.contains(where: { matches(word, $0) }) {
        found.insert(topic)
      }
    }
    // "Takes riluzole twice a day": a dosing schedule is about health even when the drug's
    // name is not a word anyone would list.
    let lowered = text.lowercased()
    if lowered.contains("take"), dosing.contains(where: { lowered.contains($0) }) {
      found.insert(.health)
    }
    return found
  }

  /// Short entries must match the whole word ("ill" must not match "will"); longer ones match
  /// as a prefix ("medic" covers medicine and medication).
  private static func matches(_ word: String, _ entry: String) -> Bool {
    entry.count <= 3 ? word == entry : word.hasPrefix(entry)
  }

  private static let dosing = ["a day", "daily", "every morning", "every night", "per day"]

  private static let topicWords: [(Topic, [String])] = [
    (.health, ["medic", "pill", "dose", "tablet", "drug", "prescri", "pain", "hurt", "ache",
               "sick", "ill", "nurse", "doctor", "hospital", "clinic", "therap", "diagnos",
               "symptom", "tired", "fatigue", "sleep", "slept", "breath", "swallow", "feel",
               "health", "treat", "surger", "appoint", "wheelchair", "insurance"]),
    (.family, ["daughter", "son", "wife", "husband", "mother", "mom", "father", "dad",
               "brother", "sister", "kid", "child", "grand", "famil", "niece", "nephew",
               "cousin"]),
    (.food, ["tea", "coffee", "lunch", "dinner", "breakfast", "eat", "ate", "drink", "hungr",
             "thirst", "food", "meal", "soup", "cook", "snack", "restaur"]),
    (.leisure, ["game", "team", "watch", "play", "movie", "music", "read", "book", "sport",
                "show", "season", "garden", "walk"]),
    (.work, ["teach", "taught", "work", "job", "retir", "school", "career", "student",
             "office"]),
  ]
}
