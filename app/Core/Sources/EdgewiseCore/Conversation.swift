import Foundation

/// Where a remembered fact is allowed to go.
public enum PrivacyTier: String, Codable, Sendable {
  /// Only ever placed in prompts that run on this device.
  case deviceOnly
  /// May be included when a request falls back to the cloud model.
  case shareable
}

public struct MemoryFact: Identifiable, Codable, Equatable, Sendable {
  public var id = UUID()
  public var text: String
  public var tier: PrivacyTier
  public var createdAt = Date()

  public init(text: String, tier: PrivacyTier) {
    self.text = text
    self.tier = tier
  }
}

public struct Turn: Identifiable, Equatable, Sendable {
  public enum Speaker: Sendable {
    /// Something the other person said.
    case partner
    /// Something the user said through the app.
    case user
    /// A one-sentence description of a photo the user took to talk about.
    case scene
  }

  public let id = UUID()
  public let speaker: Speaker
  public let text: String
  /// True for something the user said that may carry what is kept on the device: a reply
  /// drafted with a device-only fact in view ("Yes, I took my riluzole this morning."), a
  /// sentence the user typed (facts learned from it start device-only), or one of their own
  /// earlier sentences. Such a line is never put in a request that may reach the cloud.
  public let staysOnDevice: Bool

  public init(speaker: Speaker, text: String, staysOnDevice: Bool = false) {
    self.speaker = speaker
    self.text = text
    self.staysOnDevice = staysOnDevice
  }
}

// MARK: - What each tile is for

/// What a tile's reply does in the conversation. Shown as a small label and a colour, so the
/// user can find the kind of reply they want without reading all four.
public enum SlotRole: String, Sendable {
  case yes, no
  case first, second
  case answer
  case react, feel
  case ask
  case unsure, neither, next, comment
  /// A reply the user gave before to a remark like this one, shown without asking a model.
  case usual
  /// A reply built on a word or two the user typed (see `HintExpansion`).
  case hinted

  public var title: String {
    switch self {
    case .usual: "LAST TIME"
    case .hinted: "YOUR IDEA"
    case .yes: "YES"
    case .no: "NO"
    case .first: "FIRST ONE"
    case .second: "SECOND ONE"
    case .answer: "ANSWER"
    case .react: "REPLY"
    case .feel: "HOW I FEEL"
    case .ask: "ASK"
    case .unsure: "NOT SURE"
    case .neither: "SOMETHING ELSE"
    case .next: "WHAT NEXT"
    case .comment: "COMMENT"
    }
  }

  public var symbol: String {
    switch self {
    case .usual: "clock.arrow.circlepath"
    case .hinted: "lightbulb.fill"
    case .yes: "hand.thumbsup.fill"
    case .no: "hand.thumbsdown.fill"
    case .first: "1.circle.fill"
    case .second: "2.circle.fill"
    case .answer: "text.bubble.fill"
    case .react: "heart.fill"
    case .feel: "face.smiling"
    case .ask: "questionmark.bubble.fill"
    case .unsure: "ellipsis.bubble.fill"
    case .neither: "arrow.triangle.branch"
    case .next: "arrow.right.circle.fill"
    case .comment: "text.bubble.fill"
    }
  }
}

/// The kind of thing the other person just said. A fixed yes / no / ask / other split forced
/// odd replies onto open questions and news (a "No" tile for "I got the job!"), so the four
/// slots change what they hold with the kind of remark. The third slot is always a question
/// back and the fourth is always the way out, so those positions can still be learned.
public enum RemarkKind: String, Sendable {
  case yesNo, choice, open, statement, scene

  /// The role of each of the four slots, top-left to bottom-right.
  public var roles: [SlotRole] {
    switch self {
    case .yesNo: [.yes, .no, .ask, .unsure]
    case .choice: [.first, .second, .ask, .neither]
    case .open: [.answer, .answer, .ask, .unsure]
    case .statement: [.react, .feel, .ask, .next]
    case .scene: [.comment, .comment, .ask, .neither]
    }
  }

  /// What the model is asked to put in each numbered line. The numbering is the same every
  /// turn; only the meanings change. Measured on the on-device model: changing the labels
  /// from turn to turn broke its formatting, changing only the meanings did not.
  public var slotMeanings: String {
    switch self {
    case .yesNo:
      "1 says yes, 2 says no, 3 asks a new question about it, 4 is unsure or says later."
    case .choice:
      "1 picks the first option, 2 picks the second option, 3 asks a new question about it, 4 wants something else."
    case .open:
      "1 and 2 are two different short answers, 3 asks a new question back, 4 does not know."
    case .statement:
      "1 reacts to what they said, 2 says how the user feels about it, 3 asks a question about it, 4 proposes a next step."
    case .scene:
      "1 and 2 are two different comments on what the user sees, 3 asks a question about it, 4 asks for something else."
    }
  }

  /// A second wording of the same slots, to be measured against `slotMeanings` on the device
  /// (`tools/device.sh evaluate 3 -trialwording`, then `compare`); whichever loses is
  /// removed. It differs in the third line, and in the second for a statement. In the 360
  /// drafts of 2026-11-25 "asks a new question about it" gave "What does tea taste like?"
  /// to "Tea or coffee?" and "Did I forget again?" to "Did you take your medicine?", and
  /// "says how the user feels about it" gave "I feel heard, I think."
  public var trialSlotMeanings: String {
    switch self {
    case .yesNo:
      "1 says yes, 2 says no, 3 asks the other person a short question about it, 4 is unsure or says later."
    case .choice:
      "1 picks the first option, 2 picks the second option, 3 asks which one the other person would pick, 4 wants something else."
    case .open:
      "1 and 2 are two different short answers, 3 asks the other person the same thing, 4 does not know."
    case .statement:
      "1 reacts to what they said, 2 adds a short comment of the user's own, 3 asks the other person a question about it, 4 proposes a next step."
    case .scene:
      slotMeanings
    }
  }

  /// Decides the kind from the wording alone. Rules rather than a model call: it is instant,
  /// it never fails, and the small on-device model was unreliable at branching by itself.
  ///
  /// On a yes-or-no question a nod speaks the YES tile, so a remark is read as yes or no only
  /// when a plain yes or no answers it: "Do you want some tea?" is, "How about you?" is not.
  public static func classify(_ remark: String) -> RemarkKind {
    // What the remark asks last is what needs answering ("Emily called. Do you want …?").
    guard let target = asking(in: split(plain(remark))) else { return .statement }
    let all = words(target)
    let padded = " " + all.joined(separator: " ") + " "
    if padded.contains(" or "), !notChoices.contains(where: { padded.contains(" \($0) ") }) {
      return .choice
    }
    if asksForYesOrNo.contains(stripped(all).joined(separator: " ")) { return .yesNo }
    // "I wonder what you'd like for dinner." asks for an answer; "I was wondering if you'd
    // like to go outside." is answered yes or no. The word alone decides nothing: "What are
    // you wondering about?" is read by its clauses like any other question.
    if wondersAboutWh(padded) { return .open }
    if wondersIf(padded) { return .yesNo }
    // The last clause that says what it asks decides: "What do you think, should we go?" asks
    // "should we go"; in "What do you want for dinner, Sam?" the name says nothing.
    let parts = clauses(of: target)
    for (index, clause) in parts.enumerated().reversed() {
      if let kind = clauseKind(clause, isFirst: index == 0) { return kind }
    }
    // Nothing in it says what kind of question it is, and most such questions are offers
    // that a yes or a no answers ("More tea?", "Tickets near the front?", "Feeling better?").
    // One that only names something of the user's asks for it: "Your pain, on a scale of
    // one to ten?" and "Your date of birth?" got YES and NO tiles, which a nod would have
    // answered (review, 2026-11-25). "Your daughter is coming?" has a verb and is yes or no.
    let plainWords = stripped(all)
    if plainWords.first == "your", !plainWords.contains(where: auxiliaries.contains) {
      return .open
    }
    return .yesNo
  }

  /// The part of a remark a reply has to answer: the last sentence that asks something, or
  /// its last sentence when it asks nothing ("Emily called. Do you want to come?" -> "Do you
  /// want to come?"). A request counts as asking: "Tell me about your day. I want to hear
  /// everything." -> "Tell me about your day."
  ///
  /// Quoted in the line that ends every request. Measured on the on-device model: after a
  /// question the user left unanswered (tea or coffee), the next one ("Should I open the
  /// window a little?") got "Yes, I need more tea." The small model attends most to the
  /// last line, so naming the remark there keeps the replies on it.
  public static func focus(of remark: String) -> String {
    let sentences = split(remark, keepingCase: true)
    let chosen = asking(in: sentences) ?? sentences.last
      ?? remark.trimmingCharacters(in: .whitespacesAndNewlines)
    // A very long sentence keeps its end, where the question usually is.
    let words = chosen.split(separator: " ")
    return words.count > 30 ? words.suffix(30).joined(separator: " ") : chosen
  }

  /// Splits into sentences, keeping the question mark so "How are you? Did you eat?" gives
  /// two questions rather than one.
  private static func split(_ text: String, keepingCase: Bool = false) -> [String] {
    var sentences: [String] = []
    var current = ""
    for character in text {
      if ".!?\n".contains(character) {
        if character == "?" || (keepingCase && character != "\n") { current.append(character) }
        let trimmed = current.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, trimmed != "?", trimmed.count > 1 || !".!".contains(trimmed) {
          sentences.append(trimmed)
        }
        current = ""
      } else {
        current.append(character)
      }
    }
    let rest = current.trimmingCharacters(in: .whitespaces)
    if !rest.isEmpty { sentences.append(rest) }
    return sentences
  }

  /// True when the words that carried `base` on left what is asked as it was: "Did you sleep
  /// well last night? I hope you did." still asks about last night, so the replies on screen
  /// for `base` stay. "Do you want the lights off? Or a little on?" and "Hi. Did you sleep
  /// well?" ask something else than their first half did.
  public static func asksTheSame(_ carriedOn: String, as base: String) -> Bool {
    func key(_ text: String) -> String {
      focus(of: text).lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
    }
    // "Do you want the window open? Actually, never mind." takes the question back: the
    // replies to it must not stay on offer.
    let added = Set(words(plain(String(carriedOn.dropFirst(base.count)))))
    guard added.isDisjoint(with: takesBack) else { return false }
    return classify(carriedOn) == classify(base) && key(carriedOn) == key(base)
  }

  /// Words that change or withdraw what was just asked.
  private static let takesBack: Set<String> = [
    "never", "not", "no", "don't", "instead", "actually", "forget", "wait", "sorry", "rather",
  ]

  /// True when only sounds were heard, no words: "Oh.", "Hmm.", "Mm-hm." Live listening
  /// picks these up from the room and from the person using the app (seen on the iPad: "Oh."
  /// right after the app had spoken). There is nothing in them to answer, and drafting for
  /// them would take away the replies on screen.
  public static func isOnlySounds(_ remark: String) -> Bool {
    let all = words(plain(remark).replacingOccurrences(of: "-", with: ""))
    return !all.isEmpty && all.allSatisfy { sounds.contains($0) }
  }

  private static let sounds: Set<String> = [
    "oh", "ooh", "ah", "ahh", "aah", "aha", "hmm", "hm", "mm", "mmm", "mhm", "mmhm", "uh",
    "uhh", "um", "umm", "er", "erm", "huh", "uhhuh", "eh", "ha", "hah", "whoa", "ow",
  ]

  // MARK: Reading the words

  /// Lower case with straight apostrophes, so "When’s dinner?" reads like "when's dinner?".
  private static func plain(_ text: String) -> String {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
  }

  private static func words(_ text: String) -> [String] {
    text.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
  }

  /// The words without those a speaker puts in front of what they ask ("So", "Well,",
  /// "Okay,", "Honey,"), which do not change what is asked. Found by running the old rules,
  /// which read only the very first word: "So what did the doctor say?" was read as yes or no.
  private static func stripped(_ words: [String]) -> [String] {
    var remaining = words[...]
    while let first = remaining.first {
      if markers.contains(first) {
        remaining = remaining.dropFirst()
      } else if first == "all", remaining.dropFirst().first == "right" {
        remaining = remaining.dropFirst(2)
      } else {
        break
      }
    }
    return Array(remaining)
  }

  /// A word that opens an open question. A contraction counts by the part before its
  /// apostrophe, so "When's dinner?" opens one just as "When is dinner?" does.
  private static func isOpener(_ word: String) -> Bool {
    openers.contains(beforeApostrophe(word))
  }

  private static func beforeApostrophe(_ word: String) -> String {
    String(word.prefix { $0 != "'" })
  }

  /// The words after the first place `phrase` occurs in `w`, or nil when it does not occur.
  private static func rest(after phrase: String, in w: [String]) -> ArraySlice<String>? {
    let parts = phrase.split(separator: " ").map(String.init)
    guard parts.count <= w.count else { return nil }
    for start in 0 ... w.count - parts.count
      where w[start ..< start + parts.count].elementsEqual(parts) {
      return w[(start + parts.count)...]
    }
    return nil
  }

  /// The words after `phrase` when `w` starts with it, or nil when it does not.
  private static func rest(afterLeading phrase: String, in w: [String]) -> ArraySlice<String>? {
    let parts = phrase.split(separator: " ").map(String.init)
    return w.starts(with: parts) ? w[parts.count...] : nil
  }

  // MARK: Does it ask something

  /// The sentence that has to be answered: the last one that asks something, or nil when
  /// none does. "Tell me the truth." only presses for an answer to the question before it
  /// ("Did you take your medicine? Tell me the truth."), so there that question is the one;
  /// read as a request of its own it took the YES tile away from a yes-or-no question.
  private static func asking(in sentences: [String]) -> String? {
    let asking = sentences.filter { asksSomething(plain($0)) }
    guard let last = asking.last else { return nil }
    // "Do you want the lights off? Or a little on?" is one question asked in two breaths
    // (heard that way on the iPad). The second half alone names only one of the options.
    if words(plain(last)).first == "or", let index = sentences.lastIndex(of: last), index > 0 {
      return sentences[index - 1] + " " + last
    }
    // "Tell me the truth, please." presses too; "Tell me the truth about Emily." asks.
    let presses = rest(afterLeading: "tell me the truth", in: stripped(words(plain(last))))
      .map { stripped(Array($0)).isEmpty } ?? false
    if presses, asking.count > 1 { return asking[asking.count - 2] }
    // "How do you feel? Like, honestly?" and "Did you eat? Really?" press the question
    // before them; a word or two with nothing that opens a question asks nothing new.
    let tag = stripped(words(plain(last)))
    if asking.count > 1, tag.count <= 2,
       !tag.contains(where: { isOpener($0) || auxiliaries.contains($0) }) {
      return asking[asking.count - 2]
    }
    return last
  }

  /// True when the sentence asks for an answer: a question, or a request that is not worded
  /// as one ("Tell me about your day.").
  private static func asksSomething(_ sentence: String) -> Bool {
    isQuestion(sentence) || isRequest(stripped(words(sentence)))
  }

  /// True for a request that asks for an answer although it is not a question: "Tell me
  /// about your day.", "Let me know what you think." Instructions ask for none: "Tell me if
  /// it hurts.", "Let me know when you're ready."
  private static func isRequest(_ w: [String]) -> Bool {
    if let next = rest(afterLeading: "tell me", in: w)?.first {
      return toldAbout.contains(next)
    }
    if let next = rest(afterLeading: "let me know", in: w)?.first {
      return wh.contains(next) && next != "when"
    }
    if let next = rest(afterLeading: "remind me", in: w)?.first { return wh.contains(next) }
    return rest(afterLeading: "talk to me about", in: w) != nil
  }

  /// True when the sentence is a question. Speech recognition sometimes leaves the question
  /// mark out, so the wording is read as well: "did you sleep okay", "want some water", "it's
  /// cold in here, isn't it".
  private static func isQuestion(_ sentence: String) -> Bool {
    if sentence.contains("?") { return true }
    let raw = words(sentence)
    let w = stripped(raw)
    guard let first = w.first, !echoes(raw) else { return false }
    let second = w.count > 1 ? w[1] : ""
    // The leading word taken off last, if any: "no" in "No need for that."
    let taken = w.count < raw.count ? raw[raw.count - w.count - 1] : ""
    let asksSubject = subjects.contains(second) && agrees(first, with: second)
    if w.count == raw.count {
      if isOpener(first) { return true }
      if auxiliaries.contains(first), asksSubject || !subjectDroppers.contains(first) {
        return true
      }
    } else {
      // A leading word was taken off. What follows one often carries on an answer or a story
      // ("Yes, when Emily gets here.", "Sure, why not.", "No, what I mean is we should go."),
      // and read as open questions those lost their REPLY tiles. So an opener asks only when
      // it is contracted or goes on like a question: "Um, when's dinner", "So what did the
      // doctor say", "Okay how about some tea". After "look" and "listen" a contracted one
      // says what to look at: "Look who's here!"
      let goesOn = auxiliaries.contains(second) || afterOpener.contains(second)
      if isOpener(first), goesOn || (first.contains("'") && !pointers.contains(taken)) {
        return true
      }
      // An auxiliary asks only before a subject: "So do you want tea", not "Now is the
      // time." or "Please do it."
      if auxiliaries.contains(first), asksSubject { return true }
    }
    if isElliptical(w, afterNo: taken == "no") { return true }
    if isTagQuestion(sentence, w, raw: raw) { return true }
    let padded = " " + w.joined(separator: " ") + " "
    return wondersIf(padded) || wondersAboutWh(padded)
  }

  /// False for an auxiliary and a subject no question is made of. "Do it" and "have it" tell
  /// someone to ("Please do it.", "Go on, do it."); asking about "it" takes "does" or "has".
  private static func agrees(_ auxiliary: String, with subject: String) -> Bool {
    let third = ["he", "she", "it"].contains(subject)
    switch auxiliary.hasSuffix("n't") ? String(auxiliary.dropLast(3)) : auxiliary {
    case "do", "have", "are", "were": return !third
    case "does", "has", "is": return third
    case "was": return third || subject == "i"
    case "am": return subject == "i"
    default: return true
    }
  }

  /// True for agreeing with what was said: "So do I.", "Yeah, so am I.", "Emily loves it, and
  /// so do I." It ends in an auxiliary and a subject but asks nothing; without this check the
  /// leading-word rule read "Yeah, so do I." as "do I", a question.
  private static func echoes(_ raw: [String]) -> Bool {
    guard raw.count >= 3, let lead = raw.first, !isOpener(lead), !auxiliaries.contains(lead)
    else { return false }
    let end = Array(raw.suffix(3))
    return echoWords.contains(end[0]) && auxiliaries.contains(end[1])
      && subjects.contains(end[2])
  }

  /// Short questions that open with neither an opener nor an auxiliary, as people say them:
  /// "Want some water", "You okay", "Need anything", "Any pain today", "Anything else".
  /// "Need to go now." and "You need to take your medicine now." are not questions, and
  /// neither is what "no" was taken off in front of: "No need for that." refuses.
  private static func isElliptical(_ w: [String], afterNo: Bool) -> Bool {
    let second = w.count > 1 ? w[1] : ""
    switch w.first ?? "" {
    case "want", "wanna": return true
    case "feeling": return !afterNo
    case "need": return !afterNo && !second.isEmpty && second != "to"
    case "anything": return second == "else"
    case "any": return anyTopics.contains(second)
    case "you":
      guard w.count <= 6 else { return false }
      let third = w.count > 2 ? beforeApostrophe(w[2]) : ""
      // "You sure about that" asks; "You sure look nice today." is a remark.
      if second == "sure" {
        return third.isEmpty || afterSure.contains(third) || subjects.contains(third)
      }
      if second == "need" { return !third.isEmpty && third != "to" }
      return youStates.contains(second)
    default: return false
    }
  }

  /// A tag question without its mark: "It's cold in here, isn't it", "You took your
  /// medicine, didn't you". "Emily asked how are you" reports a question and asks none.
  ///
  /// Many remarks end in an auxiliary and a subject by chance. Read as tags, "I did it!",
  /// "Let's do it." and "This is it." all became yes-or-no questions, so the ending counts
  /// only when one of these holds:
  /// - the auxiliary is negative: "You like fish don't you";
  /// - it repeats the subject the sentence opens with: "You're coming are you";
  /// - it stands by itself after a comma: "Emily isn't coming, is she", "Sit down, will you".
  private static func isTagQuestion(_ sentence: String, _ w: [String], raw: [String]) -> Bool {
    guard w.count >= 3, let lead = raw.first, !echoWords.contains(lead) else { return false }
    let n = w.count
    let auxiliary = w[n - 2], subject = w[n - 1]
    guard auxiliaries.contains(auxiliary), subjects.contains(subject),
          agrees(auxiliary, with: subject), !isOpener(w[n - 3]) else { return false }
    if auxiliary.hasSuffix("n't") { return true }
    if n >= 4, beforeApostrophe(w[0]) == subject { return true }
    return clauses(of: sentence).last == [auxiliary, subject]
  }

  /// True when "wonder" or "wondering" is followed by a wh word: "I wonder what you'd like."
  private static func wondersAboutWh(_ padded: String) -> Bool {
    wh.contains { padded.contains(" wonder \($0) ") || padded.contains(" wondering \($0) ") }
  }

  /// True for "I wonder if ..." and "I was wondering whether ...".
  private static func wondersIf(_ padded: String) -> Bool {
    ["wonder if", "wondering if", "wonder whether", "wondering whether"]
      .contains { padded.contains(" \($0) ") }
  }

  // MARK: What a question asks for

  /// The parts of a sentence between commas, semicolons, colons and dashes, each without its
  /// leading words, empty ones left out: "Okay, where do you want to sit?" has one clause,
  /// "where do you want to sit".
  private static func clauses(of sentence: String) -> [[String]] {
    sentence.replacingOccurrences(of: " - ", with: " — ")
      .split(whereSeparator: { ",;:—–".contains($0) })
      .map { stripped(words(String($0))) }
      .filter { !$0.isEmpty }
  }

  /// What one clause asks for, or nil when it does not say ("Sam", "the red").
  /// `isFirst` is true for the clause the sentence opens with.
  private static func clauseKind(_ w: [String], isFirst: Bool) -> RemarkKind? {
    guard let first = w.first else { return nil }
    let second = w.count > 1 ? w[1] : ""
    // The same question handed back ("I'm fine. How about you?") is answered, not accepted.
    // Found by running the old rules: "How about you?" was read as yes or no.
    if handedBack.contains(w.joined(separator: " ")) { return .open }
    if isRequest(w) { return .open }
    // Suggestions worded as questions are accepted or declined: "How about some tea?", "Why
    // don't we go out?", "Why not stay here tonight?". "Why don't you" suggests only before
    // an action ("Why don't you come with us?"); "Why don't you like fish?" asks why.
    if ["how about", "what about", "why don't we", "what if we"]
      .contains(where: { rest(afterLeading: $0, in: w) != nil }) {
      return .yesNo
    }
    if rest(afterLeading: "why not", in: w)?.isEmpty == false { return .yesNo }
    if let verb = rest(afterLeading: "why don't you", in: w)?.first,
       suggestedActions.contains(verb) {
      return .yesNo
    }
    if isOpener(first) { return openerKind(w, isFirst: isFirst) }
    if auxiliaries.contains(first) { return auxiliaryKind(w) }
    if let next = rest(afterLeading: "any idea", in: w)?.first, wh.contains(next) {
      return .open
    }
    // A name or another word in front, with no comma: "Sam how are you feeling?", "Mom
    // where's my phone?". "That's what's wrong?" checks a statement.
    if isFirst, w.count >= 3, !plainStarts.contains(beforeApostrophe(first)),
       isOpener(second), second.contains("'") || auxiliaries.contains(w[2]) {
      return .open
    }
    return nil
  }

  /// A clause that opens with an opener asks for an open answer ("When did you take it?"),
  /// unless a subject follows a plain opener. Then the clause is part of a sentence ("Is it
  /// okay, what I said?") or a side clause in front of the question ("When you get home can
  /// you call me?"). The question after a side clause can be an open one as well: "When you
  /// were little where did you live?"
  private static func openerKind(_ w: [String], isFirst: Bool) -> RemarkKind? {
    let first = w[0]
    let embedded = !first.contains("'") && w.count > 1 && embeddedSubjects.contains(w[1])
    if !isFirst, embedded { return nil }
    if isFirst, first == "when", embedded {
      // Where an auxiliary and a subject start the question itself, and what stands before.
      let starts = w.indices.dropFirst(2).filter {
        $0 + 1 < w.count && auxiliaries.contains(w[$0]) && subjects.contains(w[$0 + 1])
      }
      if !starts.isEmpty, !starts.contains(where: { isOpener(w[$0 - 1]) }) { return .yesNo }
    }
    return .open
  }

  /// A clause that opens with an auxiliary is answered yes or no, except:
  /// - "Do you mind if I open the window?": a bare yes could mean "I mind" or "go ahead", so
  ///   no tile is tied to the nod.
  /// - "Can you tell me what you ate?", "Do you know where the remote is?": the answer is the
  ///   thing asked for. "Can you tell me if it hurts?", "Do you know what I mean?" and "Do
  ///   you remember when we went to the lake?" are still answered yes or no, and so is
  ///   "Didn't you tell me you liked fish?", which asks whether something was said.
  private static func auxiliaryKind(_ w: [String]) -> RemarkKind {
    let padded = " " + w.joined(separator: " ") + " "
    if padded.contains(" you mind ") || padded.contains(" mind if ") { return .open }
    if w[0] != "did", w[0] != "didn't", let next = rest(after: "tell me", in: w)?.first,
       !["if", "whether", "that", "when"].contains(next) {
      return .open
    }
    for verb in ["know", "remember", "recall"] {
      guard let tail = rest(after: "you \(verb)", in: w), let next = tail.first,
            wh.contains(next) else { continue }
      if verb != "know", next == "when" { continue }
      if next == "what", let after = tail.dropFirst().first, after == "i" || after == "i'm" {
        continue
      }
      return .open
    }
    if let next = rest(after: "any idea", in: w)?.first, wh.contains(next) { return .open }
    return .yesNo
  }

  // MARK: Word lists

  private static let openers: Set<String> = [
    "what", "how", "why", "where", "when", "who", "which", "whose", "whom",
  ]

  private static let auxiliaries: Set<String> = [
    "do", "does", "did", "is", "are", "was", "were", "can", "could", "will", "would",
    "should", "shall", "have", "has", "had", "may", "might", "am", "must", "isn't", "aren't",
    "don't", "doesn't", "didn't", "won't", "wouldn't", "can't", "couldn't", "wasn't",
    "weren't", "hasn't", "haven't", "hadn't", "shouldn't",
  ]

  /// Auxiliaries that as often open a remark whose subject was left out ("Must be nice.",
  /// "Haven't seen her.", "Shouldn't be long."). Without a question mark they open a question
  /// only before a subject: "haven't you eaten", "must we go now". The other auxiliaries open
  /// one whatever follows, because a name can: "did Emily call".
  private static let subjectDroppers: Set<String> = [
    "must", "wasn't", "weren't", "hasn't", "haven't", "hadn't", "shouldn't",
  ]

  /// Words a speaker puts in front of what they say. "All right" is taken off as a pair.
  private static let markers: Set<String> = [
    "so", "well", "and", "but", "okay", "ok", "oh", "now", "then", "alright", "right", "hey",
    "um", "uh", "hmm", "anyway", "also", "listen", "look", "please", "yes", "yeah", "no",
    "sure", "honey", "dear", "sweetie",
  ]

  /// Leading words that are a verb when an opener follows straight after: "Look who's here!"
  private static let pointers: Set<String> = ["look", "listen"]

  /// Besides an auxiliary, what makes an opener after a leading word go on like a question:
  /// "So what time is it", "And how many pills did you take", "Okay how about some tea".
  private static let afterOpener: Set<String> = [
    "about", "time", "many", "much", "long", "often", "else", "come",
  ]

  private static let subjects: Set<String> = ["i", "you", "we", "they", "he", "she", "it"]

  /// Straight after a plain opener these make it part of a sentence, not a question: "what I
  /// mean", "when you get home", "what the doctor said".
  private static let embeddedSubjects = subjects.union(["the", "my", "your"])

  private static let wh: Set<String> = ["what", "where", "who", "why", "how", "which", "when"]

  /// "So do I.", "Neither have we.", "As do I."
  private static let echoWords: Set<String> = ["so", "neither", "nor", "as"]

  /// "Do you want a snack or anything?" offers no choice between two things.
  private static let notChoices = ["or not", "or something", "or anything", "or what", "or so"]

  /// Asks for a yes or no to what came before: "Let's go out. How does that sound?"
  private static let asksForYesOrNo: Set<String> = [
    "what do you say", "what do you say to that", "how does that sound", "how's that sound",
    "how would that be",
  ]

  /// The question handed back: "How about you?", "And you?".
  private static let handedBack: Set<String> = [
    "how about you", "what about you", "you", "yourself", "how about yourself",
    "what about yourself", "yours", "how about yours", "what about yours",
  ]

  /// What follows "Tell me" when an answer is asked for: "Tell me about your day."
  private static let toldAbout: Set<String> = [
    "what", "where", "who", "why", "how", "which", "about", "more", "your", "the", "a", "an",
  ]

  /// "You okay", "You hungry", "You want tea".
  private static let youStates: Set<String> = [
    "okay", "ok", "alright", "good", "ready", "hungry", "thirsty", "tired", "cold", "hot",
    "warm", "comfortable", "sure", "coming", "awake", "done", "finished", "want", "wanna",
  ]

  /// What follows "You sure" in a question, besides a subject: "You sure about that".
  private static let afterSure: Set<String> = ["about", "of", "that", "this"]

  /// "Any pain today", "Any news".
  private static let anyTopics: Set<String> = [
    "pain", "better", "questions", "luck", "news", "idea",
  ]

  /// Actions that make "Why don't you ..." a suggestion: "Why don't you come with us?"
  private static let suggestedActions: Set<String> = [
    "come", "go", "try", "take", "sit", "lie", "rest", "join", "stay", "call", "ask", "let",
    "give", "put", "use", "wait", "get", "pick", "choose", "start", "tell", "show",
  ]

  /// Words a statement opens with, so an opener after them is not a question after a name.
  private static let plainStarts: Set<String> = [
    "i", "you", "we", "they", "he", "she", "it", "that", "this", "there",
  ]
}

/// The kinds the user can ask four more of, from the More screen.
public enum Direction: String, CaseIterable, Identifiable, Sendable {
  case yes, no, askBack, somethingElse

  public var id: String { rawValue }

  public var symbol: String { role.symbol }

  /// The role given to the four replies that come back.
  public var role: SlotRole {
    switch self {
    case .yes: .yes
    case .no: .no
    case .askBack: .ask
    case .somethingElse: .neither
    }
  }

  /// How the kind is described to the model.
  public var kind: String {
    switch self {
    case .yes: "replies that agree or say yes"
    case .no: "replies that decline or say no"
    case .askBack: "questions to ask the other person"
    case .somethingElse: "replies that change the subject"
    }
  }
}

/// One reply tile.
public struct Reply: Identifiable, Equatable, Sendable {
  public let id = UUID()
  public let text: String
  /// Nil for replies with no particular role: starters, photo replies, saved phrases.
  public let role: SlotRole?
  /// The slot (0 to 3) this reply belongs in, so a missing line leaves its own slot empty
  /// instead of shifting the others. Nil means "in order".
  public let slot: Int?

  public init(text: String, role: SlotRole? = nil, slot: Int? = nil) {
    self.text = text
    self.role = role
    self.slot = slot
  }

  public static func == (lhs: Reply, rhs: Reply) -> Bool {
    lhs.text == rhs.text && lhs.role == rhs.role && lhs.slot == rhs.slot
  }
}
