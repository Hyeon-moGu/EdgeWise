import Foundation
import NaturalLanguage

/// Picks the few remembered facts that relate to what was just said, so prompts stay short
/// and unrelated facts are not dragged into replies. Runs entirely on the device.
///
/// A fact qualifies by sharing a meaningful word (`sameWord`) or an everyday topic with the
/// remark. Apple's sentence embedding is too loose to choose facts, so it only orders them.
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
    let remarkWords = wordForms(trimmed)
    let remarkTopics = topics(trimmed)
    return facts.compactMap { fact -> Score? in
      let factWords = wordForms(fact.text)
      let sharesWord = remarkWords.contains { word in factWords.contains { sameWord(word, $0) } }
      let sharesTopic = !remarkTopics.isDisjoint(with: topics(fact.text))
      guard sharesWord || sharesTopic else { return nil }
      let distance = embedding?.distance(between: trimmed, and: fact.text,
                                         distanceType: .cosine) ?? 1
      return Score(fact: fact, strength: sharesWord ? 2 : 1, distance: distance)
    }
    .sorted { ($0.strength, -$0.distance) > ($1.strength, -$1.distance) }
  }

  /// The facts to put in the prompt: every word match and, for an open question, at most two
  /// topic-only matches.
  ///
  /// Word matches come from the whole remark; topic matches and the open-question test come
  /// from the sentence that asks (`RemarkKind.focus(of:)`), so news told before a question
  /// ("The nurse said…") does not bring facts of its topic. Anything else gets word matches
  /// only. A topic match does not change a yes, a no or a choice, and under a statement the
  /// model turns it into a reply of its own ("I get tired" to news about the nurse); either way
  /// it would only pin the request to the device and mark what was said as private.
  public static func relevant(to remark: String, in facts: [MemoryFact],
                              limit: Int = 4) -> [MemoryFact] {
    let strong = scores(for: remark, in: facts).filter { $0.strength == 2 }.map(\.fact)
    let focus = RemarkKind.focus(of: remark)
    let topical = RemarkKind.classify(focus) == .open
      ? Array(scores(for: focus, in: facts)
        .filter { $0.strength == 1 && !strong.contains($0.fact) }.prefix(2).map(\.fact))
      : []
    return Array((strong + topical).prefix(limit))
  }

  /// Whether typed words share a word with any device-only fact. Asked of every fact, before
  /// any limit on how many go with a request: a hint that names a device-only fact gives it
  /// away whether or not the fact itself is sent.
  public static func namesDeviceOnlyFact(_ text: String, in facts: [MemoryFact]) -> Bool {
    scores(for: text, in: facts.filter { $0.tier == .deviceOnly }).contains { $0.strength == 2 }
  }

  // MARK: - Words

  /// A meaningful word as it was said and in its dictionary form ("grew" and "grow").
  struct WordForm: Equatable {
    let word: String
    let lemma: String
  }

  /// The meaningful words of a text, lemmatized in their sentence; a word the lemmatizer does
  /// not know (a drug's name) stands for itself.
  static func wordForms(_ text: String) -> [WordForm] {
    if let known = cache.value(for: text) { return known }
    var forms: [WordForm] = []
    let tagger = NLTagger(tagSchemes: [.lemma])
    tagger.string = text
    tagger.setLanguage(.english, range: text.startIndex ..< text.endIndex)
    tagger.enumerateTags(in: text.startIndex ..< text.endIndex, unit: .word, scheme: .lemma,
                         options: [.omitPunctuation, .omitWhitespace]) { tag, range in
      let word = text[range].lowercased()
      // The same split as `words`: "don't" is "don" and "t" there, and neither counts.
      guard word.count >= 3, word.allSatisfy({ $0.isLetter || $0.isNumber }),
            !stopWords.contains(word) else { return true }
      let lemma = tag?.rawValue.lowercased() ?? word
      if !stopWords.contains(lemma) { forms.append(WordForm(word: word, lemma: lemma)) }
      return true
    }
    cache.store(forms, for: text)
    return forms
  }

  /// Whether two words are forms of one word: the same dictionary form, one made from the
  /// other with a plain ending, or the same first six letters. The ending must be one of a
  /// short list, since "hear" is also how "heart" starts.
  static func sameWord(_ first: WordForm, _ second: WordForm) -> Bool {
    if first.lemma == second.lemma { return true }
    for a in [first.word, first.lemma] {
      for b in [second.word, second.lemma] {
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        if short.count >= 6, short.prefix(6) == long.prefix(6) { return true }
        guard short.count >= 4, long.hasPrefix(short) else { continue }
        let ending = String(long.dropFirst(short.count))
        if endings.contains(ending) || (short.hasSuffix("e") && ["r", "rs"].contains(ending)) {
          return true
        }
      }
    }
    return false
  }

  /// The same test for two words on their own, without a sentence to read them in.
  public static func sameWord(_ first: String, _ second: String) -> Bool {
    sameWord(WordForm(word: first.lowercased(), lemma: first.lowercased()),
             WordForm(word: second.lowercased(), lemma: second.lowercased()))
  }

  /// What turns a word into another form of itself: "games", "teacher", "gardening".
  private static let endings: Set<String> = [
    "s", "es", "ed", "ing", "ings", "er", "ers", "or", "ors", "ful", "ment", "ments",
  ]

  /// Word forms by text: the facts are read again with every remark.
  private static let cache = FormCache()

  private final class FormCache: @unchecked Sendable {
    private let lock = NSLock()
    private var forms: [String: [WordForm]] = [:]

    func value(for text: String) -> [WordForm]? {
      lock.withLock { forms[text] }
    }

    func store(_ value: [WordForm], for text: String) {
      lock.withLock {
        if forms.count > 500 { forms.removeAll() }
        forms[text] = value
      }
    }
  }

  private static func words(_ text: String) -> [String] {
    text.lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { $0.count >= 3 }
  }

  /// Words that say nothing about what a remark is about, so sharing one connects nothing:
  /// small words, the verbs a fact is framed with, and words about time and degree.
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

  /// An everyday topic, kept narrow so that a fact about tea does not answer one about dinner.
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
    // A dosing schedule is about health even when the drug's name is in no list.
    let lowered = text.lowercased()
    if lowered.contains("take"), dosing.contains(where: { lowered.contains($0) }) {
      found.insert(.health)
    }
    return found
  }

  /// Drops "feel" directly before "like" or "about", where it means want or think, not health.
  private static func withoutFeelPhrases(_ text: String) -> String {
    text.replacingOccurrences(of: #"\bfeel\s+(?=(like|about)\b)"#, with: "",
                              options: [.regularExpression, .caseInsensitive])
  }

  /// Entries of five letters or more match as the start of a word ("medic"); shorter ones
  /// match only the word and its plain endings, so "ill" is not in "will".
  private static func matches(_ word: String, _ entry: String) -> Bool {
    guard entry.count <= 4 else { return word.hasPrefix(entry) }
    guard word.hasPrefix(entry) || (entry.hasSuffix("e") && word.hasPrefix(entry.dropLast()))
    else { return false }
    if topicEndings.contains(String(word.dropFirst(entry.count))) { return true }
    return entry.hasSuffix("e")
      && ["ed", "ing"].contains(String(word.dropFirst(entry.count - 1)))
  }

  private static let topicEndings: Set<String> = ["", "s", "es", "ed", "ing", "ings", "ful"]

  private static let dosing = ["a day", "daily", "every morning", "every night", "per day"]

  private static let topicWords: [(Topic, [String])] = [
    (.health, ["medic", "pill", "dose", "dosage", "tablet", "drug", "prescri", "pain",
               "painkill", "hurt", "ache", "sick", "sickness", "ill", "illness", "nurse",
               "doctor", "hospital", "clinic", "therap", "diagnos",
               "symptom", "tired", "fatigue", "sleep", "slept", "breath", "swallow", "feel",
               // Not "treat", which is also an offer: "Shall I treat you to lunch?"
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
