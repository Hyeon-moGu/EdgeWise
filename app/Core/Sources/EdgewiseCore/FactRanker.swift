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

  /// The facts to put in the prompt: every word match and, for an open question or a
  /// statement, at most two topic-only matches.
  ///
  /// A yes-or-no question and a choice get word matches only. Their answers are a yes, a no
  /// or one of the options, which a fact on the same topic does not change: with "Takes
  /// riluzole twice a day." in the request the model still wrote "Yes, I took it." to "Did
  /// you take your medicine?". What the fact did do was pin the request to the device, mark
  /// what was said as private, and turn up in the other tiles ("I want tea instead." under
  /// a choice between a game and lunch).
  public static func relevant(to remark: String, in facts: [MemoryFact],
                              limit: Int = 4) -> [MemoryFact] {
    let all = scores(for: remark, in: facts)
    let strong = all.filter { $0.strength == 2 }
    let kind = RemarkKind.classify(remark)
    let topical = kind == .yesNo || kind == .choice ? []
      : Array(all.filter { $0.strength == 1 }.prefix(2))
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

  /// Words that say nothing about what a remark is about, so sharing one connects nothing.
  /// Besides the small words of any sentence, this holds the verbs a fact is framed with
  /// ("Loves the Seattle Mariners", "Prefers tea over coffee") and words about time and degree
  /// ("two years ago", "the late afternoon"). Measured with the sample profile before those
  /// were added: "Happy new year!" sent "Was diagnosed with ALS two years ago.", "I love you."
  /// sent "Loves the Seattle Mariners and watches every game." and "Sorry I'm late." sent
  /// "Gets tired in the late afternoon.". Words such as watch, game, school and afternoon
  /// still connect: "What would you like to watch tonight?" brings the Mariners fact.
  private static let stopWords: Set<String> = [
    "the", "and", "you", "for", "are", "was", "not", "but", "can", "did", "how", "day",
    "get", "got", "has", "had", "her", "his", "him", "its", "let", "may", "our", "out",
    "own", "say", "she", "too", "use", "way", "who", "why", "yes", "any", "all", "one",
    "two", "that", "this", "with", "have", "from", "your", "about", "would", "like", "want",
    "know", "just", "what", "when", "where", "there", "their", "they", "them", "will",
    "been", "were", "does", "going", "today", "really", "think", "could", "should", "after",
    "before", "again", "over", "into", "some", "every", "name", "named", "take", "takes",
    "gets", "home", "time", "times", "still", "then", "than", "also", "much", "very",
    // How a fact is framed.
    "love", "loves", "loved", "enjoy", "enjoys", "prefer", "prefers", "hate", "hates",
    // Time and degree. Not "old" or "back": "How old are you?" needs the age fact and
    // "How's your back?" the back pain, or the model makes one up.
    "year", "years", "ago", "late", "early", "new", "high", "low", "good", "great",
    "well", "more", "most", "many", "long", "last", "next", "always", "never", "often",
    "usually", "here", "come", "comes", "came", "make", "makes", "made", "need",
    "needs", "thing", "things", "something", "anything", "lot", "lots", "little", "big",
  ]

  // MARK: - Topics

  /// Kept narrow. With one topic for all food and drink and one for all pastimes, "Prefers
  /// tea over coffee." went with "What do you want for dinner?" and the model answered "Tea
  /// is my dinner choice."; "Loves the Seattle Mariners" went with "What kind of music do
  /// you want on?" and it answered "Mariners music, please play." (47 tiles in the 360
  /// drafts of 2026-11-25 used a fact that way).
  enum Topic: Hashable {
    case health, family, drink, meal, sport, screen, music, reading, outdoors, work
  }

  /// Everyday topics a remark or a fact touches, from a small word list.
  static func topics(_ text: String) -> Set<Topic> {
    var found = Set<Topic>()
    for word in words(withoutFeelPhrases(text)) {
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

  /// Drops the word "feel" where the next word is "like" or "about": there it means want or
  /// think, not health. Measured with the sample profile before this rule: "Do you feel like
  /// going out?" sent "Takes riluzole twice a day." and "Gets tired in the late afternoon.",
  /// and "How do you feel about the game?" sent both next to the Mariners fact. Only "feel"
  /// directly followed by the word counts, so "How are you feeling?", "How do you feel today?"
  /// and "How do you feel? Like, honestly?" are still about health.
  private static func withoutFeelPhrases(_ text: String) -> String {
    text.replacingOccurrences(of: #"\bfeel\s+(?=(like|about)\b)"#, with: "",
                              options: [.regularExpression, .caseInsensitive])
  }

  /// Entries of five letters or more match as the start of a word ("medic" covers medicine
  /// and medication). Shorter ones match the word itself and its plain endings only ("eat",
  /// "eats", "eating"; "game", "games"), so "show" is not in "shower", "band" not in
  /// "bandage" and "ill" not in "will" or "illness".
  private static func matches(_ word: String, _ entry: String) -> Bool {
    guard entry.count <= 4 else { return word.hasPrefix(entry) }
    guard word.hasPrefix(entry) || (entry.hasSuffix("e") && word.hasPrefix(entry.dropLast()))
    else { return false }
    if endings.contains(String(word.dropFirst(entry.count))) { return true }
    // "hike" -> "hiking", "dose" -> "dosed".
    return entry.hasSuffix("e")
      && ["ed", "ing"].contains(String(word.dropFirst(entry.count - 1)))
  }

  private static let endings: Set<String> = ["", "s", "es", "ed", "ing", "ings", "ful"]

  private static let dosing = ["a day", "daily", "every morning", "every night", "per day"]

  private static let topicWords: [(Topic, [String])] = [
    (.health, ["medic", "pill", "dose", "dosage", "tablet", "drug", "prescri", "pain",
               "painkill", "hurt", "ache", "sick", "sickness", "ill", "illness", "nurse",
               "doctor", "hospital", "clinic", "therap", "diagnos",
               "symptom", "tired", "fatigue", "sleep", "slept", "breath", "swallow", "feel",
               // Not "treat": "Shall I treat you to lunch?" brought the ALS diagnosis.
               "health", "treatment", "surger", "appoint", "wheelchair", "insurance"]),
    (.family, ["daughter", "son", "wife", "husband", "mother", "mom", "father", "dad",
               "brother", "sister", "kid", "child", "grand", "famil", "niece", "nephew",
               "cousin"]),
    (.drink, ["tea", "coffee", "drink", "drank", "thirst", "water", "juice", "milk", "soda",
              "beer", "wine"]),
    (.meal, ["lunch", "dinner", "breakfast", "eat", "eaten", "ate", "hungr", "food", "meal", "soup",
             "cook", "snack", "restaur", "sandwich"]),
    (.sport, ["game", "team", "sport", "season", "baseball", "football", "basketball",
              "soccer", "score", "inning"]),
    (.screen, ["watch", "movie", "show", "film", "series", "episode", "channel"]),
    (.music, ["music", "song", "sing", "band", "radio", "concert", "album"]),
    (.reading, ["read", "book", "novel", "newspaper", "magazine"]),
    (.outdoors, ["garden", "walk", "park", "outside", "hike"]),
    (.work, ["teach", "taught", "work", "job", "retir", "school", "career", "student",
             "office"]),
  ]
}
