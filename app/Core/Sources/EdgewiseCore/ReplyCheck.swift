import Foundation

/// Checks on one reply line after the model has written it, before it becomes a tile.
///
/// A nod can speak a tile, so the YES and NO tiles must hold what their label says, and a
/// slot is worth more than a line that repeats another. A check keeps a line or drops it; a
/// dropped line leaves its slot to `ReplyParser.standIn(for:)`. Wording changes only for a
/// yes or no in front of an open answer, an offer answered as if the user would do it, and a
/// refusal cut off after "want". A rule that is unsure keeps the line, since dropping a good
/// reply leaves the user less to say. Each check sees only the line, the remark and the
/// context, so a tile never changes or disappears once it has streamed in.
public enum ReplyCheck {
  /// The question back used when the model repeats an open question about the user.
  public static let sameQuestionBack = "What about you?"

  /// The line to show in a slot, or nil when it must not be shown there.
  ///
  /// - Parameter context: from `context(history:pendingPartner:facts:)`; nil turns the medical
  ///   check off.
  public static func checked(_ text: String, role: SlotRole?, answering remark: String?,
                             context: [String]?) -> String? {
    let all = words(text)
    guard let first = all.first else { return nil }
    let second = all.count > 1 ? all[1] : ""
    let third = all.count > 2 ? all[2] : ""

    // "The user wants tea." is the request's own wording, never something to say aloud.
    if first == "the", beforeApostrophe(second) == "user" { return nil }

    switch role {
    case .yes:
      // A nod speaks this tile, so it must never say no ("No problem." still agrees).
      let saysNo = ["no", "nope", "nah"].contains(first) && !agreeingNo.contains(second)
      if saysNo, !asksMind(remark) { return nil }
      if doesOfferedAction(all, remark: remark) { return "Yes, please." }
    case .no:
      // A shake speaks this tile, so it must never say yes.
      if ["yes", "yeah", "yep", "yup"].contains(first), !asksMind(remark) { return nil }
      if doesOfferedAction(all, remark: remark) { return "No, thank you." }
      return finishingWant(text, all, remark: remark)
    case .ask:
      // A statement under the ASK label is dropped; a question without its mark still counts.
      let opener = beforeApostrophe(first)
      if !text.contains("?"), !questionStarts.contains(first), !questionStarts.contains(opener) {
        return nil
      }
      // Under an offer the user is the one asked: "Should I bring it?" swaps the places. Under
      // a clear offer "Why…?" questions a kindness; after advice it is a fair question.
      if let verb = acceptedOffer(in: remark),
         userDoes(verb, all) || (first == "why" && invitesThanks(remark)) {
        return nil
      }
      // Only the user knows how they feel or what they did: "Am I tired?" asks the wrong person.
      if first == "am", second == "i", ownStates.contains(third) { return nil }
      // "Did I miss lunch?" is something the other person knows.
      if ["did", "was", "have", "had"].contains(first), second == "i", third != "miss" {
        return nil
      }
      if questionWords.contains(first), second == "am", third == "i" { return nil }
      // A medical question out of nowhere is dropped, unless it asks for help or the remark,
      // the exchange before it or a fact sent with the request touches health.
      if let context, namesMedicine(all), !asksForHelp(first, second),
         !touchesHealth(([remark ?? ""] + context).joined(separator: " ")) {
        return nil
      }
    case .unsure:
      // "I will check later." sends the user off to check what often cannot be checked.
      if all.contains("check") { return nil }
    case .answer:
      return withoutYesOrNo(text)
    case .first, .second:
      let answer = withoutYesOrNo(text)
      return askingForOfferedAction(answer, remark: remark) ?? answer
    default:
      break
    }
    return text
  }

  /// The line without a leading yes or no, which answers nothing to an open question or a
  /// choice. Only an opener set off by a comma or a full stop counts ("No one called."
  /// stays), and a short rest stays as it was.
  static func withoutYesOrNo(_ text: String) -> String {
    let opener = #"^\s*(?i:yes|yeah|yep|yup|no|nope|nah)[,.!]\s+"#
    guard let range = text.range(of: opener, options: .regularExpression) else { return text }
    let rest = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
    guard rest.split(separator: " ").count >= 2 else { return text }
    return rest.prefix(1).uppercased() + rest.dropFirst()
  }

  // MARK: - Offers

  /// The verb of what the other person offers to do ("open" in "Should I open the window?").
  static func offeredAction(in remark: String?) -> String? {
    offer(in: remark)?.verb
  }

  /// The offered verb and the word that puts the offer: "should", "can", "shall", "want" …
  private static func offer(in remark: String?) -> (verb: String, opener: String)? {
    guard let remark else { return nil }
    // Clause by clause, so "Can I ask, do you want me to call her?" reads "ask" as the end
    // of its clause.
    var all: [String] = []
    var clauseEnds = Set<Int>()
    for clause in RemarkKind.focus(of: remark).components(separatedBy: clauseMarks) {
      all += words(clause)
      clauseEnds.insert(all.count - 1)
    }
    for index in all.indices {
      let rest = Array(all[index...])
      if rest.count >= 3, ["should", "shall", "can", "could", "may"].contains(rest[0]),
         rest[1] == "i", index == 0 || !["what", "how", "where", "when", "who", "why"]
         .contains(all[index - 1]) {
        // "Could I possibly borrow it?": the verb comes after the adverb.
        let skipped = rest.dropFirst(2).prefix { adverbs.contains($0) }.count
        let action = Array(rest.dropFirst(2 + skipped))
        guard let verb = action.first, verb != "not" else { return nil }
        // "Can I ask you something?" and "Can I ask, …" ask leave to speak; "Should I ask
        // the nurse?" offers.
        if verb == "ask" {
          if clauseEnds.contains(index + 2 + skipped) || action.count == 1 { continue }
          if action[1] == "you" { return nil }
          return (verb, rest[0])
        }
        // "Should I be worried?" offers nothing.
        return notOffers.contains(verb) ? nil : (verb, rest[0])
      }
      if rest.count >= 4, ["want", "like", "need"].contains(rest[0]), rest[1] == "me",
         rest[2] == "to" {
        // "Does Emily want me to pick her up?" asks what someone else wants.
        let before = all[..<index]
        if before.contains(where: { $0.hasSuffix("n't") || $0 == "not" }) { return nil }
        if before.contains(where: askers.contains), !before.contains("you") { return nil }
        // "Do you want me to not tell anyone?" asks what to leave undone.
        return rest[3] == "not" ? nil : (rest[3], rest[0])
      }
    }
    return nil
  }

  /// The offered verb when the remark is a yes-or-no offer the user accepts or declines.
  /// Leaving is left out: "Should I go?" is not a kindness to thank someone for.
  static func acceptedOffer(in remark: String?) -> String? {
    guard let remark, let verb = offeredAction(in: remark), !["go", "leave"].contains(verb),
          RemarkKind.classify(remark) == .yesNo else { return nil }
    return verb
  }

  /// Whether the remark is an offer that thanks answer, so the YES and NO tiles can be set
  /// before the model writes: "Do you want me to …?", "Would you like me to …?", "Need me to
  /// …?", "Shall I …?". "Should I …?" and "Can I …?" also ask for advice or leave ("Should I
  /// take the job?"), where "Yes, please." would be no answer.
  public static func invitesThanks(_ remark: String?) -> Bool {
    guard acceptedOffer(in: remark) != nil, let opener = offer(in: remark)?.opener else {
      return false
    }
    return ["shall", "want", "like", "need"].contains(opener)
  }

  /// Whether the line has the user do `verb`: "I raise it", "Should I bring it?", "Why do you
  /// want me to stay?".
  private static func userDoes(_ verb: String, _ all: [String]) -> Bool {
    guard !notOffers.contains(verb) else { return false }
    let forms: Set<String> = [verb, verb + "s", verb + "ing", verb + "ed"]
    for index in all.indices where ["i", "i'll", "me"].contains(all[index]) {
      // "Could you help me get up?" asks the other person.
      if all[index] == "me", index == 0 || !["want", "need", "like"].contains(all[index - 1]) {
        continue
      }
      var next = index + 1
      while next < all.count, ownModals.contains(all[next]) || ["to", "not"].contains(all[next]) {
        next += 1
      }
      if next < all.count, forms.contains(all[next]) { return true }
    }
    return false
  }

  /// Whether the reply has the user do what the other person offered ("Yes, I will open
  /// it."). The user is being asked, so the reply becomes "Yes, please." or "No, thank you."
  private static func doesOfferedAction(_ all: [String], remark: String?) -> Bool {
    guard let verb = offeredAction(in: remark) else { return false }
    for index in all.indices where all[index] == "i" || all[index] == "i'll" {
      var next = index + 1
      if all[index] == "i" {
        guard next < all.count else { continue }
        if ownModals.contains(all[next]) {
          next += 1
        } else if ["want", "need"].contains(all[next]), next + 1 < all.count,
                  all[next + 1] == "to" {
          next += 2
        } else {
          continue
        }
      }
      if next < all.count, all[next] == "not" { next += 1 }
      if next < all.count, all[next] == verb { return true }
    }
    return false
  }

  /// The reply as a request when it has the user do what was offered ("I should call Emily."
  /// becomes "Call Emily, please."), or nil.
  private static func askingForOfferedAction(_ text: String, remark: String?) -> String? {
    guard let verb = offeredAction(in: remark) else { return nil }
    let escaped = NSRegularExpression.escapedPattern(for: verb)
    let opener = "^\\s*(?i:i(?:['’]ll|\\s+(?:will|should|shall|can|would|could)))\\s+(?=(?i:\(escaped))\\b)"
    guard let range = text.range(of: opener, options: .regularExpression) else { return nil }
    let rest = text[range.upperBound...]
      .trimmingCharacters(in: CharacterSet(charactersIn: ".! ").union(.whitespaces))
    guard !rest.isEmpty, !rest.contains("?") else { return nil }
    return rest.prefix(1).uppercased() + rest.dropFirst() + ", please."
  }

  /// The refusal with "to" put back when the length limit cut it off after "want".
  private static func finishingWant(_ text: String, _ all: [String], remark: String?) -> String {
    guard all.last == "want", let before = all.dropLast().last,
          before == "not" || before == "don't", let remark else { return text }
    let asked = words(RemarkKind.focus(of: remark))
    guard zip(asked, asked.dropFirst()).contains(where: { $0 == "want" && $1 == "to" }) else {
      return text
    }
    let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: ".! ").union(.whitespaces))
    return trimmed + " to."
  }

  /// How a reply says the user will do something themselves.
  private static let ownModals: Set<String> = [
    "will", "should", "shall", "can", "would", "could", "must", "won't", "shouldn't", "can't",
    "cannot", "wouldn't",
  ]

  private static let questionWords: Set<String> = ["why", "how", "when", "where", "what"]

  /// Verbs after "Should I" or "Can I" that ask about the speaker rather than offer to act.
  private static let notOffers: Set<String> = [
    "be", "worry", "say", "know", "think", "feel", "wonder", "borrow", "mind", "have",
  ]

  private static let adverbs: Set<String> = ["just", "also", "possibly", "maybe", "perhaps"]

  private static let clauseMarks = CharacterSet(charactersIn: ",;:—–")

  /// Words that open a question about a subject: "Does Emily …", "Did the doctor …".
  private static let askers: Set<String> = ["do", "does", "did", "would", "will"]

  /// Whether two replies say nearly the same thing, so the second one wastes a slot.
  ///
  /// Content words, negation and asking are compared; a reply with no content word is never
  /// a duplicate. Words are compared whole, apart from a final "s": a wrong match costs a tile.
  public static func isNearDuplicate(_ first: String, _ second: String) -> Bool {
    let one = key(first)
    let two = key(second)
    return !one.content.isEmpty && one.content == two.content && one.negated == two.negated
      && one.asks == two.asks
  }

  /// Whether the remark is an open question about the user that they can hand back with
  /// "What about you?" ("How was your day?").
  public static func handsBack(_ remark: String) -> Bool {
    let focus = RemarkKind.focus(of: remark)
    let all = words(focus)
    guard RemarkKind.classify(focus) == .open, let first = all.first,
          all.contains("you") || all.contains("your"),
          ["what", "how", "where", "when", "which"].contains(beforeApostrophe(first)) else {
      return false
    }
    return !ReplyParser.normalized(focus).hasSuffix("about you")
  }

  /// What a reply may draw on besides the remark: the exchange just before it and the facts
  /// sent with the request. Earlier turns are left out.
  ///
  /// - Parameters:
  ///   - history: the committed turns, oldest first.
  ///   - pendingPartner: what the other person is still saying; when nil, the last partner
  ///     turn in `history` is the remark being answered and is left out.
  public static func context(history: [Turn], pendingPartner: String?,
                             facts: [MemoryFact]) -> [String] {
    var turns = history
    if pendingPartner == nil, let remark = turns.lastIndex(where: { $0.speaker == .partner }) {
      turns.remove(at: remark)
    }
    let start = turns.lastIndex(where: { $0.speaker != .user }) ?? turns.startIndex
    return turns[start...].map(\.text) + facts.map(\.text)
  }

  // MARK: - Words

  /// Lowercased words, with the curly apostrophe made straight so "don’t" is "don't".
  private static func words(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
      .map(String.init)
  }

  /// Whether a word equals a short entry ("ill") or starts with a longer one ("medic").
  private static func mentions(_ text: String, _ entries: [String]) -> Bool {
    words(text).contains { word in
      entries.contains { $0.count <= 3 ? word == $0 : word.hasPrefix($0) }
    }
  }

  /// "what's" -> "what".
  private static func beforeApostrophe(_ word: String) -> String {
    word.split(separator: "'").first.map(String.init) ?? word
  }

  /// Whether the remark asks if the user minds, where "No, I don't mind." is the yes.
  private static func asksMind(_ remark: String?) -> Bool {
    guard let remark else { return false }
    let all = words(RemarkKind.focus(of: remark))
    return all.indices.contains { index in
      all[index] == "mind" && (index == 0 || !beforeMindAsNoun.contains(all[index - 1]))
    }
  }

  /// Whether the reply names medicine or the people and places that give it.
  private static func namesMedicine(_ all: [String]) -> Bool {
    all.contains { word in
      medicalNames.contains(word) || medicalWords.contains { word.hasPrefix($0) }
    }
  }

  /// Whether the line asks the other person for something, never an odd thing to say.
  private static func asksForHelp(_ first: String, _ second: String) -> Bool {
    if first == "please" { return true }
    if ["can", "could", "will", "would"].contains(first), second == "you" { return true }
    return ["can", "could", "may", "should"].contains(first) && ["i", "we"].contains(second)
  }

  /// Whether the text is about health, by its words or by the topic `FactRanker` gives it.
  private static func touchesHealth(_ text: String) -> Bool {
    mentions(text, healthWords) || FactRanker.topics(text).contains(.health)
  }

  private static func key(_ text: String) -> (content: Set<String>, negated: Bool, asks: Bool) {
    let all = words(text)
    let content = all.filter { !fillers.contains($0) }.map(singular)
    let negated = all.contains { negations.contains($0) || $0.hasSuffix("n't") }
    return (Set(content), negated, text.contains("?"))
  }

  /// "seats" -> "seat", "Emily's" -> "emily".
  private static func singular(_ word: String) -> String {
    if word.hasSuffix("'s") { return String(word.dropLast(2)) }
    let plural = word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss")
    return plural ? String(word.dropLast()) : word
  }

  /// The word before "mind" when it is a noun: "never mind", "change your mind".
  private static let beforeMindAsNoun: Set<String> = [
    "never", "my", "your", "his", "her", "our", "their", "the", "a", "in", "of", "on", "to",
  ]

  /// The word after "no" when no agrees: "No problem.", "No worries."
  private static let agreeingNo: Set<String> = [
    "problem", "worries", "doubt", "question", "trouble",
  ]

  private static let questionStarts: Set<String> = [
    "what", "how", "why", "where", "when", "who", "which", "whose", "do", "does", "did", "is",
    "are", "was", "were", "can", "could", "will", "would", "should", "shall", "have", "has",
    "had", "may", "might", "am",
  ]

  /// Feelings only the user can know.
  private static let ownStates: Set<String> = [
    "tired", "hungry", "thirsty", "sleepy", "cold", "hot", "happy", "sad", "upset", "bored",
  ]

  /// Word starts that make a question medical. "tablet" is left out: it is also this device.
  private static let medicalWords = [
    "medic", "dose", "dosage", "prescri", "doctor", "hospital", "clinic", "therap", "diagnos",
    "symptom", "surger", "treatment", "injection",
  ]

  /// Medical words that count only whole, since a pillow is not a pill.
  private static let medicalNames: Set<String> = ["pill", "pills", "nurse", "nurses"]

  /// Words that make a medical question fit; wide on purpose, as too few drop good questions.
  private static let healthWords = medicalWords + [
    "pill", "nurse", "tablet", "pharmac", "meds", "pain", "hurt", "ache", "sick", "ill",
    "tired", "fatigue", "sleep", "slept", "breath", "swallow", "feel", "health", "appoint",
    "wheelchair", "insurance", "allerg",
  ]

  private static let negations: Set<String> = ["no", "not", "never", "cannot", "nothing", "nope"]

  /// Words that turn up in any reply and so say nothing about what it means.
  private static let fillers: Set<String> = [
    "a", "an", "the", "i", "i'm", "i'll", "i'd", "i've", "me", "my", "we", "you", "your", "it",
    "it's", "that", "that's", "this", "is", "am", "are", "was", "were", "be", "do", "does",
    "did", "will", "would", "can", "could", "should", "have", "has", "had", "to", "of", "at",
    "in", "on", "for", "with", "and", "but", "so", "or", "yes", "yeah", "no", "not", "never",
    "cannot", "can't", "won't", "don't", "didn't", "doesn't", "isn't", "please", "thanks",
    "thank", "just", "very", "really", "too", "there", "here", "want", "need", "like", "let",
    "let's", "us", "now",
  ]
}
