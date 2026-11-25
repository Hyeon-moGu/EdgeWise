import Foundation

/// Turns the text a model wrote into facts worth remembering, and rejects the ones it made up.
///
/// A false fact costs far more than a lost one: it is later put in the user's mouth. So a fact
/// is kept only when the user said it (their own words, or a plain yes to a question about
/// them), it is about the user, it has the polarity that was said, every name and number in it
/// was said, and it lasts beyond today. When unsure, nothing is stored.
public enum FactParser {
  public struct FoundFact: Equatable, Sendable {
    public let text: String
    public let sensitive: Bool

    public init(text: String, sensitive: Bool) {
      self.text = text
      self.sensitive = sensitive
    }
  }

  /// One fact per line; "[private]" in front marks a sensitive one; "none" means nothing.
  /// Each line is reworded the way facts are stored (`canonical`), and a line about the
  /// moment ("Is tired today.") is dropped (`isLasting`).
  public static func parse(_ text: String) -> [FoundFact] {
    var facts: [FoundFact] = []
    for line in text.components(separatedBy: .newlines) {
      var body = line.trimmingCharacters(in: .whitespaces)
      body = String(body.drop { $0 == "-" || $0 == "•" || $0 == "*" || $0 == " " })
      body = withoutListNumber(body)
      guard !body.isEmpty, body.lowercased() != "none", body.lowercased() != "none." else {
        continue
      }
      // "[private] Takes riluzole." The model sometimes invents other tags; drop those.
      var sensitive = false
      if body.hasPrefix("["), let close = body.firstIndex(of: "]") {
        sensitive = body[..<close].lowercased().contains("private")
        body = String(body[body.index(after: close)...])
      }
      body = canonical(body.trimmingCharacters(in: .whitespaces))
      guard body.count >= 6, !ReplyParser.looksLikeRefusal(body), isLasting(body) else {
        continue
      }
      // "Is happy for you." A stored fact is read later with nobody to be "you".
      guard !words(body).contains(where: secondPerson.contains) else { continue }
      facts.append(FoundFact(text: body, sensitive: sensitive))
    }
    return Array(facts.prefix(2))
  }

  /// "1. Has a brother named Tom." without the "1.": the number is the model's list, not part
  /// of the fact, and since every number in a fact must have been said (`isGrounded`) the
  /// line would otherwise be lost. "2.5 mg" and "72 years old" are left alone.
  private static func withoutListNumber(_ line: String) -> String {
    guard let mark = line.firstIndex(where: { !$0.isNumber }), mark != line.startIndex,
          line[mark] == "." || line[mark] == ")" else { return line }
    let rest = line[line.index(after: mark)...]
    guard rest.first == " " else { return line }
    return String(rest.drop { $0 == " " })
  }

  // MARK: - How a fact is worded

  /// The fact as it is stored: without a leading subject, starting with a capital letter.
  ///
  /// Measured (selftest-1123-234629): the on-device model wrote "[private] The user has a
  /// brother named Tom." for the lake-house exchange and the fact was lost, because "user"
  /// was never said. As "Has a brother named Tom." it reads like every other stored fact and
  /// is checked like one.
  public static func canonical(_ fact: String) -> String {
    var text = fact.trimmingCharacters(in: .whitespaces)
    let lowered = text.lowercased()
    if let subject = subjects.first(where: { lowered.hasPrefix($0) }) {
      text = String(text.dropFirst(subject.count)).trimmingCharacters(in: .whitespaces)
    }
    return text.prefix(1).uppercased() + text.dropFirst()
  }

  private static let subjects = [
    "the user ", "user ", "the person ", "the speaker ", "they ", "he ", "she ",
  ]

  // MARK: - Facts that last

  /// False for a fact about the moment rather than the person. "I'm tired today." is true
  /// when it is said, but stored as "Is tired today." it would be offered to the model as a
  /// note about the user for months. Days, wishes, one-off events and passing states are
  /// left out; routines ("every Sunday", "twice a day") and a life's history ("Was diagnosed
  /// with ALS two years ago.", "Used to teach history.") are kept.
  public static func isLasting(_ fact: String) -> Bool {
    let said = words(fact)
    guard !said.isEmpty else { return false }
    // "Is tired today.", "Is feeling okay right now.", "Wants pizza for dinner."
    if said.contains(where: momentWords.contains) { return false }
    let padded = " " + said.joined(separator: " ") + " "
    if momentPhrases.contains(where: { padded.contains(" \($0) ") }) { return false }
    // "Is busy on Friday." is one Friday; "Visits every Sunday." and "on Sundays" are a routine.
    for (index, word) in said.enumerated() where weekdays.contains(word) {
      if index == 0 || !habitual.contains(said[index - 1]) { return false }
    }
    // "Fred is a brother." and "Will has two sons." open with a name, not with a verb: what
    // is said about them starts after it ("Tom is tired." is as passing as "Is tired.").
    var all = isAboutSomeoneNamed(said) ? Array(said.dropFirst()) : said
    // "Does not want front seats." is as passing as "Wants front seats."
    if all.first == "doesn't" {
      all.removeFirst()
    } else if all.starts(with: ["does", "not"]) {
      all.removeFirst(2)
    }
    guard let first = all.first else { return false }
    // "Wants front seats." is a wish for this conversation, not a preference.
    if passingOpeners.contains(first) { return false }
    // "Needs the bathroom." and "Needs more morphine." are about now; "Needs a wheelchair."
    // is how they live.
    if first == "needs" || first == "need" {
      return all.dropFirst().contains(where: lastingNeeds.contains)
    }
    // "Has slept well.", "Has eaten.", "Has taken pills.": what happened, not who they are.
    // The evaluation of 2026-11-25 stored "Has slept well." in three runs of five. With how
    // long or how always it lasts: "Has lived in Seattle for twenty years."
    if first == "has" || first == "have",
       let next = all.dropFirst().first(where: { !perfectAdverbs.contains($0) }),
       participles.contains(next) || (next.hasSuffix("ed") && next.count > 4),
       !all.contains(where: lifelong.contains) {
      return false
    }
    if stateOpeners.contains(first) {
      let skipped = all.dropFirst().prefix(while: { degreeWords.contains($0) })
      let rest = Array(all.dropFirst(1 + skipped.count))
      if let next = rest.first {
        // "Is tired." and "Is comfortable with the mask on." are how they are now; "Is tired
        // of hospital food." and "Is good at chess." may last.
        if states.contains(next), rest.count == 1 || !["of", "at"].contains(rest[1]) {
          return false
        }
        if rest == ["in", "pain"] || rest == ["in", "bed"] { return false }
        // "Is watching TV." is happening now; "Is taking riluzole twice a day." is a routine,
        // and in "Is a morning person." the word after "a" describes them, it is not a verb.
        if next.hasSuffix("ing"), next.count > 4, skipped.last != "a",
           !all.contains(where: { habitual.contains($0) || $0 == "daily" || $0 == "twice" }) {
          return false
        }
      }
    }
    // "Has a cold." and "Has an appointment." are about now; "Has a dog named Max." is not.
    if first == "has" || first == "have", all.dropFirst().contains(where: ailments.contains),
       !all.contains("allergy") {
      return false
    }
    // "Slept well.", "Took medicine after lunch.", "Enjoyed the game.": one event. "Does not
    // need help." ends in "ed" too, but nothing in it is past.
    if oneOffPast.contains(first) { return false }
    if first.hasSuffix("ed"), !first.hasSuffix("eed"), !lifePast.contains(first) { return false }
    return true
  }

  private static let momentWords: Set<String> = [
    "today", "tonight", "tomorrow", "yesterday", "now", "currently", "later", "soon",
    "earlier", "already", "yet", "just", "recently", "lately",
  ]

  private static let momentPhrases = [
    "right now", "at the moment", "this morning", "this afternoon", "this evening",
    "this week", "this weekend", "this month", "this year", "last night", "last week",
    "last month", "next week", "next month", "next year", "next time", "after lunch",
    "after dinner", "after breakfast", "before bed", "for dinner", "for lunch",
    "for breakfast", "minutes ago", "hours ago", "an hour ago", "a minute ago",
    "a moment ago", "days ago", "the other day",
  ]

  private static let weekdays: Set<String> = [
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
  ]

  private static let habitual: Set<String> = [
    "every", "each", "most", "always", "usually", "often",
  ]

  private static let passingOpeners: Set<String> = [
    "wants", "want", "feels", "feel", "will", "would", "might", "may", "hopes", "said", "says",
    "asked", "thinks",
  ]

  private static let stateOpeners: Set<String> = ["is", "isn't", "am", "are", "seems", "looks"]

  private static let degreeWords: Set<String> = [
    "very", "really", "so", "a", "bit", "little", "too", "still", "quite", "not", "pretty",
  ]

  private static let states: Set<String> = [
    "tired", "hungry", "thirsty", "cold", "hot", "warm", "busy", "fine", "okay", "ok", "good",
    "well", "better", "worse", "happy", "sad", "upset", "sleepy", "ready", "sick", "bored",
    "excited", "frustrated", "relieved", "sore", "comfortable", "uncomfortable", "full",
    "awake", "nervous", "worried", "unsure", "sure", "sorry", "glad", "free", "home", "here",
    "scared", "afraid", "anxious", "lonely", "dizzy", "nauseous", "confused", "calm", "angry",
    "asleep", "alone",
  ]

  /// What someone needs for good, not for the next minute.
  private static let lastingNeeds: Set<String> = [
    "wheelchair", "walker", "cane", "glasses", "hearing", "oxygen", "help", "assistance",
    "ventilator", "interpreter", "insulin", "dialysis",
  ]

  /// Words between "has" and its verb that are not the verb: "Has already eaten."
  private static let perfectAdverbs: Set<String> = [
    "not", "already", "just", "now", "also", "really", "recently",
  ]

  /// Past participles that do not end in "ed".
  private static let participles: Set<String> = [
    "slept", "eaten", "taken", "had", "been", "gone", "done", "seen", "felt", "got", "gotten",
    "made", "said", "told", "found", "lost", "left", "come", "become", "drunk", "woken",
    "fallen", "heard", "given", "put", "sat", "run", "known", "met", "read", "spoken",
  ]

  /// Words that make a "has …" fact about a stretch of life rather than one event.
  private static let lifelong: Set<String> = [
    "for", "since", "always", "never", "ever", "years", "decades", "long", "all",
  ]

  private static let ailments: Set<String> = [
    "headache", "cold", "fever", "cough", "stomachache", "appointment", "question",
  ]

  private static let oneOffPast: Set<String> = [
    "slept", "took", "ate", "went", "had", "got", "did", "didn't", "saw", "felt", "made",
    "came", "woke", "forgot", "drank", "bought", "gave", "told", "heard", "found", "lost",
    "left", "sat",
  ]

  /// Past verbs that describe a life rather than one event: "Taught high school history for
  /// thirty years.", "Grew up in Seattle.", "Used to teach history."
  private static let lifePast: Set<String> = [
    "was", "were", "grew", "lived", "worked", "taught", "retired", "served", "studied",
    "married", "moved", "born", "graduated", "used", "raised", "owned", "coached", "trained",
    "divorced", "widowed", "diagnosed",
  ]

  // MARK: - Checking a fact against what was said

  /// True when the fact was said: most of its content words occur in the source, every name,
  /// number and short content word in it was said exactly, a weekday in it was said as a
  /// routine, and the clause of the source it is drawn from has the same polarity and is
  /// about the same person.
  ///
  /// A small model sometimes invents a fact ("has diabetes") that nobody said, swaps a name
  /// ("Has a brother named Bob." after "my brother Tom"), drops a "not" ("Likes fish." after
  /// "I don't like fish anymore."), or says of the user what was said of someone else ("Has
  /// diabetes." after "My son has diabetes."). Each of those would be spoken for the user
  /// later.
  public static func isGrounded(_ fact: String, in source: String) -> Bool {
    let long = stems(fact).subtracting(ignored)
    let exact = exactWords(fact)
    guard !long.isEmpty || !exact.isEmpty else { return false }
    let said = Set(words(source).map(singular))
    if !long.isEmpty {
      let sourceStems = stems(source)
      var overlap = long.intersection(sourceStems).count
      // "Uses a wheelchair." after "I use a wheelchair.": the "s" is the fact's own, and
      // "use" is too short to be a stem of the source.
      if let verb = words(fact).first, verb.count == 4, verb.hasSuffix("s"), long.contains(verb),
         !sourceStems.contains(verb), said.contains(String(verb.dropLast())) {
        overlap += 1
      }
      guard Double(overlap) / Double(long.count) >= 0.6 else { return false }
    }
    guard exact.allSatisfy({ said.contains(singular($0)) }) else { return false }
    guard weekdaysWereSaidAsARoutine(fact, in: source) else { return false }
    return isSaidByAClause(fact, long: long, exact: exact, in: source)
  }

  /// Names, numbers and three-letter content words, which must each have been said: "Tom",
  /// "2", "cat" and "ALS" carry the meaning of a fact but are too short for the stems.
  private static func exactWords(_ fact: String) -> Set<String> {
    var exact = Set(words(fact).filter(isShortContentWord))
    let all = tokens(fact)
    for (index, token) in all.enumerated() {
      let isName = index == 0 ? startsWithName(all) : token.first?.isUppercase == true
      if isName || token.contains(where: \.isNumber) { exact.insert(token.lowercased()) }
    }
    return exact
  }

  /// "Tom is a brother." and "Emily visits every Sunday." start with a name; "Name is Sam."
  /// and "Has had two operations." do not.
  private static func startsWithName(_ tokens: [String]) -> Bool {
    guard tokens.count > 1, subjectVerbs.contains(tokens[1].lowercased()) else { return false }
    return !["name", "favorite", "favourite", "has", "had"].contains(tokens[0].lowercased())
  }

  /// True for "Tom lives in Boston." and "Daughter is a nurse.", which say something about
  /// someone else; false for "Always takes the bus.", which is still about the user. (The
  /// "Always" must have been said all the same, see `exactWords`.)
  private static func isAboutSomeoneNamed(_ tokens: [String]) -> Bool {
    startsWithName(tokens) && !leadingAdverbs.contains(tokens[0].lowercased())
  }

  private static let leadingAdverbs: Set<String> = [
    "always", "never", "usually", "often", "sometimes", "rarely", "hardly", "mostly", "still",
    "also", "only", "really",
  ]

  /// A weekday in a fact is a routine (`isLasting`), so it must have been said as one: in
  /// the plural or after "every". Otherwise "No, I'm busy Friday." would support "Is busy on
  /// Fridays." and one evening's excuse would become a note about the user.
  private static func weekdaysWereSaidAsARoutine(_ fact: String, in source: String) -> Bool {
    let said = words(source)
    return words(fact).allSatisfy { word in
      let day = word.hasSuffix("s") ? String(word.dropLast()) : word
      guard weekdays.contains(day) else { return true }
      return said.contains(day + "s") || said.indices.contains { index in
        index > 0 && said[index] == day && habitual.contains(said[index - 1])
      }
    }
  }

  /// The clause of the source that the fact is drawn from, the one that shares the most with
  /// it, must say it: with the same polarity, and about the same person.
  ///
  /// - "I don't like fish anymore." supports "Does not like fish anymore." and not "Likes
  ///   fish."; "No, I always drink green tea." supports "Drinks green tea.", because the
  ///   leading "No" is a clause of its own.
  /// - "I'm not from Seattle, I'm from Portland." supports "Is from Portland." and not "Is
  ///   from Seattle.", although its second clause shares a word with that and is positive.
  ///   Words that say how rather than what ("never", "hates", "loves") do not pick the
  ///   clause: after "I love tea, I hate coffee." both "Loves coffee." and "Hates tea." are
  ///   judged by the clause that names the drink.
  /// - "My son has diabetes." and "Does your sister have two kids?" are about the son and
  ///   the sister. They support "Son has diabetes." and "Has a sister with two kids.", which
  ///   name them, and not "Has diabetes." or "Has two kids.", which would be about the user.
  private static func isSaidByAClause(_ fact: String, long: Set<String>, exact: Set<String>,
                                      in source: String) -> Bool {
    let exactForms = Set(exact.map(singular))
    // "but" and "and I" start a new clause: "I can't walk far and I use a wheelchair."
    let clauses = source.replacingOccurrences(of: " but ", with: ", ", options: .caseInsensitive)
      .replacingOccurrences(of: " and (?=i\\b)", with: ", ",
                            options: [.regularExpression, .caseInsensitive])
      .split(whereSeparator: { ",;.!?\n".contains($0) })
      .map(String.init)
    func shared(with wanted: Set<String>) -> [Int] {
      clauses.map { clause in
        stems(clause).intersection(wanted).count
          + Set(words(clause).map(singular)).intersection(exactForms).count
      }
    }
    var scores = shared(with: long.subtracting(mannerStems))
    if scores.allSatisfy({ $0 == 0 }) { scores = shared(with: long) }
    guard let best = scores.max(), best > 0 else { return true }
    let factNegated = isNegated(words(fact))
    let named = Set(words(fact).map(singular))
    let namesItsSubject = isAboutSomeoneNamed(tokens(fact))
    return zip(clauses, scores).contains { clause, score in
      guard score == best, isNegated(words(clause)) == factNegated else { return false }
      guard let someone = someoneElse(in: clause) else { return true }
      return namesItsSubject || !someone.isDisjoint(with: named)
    }
  }

  /// The words for the person or pet a clause is about, when it opens with one of the
  /// user's: "brother" and "tom" for "My brother Tom lives in Boston." and for "Does your
  /// older brother Tom live in Boston?". Nil when the clause is about the user, as in "I go
  /// every July with my brother Tom."
  private static func someoneElse(in clause: String) -> Set<String>? {
    let all = tokens(clause)
    let forms = all.map { singular($0.lowercased()) }
    guard let owner = forms.prefix(2).firstIndex(where: { ["my", "your", "our"].contains($0) }),
          let relative = forms.indices.dropFirst(owner + 1).prefix(2)
            .first(where: { relatives.contains(forms[$0]) }) else { return nil }
    // "My brother Tom": the name right after, when it is written as one.
    let next = relative + 1
    guard next < all.count, all[next].first?.isUppercase == true,
          all[next].dropFirst().allSatisfy(\.isLowercase) else { return [forms[relative]] }
    return [forms[relative], forms[next]]
  }

  /// People and pets in the user's life, in the form `singular` gives them.
  private static let relatives: Set<String> = [
    "brother", "sister", "wife", "husband", "son", "daughter", "mother", "mom", "mum",
    "father", "dad", "parent", "child", "children", "kid", "baby", "twin", "grandson",
    "granddaughter", "grandchild", "grandchildren", "grandkid", "grandmother", "grandma",
    "grandfather", "grandpa", "grandparent", "uncle", "aunt", "cousin", "nephew", "niece",
    "friend", "partner", "girlfriend", "boyfriend", "neighbor", "neighbour", "family", "dog",
    "cat", "pet",
  ]

  /// "Yes, I don't" is negative and "No, I always do" is not: one leading answer word is
  /// skipped. "Used to" and "anymore" count as negative, since they say it is no longer so.
  private static func isNegated(_ clause: [String]) -> Bool {
    let rest = clause.first.map(answerWords.contains) == true ? clause.dropFirst() : clause[...]
    return rest.contains { $0.hasSuffix("n't") || negations.contains($0) }
  }

  private static let answerWords: Set<String> = ["no", "nope", "yes", "yeah", "yep"]

  private static let negations: Set<String> = [
    "no", "not", "never", "none", "nobody", "nothing", "cannot", "without", "anymore",
    "longer", "stopped", "quit", "used", "hardly", "rarely", "hates", "hate", "dislikes",
    "dislike",
  ]

  /// Stems that say how something holds rather than what it is about: the negations, and
  /// "loves" and "prefers" ("likes" and "enjoys" are in `ignored` already).
  private static let mannerStems = stems(negations.joined(separator: " "))
    .union(["love", "prefe"])

  /// The second word of a fact that starts with a name: "Tom is a brother.", "Emily visits
  /// every Sunday."
  private static let subjectVerbs: Set<String> = [
    "is", "was", "has", "had", "likes", "loves", "lives", "works", "will", "can", "takes",
    "goes", "visits", "wants",
  ]

  // MARK: - What a fact may be drawn from

  /// The text a fact may be drawn from: the user's own statements, and the other person's
  /// words only where a plain yes confirms them and they are about the user.
  ///
  /// - The user's questions ("Is the game at noon?") and sentences about the other person
  ///   ("You always make great soup.") state nothing about the user and are left out.
  /// - A yes confirms only the question it answers (`RemarkKind.focus`): to "Do you like
  ///   fish? Do you want some tonight?" it says nothing about liking fish.
  /// - A "did" question asks about one event ("Did you take your medicine?"), and a clause
  ///   with I, my or we in it is the other person's own news ("My sister Ann is a nurse, did
  ///   you know?"): neither can be confirmed into a fact about the user.
  ///
  /// The punctuation is kept, because `isGrounded` splits the source into clauses.
  public static func groundingSource(partner: String, spoken: String) -> String {
    let own = sentences(of: spoken).filter { sentence in
      guard !sentence.hasSuffix("?"), let first = words(sentence).first else { return false }
      return !secondPerson.contains(first)
    }.joined(separator: " ")
    return [confirmed(partner: partner, spoken: spoken), own]
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  /// The facts to keep of those the model wrote for one exchange.
  ///
  /// Every fact must have been said (`isGrounded`). One that rests on a yes alone, on the
  /// other person's words and not the user's, must also be of a kind that lasts
  /// (`hasLastingFrame`): most yes-or-no questions are about the moment ("Do you need the
  /// bathroom?", "Are you scared?"), and a nod to one must not become a note about the user
  /// that is sent with requests for months.
  public static func kept(_ facts: [FoundFact], partner: String, spoken: String) -> [FoundFact] {
    let source = groundingSource(partner: partner, spoken: spoken)
    let own = groundingSource(partner: "", spoken: spoken)
    return facts.filter { fact in
      guard isGrounded(fact.text, in: source) else { return false }
      return isGrounded(fact.text, in: own) || hasLastingFrame(fact.text)
    }
  }

  /// True when the fact is worded as one of the things that stay true of a person: who is
  /// in their life, what they like, where they are from, what they did, what they take or
  /// use. A short list on purpose: missing a fact costs little, and the user can type it.
  public static func hasLastingFrame(_ fact: String) -> Bool {
    let said = words(canonical(fact))
    var all = isAboutSomeoneNamed(said) ? Array(said.dropFirst()) : said
    if all.first == "doesn't" {
      all.removeFirst()
    } else if all.starts(with: ["does", "not"]) {
      all.removeFirst(2)
    }
    guard let first = all.first, isLasting(fact) else { return false }
    let next = all.dropFirst().first ?? ""
    switch first {
    case "has", "have":
      return ["a", "an", "no", "one", "two", "three", "four", "five", "six", "several"]
        .contains(next) || Int(next) != nil || conditions.contains(next)
        || conditionEndings.contains(where: next.hasSuffix)
    case "is", "are":
      return ["a", "an", "from", "allergic", "married", "retired", "divorced", "widowed",
              "single", "deaf", "blind", "vegetarian", "vegan", "diabetic", "named", "called"]
        .contains(next) || Int(next) != nil
    default:
      return lastingOpeners.contains(first) || lifePast.contains(first)
    }
  }

  private static let lastingOpeners: Set<String> = [
    "likes", "like", "loves", "love", "enjoys", "enjoy", "prefers", "prefer", "hates", "hate",
    "dislikes", "dislike", "lives", "works", "takes", "uses", "wears", "speaks", "plays",
    "watches", "follows", "supports", "drives", "reads", "sings", "paints", "gardens", "cooks",
    "collects", "drinks", "eats", "smokes", "name", "can", "cannot", "can't",
  ]

  private static let conditions: Set<String> = [
    "diabetes", "als", "arthritis", "asthma", "cancer", "dementia", "parkinson's", "epilepsy",
    "allergies", "copd", "ms", "hypertension", "glaucoma", "migraines",
  ]

  private static let conditionEndings = ["itis", "osis", "emia", "pathy"]

  /// The clauses of the other person's question the reply agrees with, or "" for none.
  /// "Is Emily your daughter?" answered "Yes." gives the whole question.
  ///
  /// A clause with "not" in it is confirmed only by a reply that agrees with it as it
  /// stands: "You don't like fish, right?" answered "Right." To "Don't you like fish?" a
  /// "Yes, I do." means the opposite of the clause, and to "You don't like fish, right?" a
  /// bare "Yes." can mean either, so neither confirms anything.
  private static func confirmed(partner: String, spoken: String) -> String {
    guard affirms(spoken) else { return "" }
    let kind = RemarkKind.classify(partner)
    guard kind == .yesNo || kind == .statement else { return "" }
    let focus = RemarkKind.focus(of: partner)
    guard let first = words(focus).first, first != "did", first != "didn't" else { return "" }
    let agreesAsStated = statedAgreement.contains(openingClause(of: spoken))
    let clauses = focus.split(whereSeparator: { $0 == "," || $0 == ";" })
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { clause in
        let clauseWords = words(clause)
        guard clauseWords.contains(where: secondPerson.contains),
              !clauseWords.contains(where: firstPerson.contains) else { return false }
        guard clauseWords.contains(where: { $0.hasSuffix("n't") || denials.contains($0) })
        else { return true }
        return agreesAsStated && clauseWords.first?.hasSuffix("n't") != true
      }
    guard let last = clauses.last?.last else { return "" }
    // "You like fish, right?" keeps "You like fish": it still ends there, so the reply that
    // follows is not read as part of the same clause.
    return clauses.joined(separator: ",") + (".!?".contains(last) ? "" : ".")
  }

  /// The words before the first punctuation mark: "that's right" for "That’s right, I do."
  private static func openingClause(of reply: String) -> String {
    reply.components(separatedBy: CharacterSet(charactersIn: ",.!?;:"))
      .map { words($0).joined(separator: " ") }
      .first { !$0.isEmpty } ?? ""
  }

  /// Replies that agree with a remark as it stands, negative or not.
  private static let statedAgreement: Set<String> = [
    "right", "correct", "exactly", "that's right", "that's true",
  ]

  private static let denials: Set<String> = ["no", "not", "never", "cannot"]

  /// Sentences ending after ".", "!" or "?", each keeping its mark.
  private static func sentences(of text: String) -> [String] {
    var result: [String] = []
    var current = ""
    for character in text {
      current.append(character)
      if ".!?\n".contains(character) {
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words(trimmed).isEmpty { result.append(trimmed) }
        current = ""
      }
    }
    let rest = current.trimmingCharacters(in: .whitespacesAndNewlines)
    if !words(rest).isEmpty { result.append(rest) }
    return result
  }

  private static let secondPerson: Set<String> = [
    "you", "your", "you're", "you've", "you'd", "you'll", "yours", "yourself",
  ]

  private static let firstPerson: Set<String> = [
    "i", "i'm", "i've", "i'll", "i'd", "me", "my", "mine", "we", "we're", "we've", "we'll",
    "us", "our", "let's",
  ]

  /// False when nothing in the exchange could support a fact ("No.", "Hm.", or a question
  /// such as "Is the game at noon?"), so no model needs to be asked.
  public static func isWorthMining(partner: String, spoken: String) -> Bool {
    let source = groundingSource(partner: partner, spoken: spoken)
    return !stems(source).subtracting(ignored).isEmpty
      || words(source).contains(where: isShortContentWord)
  }

  /// True when the reply opens by agreeing and does not take it back ("Yes, but not any
  /// more"). When in doubt it is false: missing a fact costs little, storing a false one
  /// puts words in the user's mouth later.
  ///
  /// "Yes" and its kin agree wherever they open the reply. Other words agree only when they
  /// are the whole first clause: "Right." agrees, "Right now I'm tired" does not.
  public static func affirms(_ reply: String) -> Bool {
    let lowered = reply.lowercased().replacingOccurrences(of: "’", with: "'")
    func words(_ text: String) -> [String] {
      text.components(separatedBy: CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: "'")).inverted)
        .filter { !$0.isEmpty }
    }
    let all = words(lowered)
    guard let first = all.first else { return false }
    let clause = words(lowered.components(separatedBy: CharacterSet(charactersIn: ",.!?;:"))
      .first { !words($0).isEmpty } ?? "").joined(separator: " ")
    guard plainYes.contains(first) || agreeingClauses.contains(clause) else { return false }
    return !all.contains { takingBack.contains($0) || $0.hasSuffix("n't") }
  }

  /// Agree wherever they open the reply.
  private static let plainYes: Set<String> = ["yes", "yeah", "yep", "yup"]

  /// Agree only when they are the whole first clause.
  private static let agreeingClauses: Set<String> = [
    "sure", "absolutely", "definitely", "exactly", "correct", "right", "always", "indeed",
    "of course", "i do", "i am", "i did", "i have", "we do", "we did", "that's right",
    "that's true",
  ]

  private static let takingBack: Set<String> = [
    "no", "not", "never", "but", "except", "anymore", "used", "hardly", "rarely",
  ]

  // MARK: - Words

  /// Stems that say nothing about the user, so they cannot ground a fact on their own:
  /// "Has a brother named Tom." must not pass on "named" alone.
  ///
  /// "know" and "sure" are here for the replies said most often of all, "I don't know." and
  /// "I'm not sure." (the unsure tile in every self-test log): no model is asked about them,
  /// and "Does not know." is not a fact about the user.
  private static let ignored: Set<String> = [
    "name", "named", "like", "enjoy", "every", "their", "there", "user", "canno", "does",
    "doesn", "know", "sure",
  ]

  /// Three-letter words that carry no meaning of their own; any other ("cat", "tea", "ALS")
  /// must have been said exactly.
  private static let shortFunctionWords: Set<String> = [
    "has", "had", "the", "and", "who", "for", "not", "but", "are", "was", "his", "her", "its",
    "our", "you", "she", "him", "all", "any", "one", "can", "did", "got", "get", "day", "old",
    "new", "lot", "too", "now", "yes", "per", "use", "own", "way", "may", "out", "off", "due",
    "how", "why",
  ]

  private static func isShortContentWord(_ word: String) -> Bool {
    word.count == 3 && word.allSatisfy(\.isLetter) && !shortFunctionWords.contains(word)
  }

  /// Words of four letters or more, cut to five, with a plural or verb "s" removed first so
  /// "loves" meets "love" and "works" meets "work" ("glass" keeps its "ss").
  private static func stems(_ text: String) -> Set<String> {
    Set(text.lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { $0.count >= 4 }
      .map { $0.count >= 5 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? $0.dropLast() : $0[...] }
      .map { String($0.prefix(5)) })
  }

  /// "Tom's" and "Toms" both meet "Tom"; "cats" meets "cat". Three-letter words keep their
  /// "s" ("gas", "bus").
  static func singular(_ word: String) -> String {
    var form = word
    if form.hasSuffix("'s") { form.removeLast(2) }
    if form.count > 3, form.hasSuffix("s") { form.removeLast() }
    return form
  }

  /// Lowercased words with straight apostrophes: "I don’t" gives "i", "don't".
  static func words(_ text: String) -> [String] {
    tokens(text.lowercased())
  }

  /// Runs of letters, digits and apostrophes, in their own case.
  private static func tokens(_ text: String) -> [String] {
    text.replacingOccurrences(of: "’", with: "'")
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
      .map(String.init)
  }
}
