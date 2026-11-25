import Foundation

/// Checks on one reply line after the model has written it, before it becomes a tile.
///
/// A tile can be spoken by a nod, so the YES and NO tiles must hold what their label says,
/// and a slot is worth more than a line that repeats another one. The checks keep a line or
/// drop it: a dropped line leaves its slot to the plain stand-in from
/// `ReplyParser.standIn(for:)`. Wording is changed in three narrow cases only, each seen
/// again and again in device logs: a yes or a no in front of an answer to an open question
/// or a choice (`withoutYesOrNo`), an offer answered as if the user would do it themselves
/// (`acceptingOffer`), and a refusal cut off after "want" (`finishingWant`). When a rule is
/// unsure it keeps the line, since a guard that drops a good reply leaves the user less to
/// say.
///
/// Each check looks only at the line, the remark, the context and the lines before it, so it
/// gives the same answer while the reply is streaming and once it is complete: a tile never
/// appears and then changes or disappears.
public enum ReplyCheck {
  /// The question back for an open question about the user that the model handed straight
  /// back. Measured in 7 of 10 device logs: to "How was your day?" the model's third line was
  /// "How was your day?", which was dropped as an echo and replaced by "Can you tell me
  /// more?", an odd thing to ask back. Asking the same question back is what a person says.
  public static let sameQuestionBack = "What about you?"

  /// The line to show in a slot, or nil when it must not be shown there.
  ///
  /// - Parameters:
  ///   - role: the slot's role; nil for a line with no particular role.
  ///   - remark: what the other person said, when known.
  ///   - context: what came just before the remark and the facts sent with the request (see
  ///     `context(history:pendingPartner:facts:)`); nil turns the medical check off.
  public static func checked(_ text: String, role: SlotRole?, answering remark: String?,
                             context: [String]?) -> String? {
    let all = words(text)
    guard let first = all.first else { return nil }
    let second = all.count > 1 ? all[1] : ""
    let third = all.count > 2 ? all[2] : ""

    // "The user wants tea." and "The user's answer is tea." are the request's own wording,
    // never something to say aloud. The same leak was measured in the fact request ("The user
    // has a brother named Tom.").
    if first == "the", beforeApostrophe(second) == "user" { return nil }

    switch role {
    case .yes:
      // A nod speaks the YES tile, so "No, I forgot it." must never be there. "No problem."
      // to "Can you wait a minute?" agrees, and so does "No, I don't mind." to "Do you mind
      // if I open the window?", where no is the polite yes.
      let saysNo = ["no", "nope", "nah"].contains(first) && !agreeingNo.contains(second)
      if saysNo, !asksMind(remark) { return nil }
      if doesOfferedAction(all, remark: remark) { return "Yes, please." }
    case .no:
      // A shake speaks the NO tile: "Yes, I would love to come." must never be there. To "Do
      // you mind if I open the window?" the refusal is "Yes, I do mind."; the plain "No." in
      // its place would let them open it.
      if ["yes", "yeah", "yep", "yup"].contains(first), !asksMind(remark) { return nil }
      if doesOfferedAction(all, remark: remark) { return "No, thank you." }
      return finishingWant(text, all, remark: remark)
    case .ask:
      // "I want to know more." under the ASK label is a statement. Speech-like questions
      // without the mark ("What time is it") still count.
      let opener = beforeApostrophe(first)
      if !text.contains("?"), !questionStarts.contains(first), !questionStarts.contains(opener) {
        return nil
      }
      // Only the user knows whether they are tired. Measured in 7 of 10 device logs: to "How
      // are you feeling this afternoon? Did you take your medicine?" the third line was "Am I
      // tired?". "Am I late for dinner?" asks something the other person can answer.
      if first == "am", second == "i", ownStates.contains(third) { return nil }
      // The same for what the user did or was: "Did I forget again?" and "Did I sleep well
      // last night?" under "Did you take your medicine?" and "Did you sleep well last
      // night?" (19 tiles in the 360 drafts of 2026-11-25), "Why am I so tired now?". "Did I
      // miss lunch?" is something the other person knows.
      if ["did", "was", "have", "had"].contains(first), second == "i", third != "miss" {
        return nil
      }
      if questionWords.contains(first), second == "am", third == "i" { return nil }
      // A medical question out of nowhere. Measured: "How is the medicine working?" under
      // "What do you want for dinner?", from a history line four remarks earlier. It is
      // kept when the remark, the exchange before it or a fact sent with the request touches
      // health ("Is it time for my medicine?" after "Did you take your medicine?"), and
      // always when it asks for help ("Can you call the nurse?" to "Are you okay?").
      if let context, namesMedicine(all), !asksForHelp(first, second),
         !touchesHealth(([remark ?? ""] + context).joined(separator: " ")) {
        return nil
      }
    case .unsure:
      // "I am unsure, I will check later." to "Are you scared?": in 29 of the 100 yes-or-no
      // drafts of 2026-11-25 the model had the user go and check. The plain stand-in says
      // what the slot is for.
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

  /// "Yes, I want soup." to "What would you like for lunch?" and "Yes, I want the lights
  /// off." to "Do you want the lights off, or a little on?": a yes or a no answers nothing
  /// there, and the on-device model put one in front of most such answers in every live
  /// session on the iPad (2026-11-25). What follows it is the answer. Only an opener set off
  /// by a comma or a full stop counts ("No one called." stays), and a short rest stays as it
  /// was ("No, thanks.").
  static func withoutYesOrNo(_ text: String) -> String {
    let opener = #"^\s*(?i:yes|yeah|yep|yup|no|nope|nah)[,.!]\s+"#
    guard let range = text.range(of: opener, options: .regularExpression) else { return text }
    let rest = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
    guard rest.split(separator: " ").count >= 2 else { return text }
    return rest.prefix(1).uppercased() + rest.dropFirst()
  }

  // MARK: - Offers

  /// The verb of what the other person offers to do: "open" in "Should I open the window a
  /// little?", "call" in "Do you want me to call the nurse?". Nil when nothing is offered.
  static func offeredAction(in remark: String?) -> String? {
    guard let remark else { return nil }
    let all = words(RemarkKind.focus(of: remark))
    for index in all.indices {
      let rest = Array(all[index...])
      if rest.count >= 3, ["should", "shall", "can", "could", "may"].contains(rest[0]),
         rest[1] == "i", index == 0 || !["what", "how", "where", "when", "who", "why"]
         .contains(all[index - 1]) {
        return rest[2]
      }
      if rest.count >= 4, ["want", "like", "need"].contains(rest[0]), rest[1] == "me",
         rest[2] == "to" {
        return rest[3]
      }
    }
    return nil
  }

  /// True when the reply has the user do what the other person offered: "Yes, I will open
  /// it." and "No, I will not open it." to "Should I open the window a little?" (every one
  /// of ten drafts on 2026-11-25, and once in a live session). The user is being asked, not
  /// doing it, so the yes is "Yes, please." and the no is "No, thank you."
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
          // "Yes, I want to stay." to "Do you want me to stay a bit longer?".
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

  /// "I should call Emily now." to "Should I call Emily now or after dinner?" asks for it
  /// instead: "Call Emily now, please." Only a sentence that opens that way is turned
  /// round; nil for anything else.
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

  /// "No, I do not want." to "Do you want to come to dinner with us on Friday?" stops one
  /// word short (11 tiles on 2026-11-25): the length the request asks for cuts it there.
  /// Where the question was "want to …", the word is put back.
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

  /// True when two replies say the same thing in nearly the same words, so the second one
  /// wastes a slot. Measured: "No, I cannot come." and "No, I will not come." in one
  /// draft. The comparison is on the content words, on whether each reply is negative and on
  /// whether it asks: "I cannot join dinner." and "I cannot attend dinner." differ, and so
  /// do "Yes, I want front seats." and "No, I don't need front seats.", and "Can we go in
  /// the morning?" and "We can go in the morning." A reply with no content word ("No, thank
  /// you.") is never a duplicate.
  ///
  /// Words are compared whole, apart from a final "s" ("seats" and "seat"). Cutting them to
  /// their first letters, as the hint and fact matching do, would make "I need rest." and "I
  /// need the restroom." one reply, and here a wrong match costs the user a tile.
  public static func isNearDuplicate(_ first: String, _ second: String) -> Bool {
    let one = key(first)
    let two = key(second)
    return !one.content.isEmpty && one.content == two.content && one.negated == two.negated
      && one.asks == two.asks
  }

  /// True when the remark is an open question about the user that they can hand back with
  /// "What about you?": "How was your day?", "What did you have for lunch?". Not for a
  /// yes-or-no question ("Did you take your medicine?"), a "why" or "who" question, or one
  /// that already asks it back ("And what about you?").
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

  /// What a reply may draw on besides the remark itself: the exchange just before it (from
  /// the previous remark or photo to the end) and the facts sent with the request. Earlier
  /// turns are left out, so a medicine question four remarks back does not count for "What
  /// do you want for dinner?".
  ///
  /// - Parameters:
  ///   - history: the committed turns, oldest first.
  ///   - pendingPartner: what the other person is still saying; when nil, the last partner
  ///     turn in `history` is the remark being answered and is not part of the context.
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

  /// True when a word equals a short entry ("ill") or starts with a longer one ("medic" in
  /// "medicine").
  private static func mentions(_ text: String, _ entries: [String]) -> Bool {
    words(text).contains { word in
      entries.contains { $0.count <= 3 ? word == $0 : word.hasPrefix($0) }
    }
  }

  /// "what's" -> "what".
  private static func beforeApostrophe(_ word: String) -> String {
    word.split(separator: "'").first.map(String.init) ?? word
  }

  /// True when the remark asks whether the user minds. Then yes and no change places: "No,
  /// I don't mind." agrees and "Yes, I do mind." refuses. Only the question itself counts,
  /// and only "mind" as what is asked: after "Never mind. Did you take your medicine?" or
  /// "Did you change your mind?" a yes is still a yes.
  private static func asksMind(_ remark: String?) -> Bool {
    guard let remark else { return false }
    let all = words(RemarkKind.focus(of: remark))
    return all.indices.contains { index in
      all[index] == "mind" && (index == 0 || !beforeMindAsNoun.contains(all[index - 1]))
    }
  }

  /// True when the reply names medicine or the people and places that give it. A pillow is
  /// not a pill and a nursery has no nurse, so those two count as whole words only.
  private static func namesMedicine(_ all: [String]) -> Bool {
    all.contains { word in
      medicalNames.contains(word) || medicalWords.contains { word.hasPrefix($0) }
    }
  }

  /// True for a request to the other person: "Can you call the nurse?", "Could I have my
  /// pills?", "Should we call the doctor?". Asking for help is never an odd thing to say.
  private static func asksForHelp(_ first: String, _ second: String) -> Bool {
    if first == "please" { return true }
    if ["can", "could", "will", "would"].contains(first), second == "you" { return true }
    return ["can", "could", "may", "should"].contains(first) && ["i", "we"].contains(second)
  }

  /// True when the text is about health in any way. `FactRanker` decides which facts go into
  /// a request by the same topic, so a fact it sent as a health fact counts here even when
  /// only its dosing says so ("Takes riluzole twice a day.").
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

  /// The word before "mind" when nobody is asked whether they mind: "never mind", "change
  /// your mind", "keep in mind".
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

  /// What a medical question names, as the start of a word ("medic" in "medicine"). "tablet"
  /// is left out: it is also the device this app runs on ("Where is my tablet?").
  private static let medicalWords = [
    "medic", "dose", "dosage", "prescri", "doctor", "hospital", "clinic", "therap", "diagnos",
    "symptom", "surger", "treatment", "injection",
  ]

  /// Medical words that count only as the whole word.
  private static let medicalNames: Set<String> = ["pill", "pills", "nurse", "nurses"]

  /// Anything that makes a medical question fit: the medical words themselves and how the
  /// user feels ("I'm so tired today"). A wide list is the safe side here: one word too many
  /// keeps a question, one too few drops a good one.
  private static let healthWords = medicalWords + [
    "pill", "nurse", "tablet", "pharmac", "meds", "pain", "hurt", "ache", "sick", "ill",
    "tired", "fatigue", "sleep", "slept", "breath", "swallow", "feel", "health", "appoint",
    "wheelchair", "insurance",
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
