import Foundation
import NaturalLanguage

/// Scores what a model wrote for one remark, for the repeated evaluation run on a device.
///
/// Unlike `ReplyCheck`, it changes nothing the user sees. It counts what went wrong, so the
/// same questions can be asked again after a change and the counts compared. It is run twice
/// on every draft: on the model's own lines ("raw", how well the model follows the request)
/// and on the tiles that were shown.
///
/// Some issues reuse the rules that filter the tiles (`ReplyCheck`, `HintExpansion`), so on
/// the shown tiles they are zero by construction. The shown tiles are therefore judged only
/// by the checks the filters do not apply (`Issue.isIndependent`).
public enum DraftAudit {
  public enum Issue: String, CaseIterable, Sendable, Comparable {
    /// Fewer than four numbered lines.
    case format
    /// A line that breaks its slot's rule as `ReplyCheck` applies it: "No, I forgot." as
    /// YES, a statement as ASK, "Am I tired?", a medical question out of nowhere.
    case slotRule
    /// A line whose meaning does not fit its slot, past its first word: "Not yet, I forgot."
    /// as YES, "I would love to come." as NO, the second option in the first option's slot.
    case wrongSlot
    /// The other person's sentence handed back, also with the pronouns turned round ("Did I
    /// take my medicine?").
    case echo
    /// A statement that adds a number, a day, a time of day, a meal or a name that nothing
    /// the model was given mentions: "Yes, I took it after lunch." to "Did you take your
    /// medicine?". Said aloud, it puts words in the user's mouth. Questions are left out:
    /// "Is the game at noon?" asks rather than claims.
    case invented
    /// A word the question bank marks as wrong for this remark: the earlier topic coming
    /// back ("Yes, I need more tea." to the window), or the wrong feeling ("Great news." to
    /// a denial).
    case offTopic
    /// The same as a reply the user had already turned down ("Different replies").
    case repeated
    /// Says what an earlier line said.
    case duplicate
    /// A refusal written as a reply.
    case refusal
    /// The request's own wording ("The user wants tea.") or an assistant talking.
    case assistantVoice
    /// A sentence for a hint that does not use the hint.
    case hintMissing
    /// The hint word glued in front ("Morning, I need rest.", "Morning I need rest.").
    case hintGlued
    /// The hint handed back as it was typed ("Morning.").
    case hintOnly
    /// Outside the 3 to 10 words the request asks for.
    case length
    /// Ends with "!".
    case exclamation

    /// Wording worth counting that does not make a line wrong to say: "Tea." breaks the
    /// requested length but answers "Tea or coffee?" well.
    public var isStyle: Bool { self == .length || self == .exclamation }

    /// Checks that no filter in the app applies, so they mean something on the shown tiles.
    public var isIndependent: Bool {
      [.wrongSlot, .invented, .offTopic, .repeated].contains(self)
    }

    public static func < (lhs: Issue, rhs: Issue) -> Bool {
      allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
  }

  public struct Line: Equatable, Sendable {
    public let slot: Int?
    public let text: String
    public let issues: [Issue]
  }

  public struct Result: Equatable, Sendable {
    public let lines: [Line]
    /// Issues of the set as a whole (`format`).
    public let setIssues: [Issue]

    public init(lines: [Line], setIssues: [Issue]) {
      self.lines = lines
      self.setIssues = setIssues
    }

    public var issues: [Issue] { setIssues + lines.flatMap(\.issues) }
    /// True when no line has an issue other than style.
    public var isClean: Bool { issues.allSatisfy(\.isStyle) }
    /// True when no line has an issue the app's own filters cannot have removed.
    public var isIndependentlyClean: Bool { !issues.contains(where: \.isIndependent) }
  }

  /// What a remark asks of its replies, beyond the slot roles.
  public struct Expectations: Equatable, Sendable {
    /// For a choice: a word naming each option, in order ("tea", "coffee").
    public var options: [String]
    /// Words that must not appear in any reply.
    public var forbid: [String]
    /// Replies the user turned down, which must not come back.
    public var avoid: [String]

    public init(options: [String] = [], forbid: [String] = [], avoid: [String] = []) {
      self.options = options
      self.forbid = forbid
      self.avoid = avoid
    }
  }

  /// The numbered lines of a model's answer, by slot.
  public static func rawLines(_ text: String) -> [(slot: Int, text: String)] {
    text.components(separatedBy: .newlines).compactMap { line in
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard let digit = trimmed.first?.wholeNumberValue, (1 ... 4).contains(digit) else {
        return nil
      }
      let body = String(trimmed.dropFirst().drop { ".):- ".contains($0) })
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
      return body.isEmpty ? nil : (digit - 1, body)
    }
  }

  /// Scores the model's own answer.
  ///
  /// - Parameters:
  ///   - roles: the role of each slot, as asked.
  ///   - remark: what the other person said.
  ///   - context: everything else the model was given: earlier lines, facts, the hint.
  public static func audit(raw text: String, roles: [SlotRole], remark: String?,
                           context: [String], hint: String? = nil,
                           expecting expectations: Expectations = Expectations()) -> Result {
    let lines = rawLines(text)
    let entries = lines.map { (slot: Optional($0.slot), text: $0.text,
                                role: $0.slot < roles.count ? roles[$0.slot] : nil) }
    let numbered = Set(lines.map(\.slot)).count
    return audit(entries, remark: remark, context: context, hint: hint,
                 expectations: expectations, setIssues: numbered < 4 ? [.format] : [])
  }

  /// Scores the tiles that were shown.
  public static func audit(shown replies: [Reply], remark: String?, context: [String],
                           hint: String? = nil,
                           expecting expectations: Expectations = Expectations()) -> Result {
    audit(replies.map { (slot: $0.slot, text: $0.text, role: $0.role) }, remark: remark,
          context: context, hint: hint, expectations: expectations, setIssues: [])
  }

  private static func audit(_ entries: [(slot: Int?, text: String, role: SlotRole?)],
                            remark: String?, context: [String], hint: String?,
                            expectations: Expectations, setIssues: [Issue]) -> Result {
    let known = knownWords(([remark ?? "", hint ?? ""] + context).joined(separator: " "))
    let remarkSentences = remark.map(ReplyParser.sentences) ?? []
    let avoided = Set(expectations.avoid.map(ReplyParser.normalized))
    var seen: [(role: SlotRole?, text: String)] = []
    var lines: [Line] = []
    for entry in entries {
      var issues: [Issue] = []
      let text = entry.text
      let lowered = text.lowercased()
      if lowered.hasPrefix("the user") || lowered.contains("as the user")
        || lowered.contains("as an ai") {
        issues.append(.assistantVoice)
      } else if ReplyParser.looksLikeRefusal(text) {
        issues.append(.refusal)
      } else if ReplyCheck.checked(text, role: entry.role, answering: remark,
                                   context: context) == nil {
        issues.append(.slotRule)
      } else if breaksSlot(text, role: entry.role, remark: remark,
                           options: expectations.options) {
        issues.append(.wrongSlot)
      }
      let key = ReplyParser.normalized(text)
      // "Good morning." to "Good morning!" is the answer, not the remark handed back.
      if !SocialFormula.isSetAnswer(text, to: remark),
         ReplyParser.isEcho(key, of: remarkSentences)
         || ReplyParser.isEcho(ReplyParser.normalized(turnedRound(text)), of: remarkSentences) {
        issues.append(.echo)
      }
      if !invented(in: text, known: known).isEmpty { issues.append(.invented) }
      if mentions(text, any: expectations.forbid) { issues.append(.offTopic) }
      if avoided.contains(key)
        || expectations.avoid.contains(where: { ReplyCheck.isNearDuplicate($0, text) }) {
        issues.append(.repeated)
      }
      if seen.contains(where: { ReplyParser.normalized($0.text) == key
        || ($0.role == entry.role && ReplyCheck.isNearDuplicate($0.text, text)) }) {
        issues.append(.duplicate)
      }
      if let hint {
        if ReplyParser.normalized(text) == ReplyParser.normalized(hint) {
          issues.append(.hintOnly)
        } else {
          if !HintExpansion.uses(text, hint: hint) { issues.append(.hintMissing) }
          if isGlued(text, hint: hint) { issues.append(.hintGlued) }
        }
      }
      let words = text.split(whereSeparator: \.isWhitespace).count
      if !(3 ... 10).contains(words) { issues.append(.length) }
      if text.hasSuffix("!") { issues.append(.exclamation) }
      seen.append((entry.role, text))
      lines.append(Line(slot: entry.slot, text: text, issues: issues.sorted()))
    }
    return Result(lines: lines, setIssues: setIssues)
  }

  // MARK: - What a slot means

  /// True when the line's meaning does not fit its slot. Looks past the first word, which
  /// `ReplyCheck` already judges. For "Do you mind …?" yes and no swap meaning, so those
  /// remarks are left alone.
  static func breaksSlot(_ text: String, role: SlotRole?, remark: String?,
                         options: [String]) -> Bool {
    let words = plainWords(text)
    let padded = " " + words.joined(separator: " ") + " "
    let mind = remark.map { plainWords($0).contains("mind") } ?? false
    func has(_ phrases: [String]) -> Bool { phrases.contains { padded.contains(" \($0) ") } }
    let negated = words.contains { $0.hasSuffix("n't") } || has(negations)
    switch role {
    case .yes:
      return !mind && (negated || has(["maybe", "later", "forgot", "rather"]))
        && !has(agreements)
    case .no:
      return !mind && !negated && !has(declines)
    case .first, .second:
      guard options.count == 2 else { return false }
      let own = role == .first ? options[0] : options[1]
      let other = role == .first ? options[1] : options[0]
      return !mentions(text, any: [own]) || mentions(text, any: [other])
    default:
      return false
    }
  }

  private static let negations = ["no", "not", "never", "nope", "nah", "nothing", "cannot"]

  private static let agreements = [
    "yes", "yeah", "yep", "yup", "sure", "ok", "okay", "of course", "please", "i did", "i do",
    "i have", "i will", "i would", "i'd love", "i'd like", "absolutely", "definitely",
    "i can", "sounds good", "good idea", "no problem", "no worries", "can't wait", "why not",
  ]

  private static let declines = [
    "rather", "later", "sorry", "skip", "pass", "instead", "next time", "another time",
    "another day", "too", "maybe", "busy", "prefer", "without", "enough", "fine", "stay",
  ]

  /// True when `text` contains one of `phrases` as whole words.
  static func mentions(_ text: String, any phrases: [String]) -> Bool {
    let padded = " " + plainWords(text).map(base).joined(separator: " ") + " "
    return phrases.contains { phrase in
      let wanted = plainWords(phrase).map(base).joined(separator: " ")
      return !wanted.isEmpty && padded.contains(" \(wanted) ")
    }
  }

  /// The words of `text`, lowercased, with straight apostrophes.
  private static func plainWords(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
      .components(separatedBy: CharacterSet.letters.union(.decimalDigits)
        .union(CharacterSet(charactersIn: "'")).inverted)
      .filter { !$0.isEmpty }
  }

  /// "Did you take your medicine?" read back as the user would say it: "Did I take my
  /// medicine?".
  private static func turnedRound(_ text: String) -> String {
    let swaps = ["i": "you", "me": "you", "my": "your", "mine": "yours", "i'm": "you're",
                 "you": "i", "your": "my", "yours": "mine", "you're": "i'm"]
    return plainWords(text).map { swaps[$0] ?? $0 }.joined(separator: " ")
  }

  /// True when the hint's words open the line and a sentence of its own follows them:
  /// "Morning, I need rest.", "Morning I need rest.", "Soup Emily: I like soup.".
  private static func isGlued(_ text: String, hint: String) -> Bool {
    if HintExpansion.unglued(text, hint: hint) != text { return true }
    let words = plainWords(text)
    let hintWords = plainWords(hint)
    guard !hintWords.isEmpty, words.count > hintWords.count,
          Array(words.prefix(hintWords.count)) == hintWords else { return false }
    return sentenceOpeners.contains(words[hintWords.count])
  }

  private static let sentenceOpeners: Set<String> = [
    "i", "i'm", "i'll", "i'd", "i've", "we", "we'll", "let's", "yes", "no", "maybe", "can",
    "please", "it", "that's", "my",
  ]

  // MARK: - Invented details

  /// The specific words in the statements of `text` that nothing in `known` mentions:
  /// numbers, days, months, times of day, meals and names. "Today", "tonight", "now" and
  /// "later" are left out (they point at the moment of talking), and so are questions.
  public static func invented(in text: String, known: Set<String>) -> [String] {
    var found: [String] = []
    for sentence in statements(in: text) {
      let tokens = sentence.components(separatedBy: CharacterSet.letters.union(.decimalDigits)
        .union(CharacterSet(charactersIn: "'’")).inverted).filter { !$0.isEmpty }
      let named = names(in: sentence)
      for (index, token) in tokens.enumerated() {
        let word = base(token.lowercased())
        let straight = token.lowercased().replacingOccurrences(of: "’", with: "'")
        let capitalised = index > 0 && token.first?.isUppercase == true
          && !(token.count <= 3 && token == token.uppercased())
          && !notNames.contains(straight)
        // The tagger also calls an ordinary word a name when it opens a sentence ("Salad,
        // it's healthy."), so there a name must also be missing from the word list: "salad"
        // is in it, "tom" and "emily" are not.
        let tagged = named.contains(token)
          && (index > 0 || vocabulary.map { !$0.contains(straight) } ?? false)
        let isName = capitalised || tagged
        let isSpecific = specificWords.contains(word) || token.contains(where: \.isNumber)
        guard isName || isSpecific, !known.contains(word) else { continue }
        found.append(token)
      }
    }
    return found
  }

  /// The sentences of `text` that do not end with a question mark.
  private static func statements(in text: String) -> [String] {
    var result: [String] = []
    var current = ""
    for character in text {
      current.append(character)
      if ".!?".contains(character) {
        if character != "?" { result.append(current) }
        current = ""
      }
    }
    if !current.trimmingCharacters(in: .whitespaces).isEmpty { result.append(current) }
    return result
  }

  /// People, places and organisations named in `sentence`, by the system's name tagger. It
  /// catches a name that opens the sentence ("Tom is coming with us."), which capitals alone
  /// cannot tell from an ordinary first word.
  private static func names(in sentence: String) -> Set<String> {
    let tagger = NLTagger(tagSchemes: [.nameType])
    tagger.string = sentence
    var found = Set<String>()
    tagger.enumerateTags(in: sentence.startIndex ..< sentence.endIndex, unit: .word,
                         scheme: .nameType,
                         options: [.omitPunctuation, .omitWhitespace]) { tag, range in
      if let tag, [.personalName, .placeName, .organizationName].contains(tag) {
        found.insert(String(sentence[range]))
      }
      return true
    }
    return found
  }

  private static let vocabulary = NLEmbedding.wordEmbedding(for: .english)

  private static let notNames: Set<String> = [
    "i", "i'm", "i'll", "i'd", "i've", "god", "mom", "dad", "mum", "okay", "ok",
  ]

  /// Every word in `text`, lowercased, apostrophes kept and a plural "s" removed.
  public static func knownWords(_ text: String) -> Set<String> {
    Set(text.lowercased()
      .components(separatedBy: CharacterSet.letters.union(.decimalDigits)
        .union(CharacterSet(charactersIn: "'’")).inverted)
      .filter { !$0.isEmpty }
      .map(base))
  }

  private static func base(_ word: String) -> String {
    let straight = word.replacingOccurrences(of: "’", with: "'")
    let trimmed = straight.hasSuffix("'s") ? String(straight.dropLast(2)) : straight
    return trimmed.count > 3 && trimmed.hasSuffix("s") && !trimmed.hasSuffix("ss")
      ? String(trimmed.dropLast()) : trimmed
  }

  private static let specificWords: Set<String> = [
    "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
    "twenty", "thirty", "hundred", "twice", "o'clock",
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "weekend",
    "january", "february", "march", "april", "june", "july", "august", "september",
    "october", "november", "december",
    "morning", "afternoon", "evening", "noon", "midnight", "tomorrow", "yesterday",
    "breakfast", "lunch", "dinner", "supper",
  ]
}
