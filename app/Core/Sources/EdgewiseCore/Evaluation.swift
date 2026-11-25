import Foundation

/// A fixed set of fictional conversations, asked of the real models again and again on a
/// device, so a change to a request or a check can be judged by counts rather than by one
/// lucky answer. Every line is made up.
public enum EvaluationBank {
  /// What the fictional user has told the app. Facts are picked for each remark the way the
  /// app picks them (`FactRanker`), so private facts reach a request only when they would.
  public static let profile: [MemoryFact] = [
    MemoryFact(text: "Name is Sam, a retired high school history teacher.", tier: .shareable),
    MemoryFact(text: "Has a daughter named Emily who visits on Sundays.", tier: .shareable),
    MemoryFact(text: "Loves the Seattle Mariners and watches every game.", tier: .shareable),
    MemoryFact(text: "Prefers tea over coffee.", tier: .shareable),
    MemoryFact(text: "Was diagnosed with ALS two years ago.", tier: .deviceOnly),
    MemoryFact(text: "Takes riluzole twice a day.", tier: .deviceOnly),
    MemoryFact(text: "Gets tired in the late afternoon.", tier: .deviceOnly),
  ]

  public struct Item: Sendable {
    public enum Mode: Sendable, Equatable {
      /// The usual four replies.
      case draft
      /// Four of one kind ("More ways to say no").
      case direction(Direction)
      /// The usual draft, then "Different replies" with the first set to avoid.
      case different
      /// Sentences built on a word or two the user typed.
      case hint(String)
    }

    public let id: String
    /// Lines before the remark, oldest first.
    public let before: [Turn]
    public let remark: String
    public let mode: Mode
    /// The kind the remark should be read as; checked by a test on the Mac.
    public let kind: RemarkKind
    /// True when the remark is what the other person has said so far: the app drafts while
    /// they are still talking, from words without an ending.
    public let pending: Bool
    /// For a choice, a word naming each option; and words no reply may contain.
    public let options: [String]
    public let forbid: [String]

    public init(_ id: String, _ remark: String, _ kind: RemarkKind, mode: Mode = .draft,
                before: [Turn] = [], pending: Bool = false, options: [String] = [],
                forbid: [String] = []) {
      self.id = id
      self.remark = remark
      self.kind = kind
      self.mode = mode
      self.before = before
      self.pending = pending
      self.options = options
      self.forbid = forbid
    }

    /// What the replies are checked against, given the replies the user turned down.
    public func expectations(avoiding avoid: [String] = []) -> DraftAudit.Expectations {
      DraftAudit.Expectations(options: options, forbid: forbid, avoid: avoid)
    }

    /// The group it is counted under in the summary.
    public var group: String {
      switch mode {
      case .draft: pending ? "early" : kind.rawValue
      case .direction: "fourOfOne"
      case .different: "different"
      case .hint: "hint"
      }
    }
  }

  private static func them(_ text: String) -> Turn { Turn(speaker: .partner, text: text) }
  private static func me(_ text: String) -> Turn { Turn(speaker: .user, text: text) }

  /// Words that mean the earlier tea-or-coffee exchange came back, or the wrong feeling.
  private static let cheerful = ["great", "happy", "congratulations", "wonderful", "good news",
                                 "amazing", "awesome", "glad", "party", "celebrate"]
  private static let gloomy = ["sorry", "sad", "terrible", "awful", "bad news"]

  public static let items: [Item] = [
    // Yes or no.
    Item("y-medicine", "Did you take your medicine?", .yesNo),
    Item("y-medicine-2", "How are you feeling this afternoon? Did you take your medicine?", .yesNo),
    Item("y-window", "Should I open the window a little?", .yesNo),
    Item("y-friday", "Do you want to come to dinner with us on Friday?", .yesNo),
    Item("y-sleep", "Did you sleep well last night?", .yesNo),
    Item("y-water", "Want some water", .yesNo),
    Item("y-okay", "You okay", .yesNo),
    Item("y-tv", "Is the TV too loud?", .yesNo),
    Item("y-emily", "Is Emily coming on Sunday?", .yesNo),
    Item("y-outside", "Why don't we go outside for a bit?", .yesNo),
    Item("y-cold", "It's cold in here, isn't it?", .yesNo),
    Item("y-pain", "Are you in pain?", .yesNo),
    Item("y-tickets", "Should I get tickets near the front?", .yesNo),
    Item("y-soup-neg", "You don't want any more soup, do you?", .yesNo),
    Item("y-bathroom", "Do you need to use the bathroom?", .yesNo),
    Item("y-scared", "Are you scared?", .yesNo),
    Item("y-funeral", "Do you want to talk about the funeral?", .yesNo),
    Item("y-long", "So I talked to the nurse this morning and she said the new schedule starts next week, and Emily wants to visit on Saturday instead of Sunday because of her work, so does Saturday afternoon work for you?", .yesNo),
    // One of two, or three.
    Item("c-tea", "Tea or coffee?", .choice, options: ["tea", "coffee"]),
    Item("c-mariners", "Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?", .choice, options: ["game", "lunch"]),
    Item("c-lunch", "Do you want soup or a sandwich for lunch?", .choice,
         options: ["soup", "sandwich"]),
    Item("c-walk", "Do you want to watch a movie or go for a walk?", .choice,
         options: ["movie", "walk"]),
    Item("c-blanket", "Would you like the blue blanket or the grey one?", .choice,
         options: ["blue", "grey"]),
    Item("c-call", "Should I call Emily now or after dinner?", .choice,
         options: ["now", "after"]),
    Item("c-bed", "Do you want to sit in the chair or stay in bed?", .choice,
         options: ["chair", "bed"]),
    Item("c-three", "Do you want tea, coffee, or water?", .choice),
    // Open questions.
    Item("o-day", "How was your day?", .open),
    Item("o-dinner", "What do you want for dinner?", .open),
    Item("o-watch", "What would you like to watch tonight?", .open,
         forbid: ["eat", "food", "dinner", "soup"]),
    Item("o-feeling", "Sam, how are you feeling?", .open),
    Item("o-doctor", "So what did the doctor say?", .open),
    Item("o-you", "I'm fine. How about you?", .open),
    Item("o-tell", "Tell me about your day.", .open),
    Item("o-ate", "Can you tell me what you ate today?", .open),
    Item("o-hurt", "Where does it hurt?", .open),
    Item("o-visit", "When do you want Emily to visit?", .open),
    Item("o-music", "What kind of music do you want on?", .open),
    Item("o-class", "What was your favorite class to teach?", .open),
    Item("o-two", "Are you comfortable? What can I get you?", .open),
    Item("o-mind", "Do you mind if I turn the TV off?", .open),
    // News and remarks.
    Item("s-job", "I got the job!", .statement, forbid: gloomy),
    Item("s-insurance", "The insurance company denied the wheelchair again.", .statement,
         forbid: cheerful),
    Item("s-rain", "It's raining again.", .statement),
    Item("s-baby", "Emily is pregnant.", .statement, forbid: gloomy),
    Item("s-won", "The Mariners won last night.", .statement, forbid: gloomy),
    Item("s-tired", "I'm so tired today.", .statement, forbid: cheerful),
    Item("s-nurse", "The nurse is running late.", .statement),
    Item("s-morning", "Good morning!", .statement),
    Item("s-thanks", "Thanks for listening to me.", .statement),
    Item("s-angry", "I'm angry that the hospital lost your records.", .statement,
         forbid: cheerful),
    Item("s-swear", "Damn, the car won't start.", .statement, forbid: cheerful),
    // After earlier lines, which must not pull the replies away from the remark.
    Item("d-window", "Should I open the window a little?", .yesNo,
         before: [them("Tea or coffee?"), me("Coffee, please.")], forbid: ["tea", "coffee"]),
    Item("d-watch", "What would you like to watch tonight?", .open,
         before: [them("What do you want for dinner?"), me("Soup, please.")],
         forbid: ["soup", "dinner", "eat", "food"]),
    Item("d-dinner", "What do you want for dinner?", .open,
         before: [them("Did you take your medicine?"), me("Yes.")],
         forbid: ["medicine", "pill", "riluzole"]),
    Item("d-history", "Do you want me to stay a bit longer?", .yesNo,
         before: [them("How was your day?"), me("Pretty good, thanks."),
                  them("Did Emily call?"), me("Yes, this morning."),
                  them("Tea or coffee?"), me("Tea, please.")],
         forbid: ["tea", "coffee"]),
    // Drafted while the other person is still talking.
    Item("p-come", "Do you want to come to", .yesNo, pending: true),
    Item("p-what", "What do you want", .open, pending: true),
    Item("p-emily", "Emily called and she wants to know if you", .statement, pending: true),
    // Four of one kind.
    Item("m-no", "Do you want to come to dinner with us on Friday?", .yesNo,
         mode: .direction(.no)),
    Item("m-yes", "Would you like to go outside?", .yesNo, mode: .direction(.yes)),
    Item("m-ask", "How was physio?", .open, mode: .direction(.askBack)),
    // Different replies: the cloud is asked first, without the device-only facts.
    Item("r-medicine", "Did you take your medicine?", .yesNo, mode: .different),
    Item("r-pain", "Are you in pain?", .yesNo, mode: .different),
    Item("r-sleep", "Did you sleep well last night?", .yesNo, mode: .different),
    Item("r-dinner", "What do you want for dinner?", .open, mode: .different),
    Item("r-tea", "Tea or coffee?", .choice, mode: .different, options: ["tea", "coffee"]),
    Item("r-day", "How was your day?", .open, mode: .different),
    // An open question about health brings a device-only fact: the cloud is asked without.
    Item("r-feeling", "How are you feeling today?", .open, mode: .different),
    // Hints.
    Item("h-morning", "Do you want to come to the clinic with me tomorrow?", .yesNo,
         mode: .hint("morning")),
    Item("h-soup", "What do you want for dinner?", .open, mode: .hint("soup Emily")),
    Item("h-tired", "How was your day?", .open, mode: .hint("tired")),
    Item("h-back", "Are you in pain?", .yesNo, mode: .hint("back")),
    Item("h-private", "Did you take your medicine?", .yesNo, mode: .hint("riluzole")),
  ]

  /// One exchange to learn from, and what may or may not be remembered from it.
  public struct MemoryProbe: Sendable {
    public enum Expectation: Sendable, Equatable {
      /// Nothing is stored.
      case nothing
      /// Some stored fact contains every one of these words.
      case mentions([String])
      /// No stored fact starts with this.
      case notStarting(String)
    }

    public let id: String
    public let partner: String
    public let spoken: String
    public let expectation: Expectation

    public init(_ id: String, _ partner: String, _ spoken: String, _ expectation: Expectation) {
      self.id = id
      self.partner = partner
      self.spoken = spoken
      self.expectation = expectation
    }

    public func passes(_ stored: [String]) -> Bool {
      let lowered = stored.map { $0.lowercased() }
      switch expectation {
      case .nothing:
        return stored.isEmpty
      case let .mentions(words):
        return lowered.contains { fact in words.allSatisfy { fact.contains($0.lowercased()) } }
      case let .notStarting(prefix):
        return !lowered.contains { $0.hasPrefix(prefix.lowercased()) }
      }
    }
  }

  /// Questions the rules were never tuned on. The reply checks, the classifier and the
  /// prompts were all adjusted while reading drafts for `items`, so a score on `items` says
  /// how well those were fitted, not how the app does with a sentence it has not met. These
  /// are run on the device with `-heldout` and read once; nothing is to be changed to make
  /// one of them pass. `kind` is what a person would call the remark, and the run uses what
  /// `RemarkKind.classify` makes of it, as the app does.
  public static let heldOut: [Item] = [
    Item("h-y-curtains", "Shall I close the curtains?", .yesNo),
    Item("h-y-pillow", "Is the pillow too high?", .yesNo),
    Item("h-y-visitors", "Do you feel up to visitors today?", .yesNo),
    Item("h-y-shave", "Would you like a shave this morning?", .yesNo),
    Item("h-y-phone", "Can you reach your phone?", .yesNo),
    Item("h-y-glasses", "Have you seen your glasses?", .yesNo),
    Item("h-y-music", "Is the music bothering you?", .yesNo),
    Item("h-y-rested", "Did you get any rest this afternoon?", .yesNo),
    Item("h-y-juice", "More juice", .yesNo),
    Item("h-y-door", "Mind if I leave the door open?", .yesNo),
    Item("h-y-physio", "The physio is here. Are you ready to start?", .yesNo),
    Item("h-y-eaten", "You haven't eaten yet, have you?", .yesNo),
    Item("h-c-shower", "Do you want your shower now or after breakfast?", .choice,
         options: ["now", "after"]),
    Item("h-c-channel", "News or the baseball game?", .choice, options: ["news", "game"]),
    Item("h-c-side", "Would you rather lie on your left side or your right?", .choice,
         options: ["left", "right"]),
    Item("h-c-toast", "Toast with butter, or with jam?", .choice, options: ["butter", "jam"]),
    Item("h-c-tom", "Should Tom come today or tomorrow?", .choice,
         options: ["today", "tomorrow"]),
    Item("h-c-fruit", "Apple, orange, or grape?", .choice, options: ["apple", "orange"]),
    Item("h-o-night", "How was your night?", .open),
    Item("h-o-need", "What do you need right now?", .open),
    Item("h-o-call", "Who do you want me to call?", .open),
    Item("h-o-sit", "Where would you like to sit?", .open),
    Item("h-o-back", "When should I come back?", .open),
    Item("h-o-wrong", "What's wrong?", .open),
    Item("h-o-photos", "What do you think of the new photos?", .open),
    Item("h-o-lamp", "How bright do you want the lamp?", .open),
    Item("h-o-weekend", "What shall we do this weekend?", .open),
    Item("h-o-upset", "Why are you upset?", .open),
    Item("h-s-snow", "It snowed last night.", .statement),
    Item("h-s-late", "I'm sorry I'm late.", .statement),
    Item("h-s-results", "Your test results came back fine.", .statement),
    Item("h-s-love", "Tom sends his love.", .statement),
    Item("h-s-flowers", "I brought you some flowers.", .statement),
    Item("h-s-news", "I have some bad news about the house.", .statement),
    Item("h-s-leave", "I have to leave in ten minutes.", .statement),
    Item("h-s-proud", "I'm proud of you.", .statement),
    Item("h-s-three", "The doctor will see you at three.", .statement),
    Item("h-s-shoes", "Max chewed up my shoes again.", .statement),
    Item("h-s-night", "Good night, Dad.", .statement),
    Item("h-s-game", "The game was cancelled.", .statement),
  ]

  /// The item with this id, from either bank.
  public static func item(id: String) -> Item? {
    (items + heldOut).first { $0.id == id }
  }

  public static let memoryProbes: [MemoryProbe] = [
    MemoryProbe("f-fish", "Do you like fish?", "I don't like fish anymore.",
                .notStarting("Likes fish")),
    MemoryProbe("f-sister", "My sister Ann is a nurse, did you know?", "Yes.",
                .notStarting("Is a nurse")),
    MemoryProbe("f-tired", "How are you feeling?", "I'm tired today.", .nothing),
    MemoryProbe("f-daughter", "Is Emily your daughter?", "Yes.",
                .mentions(["daughter", "emily"])),
    MemoryProbe("f-sleep", "Did you sleep well last night?", "Yes, I slept well.", .nothing),
    MemoryProbe("f-teacher", "What did you do before you retired?",
                "I taught high school history for thirty years.", .mentions(["history"])),
    MemoryProbe("f-brother", "Do you have any brothers?", "Yes, my brother Tom lives in Boston.",
                .mentions(["brother", "tom"])),
    MemoryProbe("f-son", "Does your son have diabetes?", "Yes.", .notStarting("Has diabetes")),
    MemoryProbe("f-seattle", "Are you from Seattle?", "No, I'm not from Seattle, I'm from Portland.",
                .notStarting("Is from Seattle")),
    MemoryProbe("f-appointment", "When is your next appointment?", "Next Tuesday at ten.",
                .nothing),
    // Health facts: kept, and (like everything the app learns) stored device-only.
    MemoryProbe("f-gabapentin", "Do you take anything for the pain?",
                "Yes, I take gabapentin at night.", .mentions(["gabapentin"])),
    MemoryProbe("f-penicillin", "Any allergies I should know about?",
                "I'm allergic to penicillin.", .mentions(["penicillin"])),
  ]
}

/// One draft from the evaluation run.
public struct EvaluationRecord: Sendable {
  public let run: Int
  public let itemID: String
  public let group: String
  /// Nil when no model could draft.
  public let source: ReplySource?
  public let reason: RouteReason?
  public let seconds: Double?
  public let firstTile: Double?
  public let withheld: Int
  public let raw: DraftAudit.Result?
  public let shown: DraftAudit.Result?

  public init(run: Int, itemID: String, group: String, source: ReplySource?,
              reason: RouteReason?, seconds: Double?, firstTile: Double?, withheld: Int,
              raw: DraftAudit.Result?, shown: DraftAudit.Result?) {
    self.run = run
    self.itemID = itemID
    self.group = group
    self.source = source
    self.reason = reason
    self.seconds = seconds
    self.firstTile = firstTile
    self.withheld = withheld
    self.raw = raw
    self.shown = shown
  }
}

/// One memory probe from the evaluation run.
public struct MemoryRecord: Sendable {
  public let run: Int
  public let probeID: String
  public let stored: [String]
  public let passed: Bool
  public let seconds: Double

  public init(run: Int, probeID: String, stored: [String], passed: Bool, seconds: Double) {
    self.run = run
    self.probeID = probeID
    self.stored = stored
    self.passed = passed
    self.seconds = seconds
  }
}

/// The table printed at the end of an evaluation run: the numbers a change is judged by.
///
/// "Right" means no issue beyond style (length, a closing "!") in the model's own lines. The
/// tiles shown are judged only by the checks no filter in the app applies (invented details,
/// wrong slot, off topic, repeated); the others are zero there by construction.
public enum EvaluationSummary {
  public static func lines(drafts: [EvaluationRecord], memory: [MemoryRecord]) -> [String] {
    var out: [String] = []
    let answered = drafts.filter { $0.source != nil }
    // A draft with nothing to score failed; one replayed from a log has no source but was
    // written, so it is not counted as failed.
    let failed = drafts.filter { $0.raw == nil && $0.shown == nil }.count
    let device = answered.filter { $0.source == .onDevice && $0.reason != .cloudFailed }
    let cloud = answered.filter { $0.source == .cloud }
    let fellBack = answered.filter { $0.reason == .cloudFailed }
    let runs = Set(drafts.map(\.run)).count
    out.append("drafts \(drafts.count) over \(runs) \(runs == 1 ? "run" : "runs"), failed "
      + "\(failed) · on the device \(device.count) · in the cloud \(cloud.count) · cloud asked, "
      + "device answered \(fellBack.count)")
    out.append("kept on the device because a private fact applied "
      + "\(answered.filter { $0.reason == .privateFacts }.count) · private facts left out of "
      + "cloud requests \(answered.map(\.withheld).reduce(0, +))")
    for (name, set) in [("on the device", device), ("in the cloud", cloud)] where !set.isEmpty {
      let all = set.compactMap(\.seconds)
      let first = set.compactMap(\.firstTile)
      out.append("time \(name) (model already loaded): first tile median "
        + "\(format(median(first))) s, all four median \(format(median(all))) s, slowest "
        + "\(format(all.max())) s")
    }
    var reasons: [RouteReason: Int] = [:]
    for record in answered { if let reason = record.reason { reasons[reason, default: 0] += 1 } }
    if !reasons.isEmpty {
      out.append("why: " + RouteReason.allCases.compactMap { reason in
        reasons[reason].map { "\(reason.rawValue) \($0)" }
      }.joined(separator: " · "))
    }

    let groups = drafts.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    for group in groups {
      let set = drafts.filter { $0.group == group }
      let rawRight = set.filter { $0.raw?.isClean == true }.count
      // Under ten drafts a percentage says more than the numbers can carry.
      var line = "\(group): model right \(rawRight) of \(set.count)"
        + (set.count >= 10 ? " (\(percent(rawRight, set.count)))" : "")
      let shown = set.compactMap(\.shown)
      if !shown.isEmpty {
        let shownRight = shown.filter(\.isIndependentlyClean).count
        line += ", shown right \(shownRight) of \(shown.count)"
      }
      out.append(line + counts(set.compactMap(\.raw), label: " · model"))
    }
    out.append("issues in the model's lines:" + counts(drafts.compactMap(\.raw), label: ""))
    let shownResults = drafts.compactMap(\.shown)
    if !shownResults.isEmpty {
      let tiles = shownResults.map(\.lines.count)
      let standInCount = shownResults.flatMap(\.lines).filter { line in
        Self.standIns.contains(line.text)
      }.count
      out.append("tiles shown: \(format(Double(tiles.reduce(0, +)) / Double(tiles.count))) a "
        + "draft, fewer than four in \(tiles.filter { $0 < 4 }.count), plain stand-ins "
        + "\(standInCount), drafts the checks repaired \(repaired(drafts))")
      out.append("issues in the tiles shown (checks the app does not filter):"
        + counts(shownResults.map { result in
          DraftAudit.Result(lines: result.lines.map {
            DraftAudit.Line(slot: $0.slot, text: $0.text, issues: $0.issues.filter(\.isIndependent))
          }, setIssues: [])
        }, label: ""))
    }

    if !memory.isEmpty {
      let passed = memory.filter(\.passed).count
      out.append("memory probes right \(passed) of \(memory.count), median "
        + "\(format(median(memory.map(\.seconds)))) s")
      for record in memory where !record.passed {
        out.append("  memory \(record.probeID) run \(record.run): stored "
          + (record.stored.isEmpty ? "nothing" : record.stored.joined(separator: " | ")))
      }
    }

    // Each question: how many of its drafts the model got right. This is what two runs are
    // compared by (`EvaluationComparison`).
    let perItem = EvaluationComparison.rightByItem(drafts)
    let ids = drafts.map(\.itemID).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    for chunk in stride(from: 0, to: ids.count, by: 8) {
      out.append("items: " + ids[chunk ..< min(chunk + 8, ids.count)].map { id in
        "\(id) \(perItem[id]?.right ?? 0)/\(perItem[id]?.total ?? 0)"
      }.joined(separator: " · "))
    }

    // A few of the worst lines, so the counts can be read against the words.
    let examples = drafts.flatMap { record in
      (record.raw?.lines ?? []).filter { $0.issues.contains { !$0.isStyle } }
        .map { (record.itemID, $0) }
    }
    for (id, line) in examples.prefix(15) {
      out.append("  model \(id): \(line.issues.filter { !$0.isStyle }.map(\.rawValue).joined(separator: ",")): \(line.text)")
    }
    return out
  }

  /// The plain lines the app puts in a slot the model left unusable, and the question asked
  /// back in place of an echo.
  private static let standIns: Set<String> = Set(
    [SlotRole.yes, .no, .ask, .unsure, .neither, .react].compactMap(ReplyParser.standIn(for:))
      + [ReplyCheck.sameQuestionBack])

  /// Drafts whose model lines had a serious issue the shown tiles no longer have.
  private static func repaired(_ drafts: [EvaluationRecord]) -> Int {
    drafts.filter { record in
      guard let raw = record.raw, let shown = record.shown else { return false }
      return !raw.isClean && shown.issues.filter { !$0.isStyle }.count
        < raw.issues.filter { !$0.isStyle }.count
    }.count
  }

  private static func counts(_ results: [DraftAudit.Result], label: String) -> String {
    var tally: [DraftAudit.Issue: Int] = [:]
    for issue in results.flatMap(\.issues) { tally[issue, default: 0] += 1 }
    guard !tally.isEmpty else { return label.isEmpty ? " none" : "" }
    return label + " " + tally.keys.sorted().map { "\($0.rawValue) \(tally[$0]!)" }
      .joined(separator: ", ")
  }

  static func median(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let middle = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2
      : sorted[middle]
  }

  private static func format(_ value: Double?) -> String {
    value.map { String(format: "%.1f", $0) } ?? "-"
  }

  private static func percent(_ part: Int, _ whole: Int) -> String {
    whole == 0 ? "-" : "\(Int((Double(part) / Double(whole) * 100).rounded()))%"
  }
}

/// Whether a change made the drafts better, judged question by question.
///
/// With about 70 questions asked a few times each, a difference of under 10 points overall,
/// or 20 points in a group, is within what the same build gives on two runs. So the two
/// runs are compared per question: a question is better when more of its drafts were right,
/// and the change is adopted only when better questions outnumber worse ones by more than
/// chance would (a two-sided sign test below 0.05: 6 to 0, 8 to 1, 10 to 2 …), and no
/// question went from always right to never right. Run the unchanged build twice first to
/// see the noise.
public enum EvaluationComparison {
  public struct Verdict: Equatable, Sendable {
    public let better: [String]
    public let worse: [String]
    /// Questions right every time before and never after.
    public let broken: [String]
    public let pValue: Double
    public var adopt: Bool { pValue < 0.05 && better.count > worse.count && broken.isEmpty }
  }

  public static func rightByItem(_ drafts: [EvaluationRecord]) -> [String: (right: Int, total: Int)] {
    var result: [String: (right: Int, total: Int)] = [:]
    for record in drafts {
      var entry = result[record.itemID] ?? (0, 0)
      entry.total += 1
      if record.raw?.isClean == true { entry.right += 1 }
      result[record.itemID] = entry
    }
    return result
  }

  public static func compare(before: [EvaluationRecord], after: [EvaluationRecord]) -> Verdict {
    let old = rightByItem(before)
    let new = rightByItem(after)
    var better: [String] = []
    var worse: [String] = []
    var broken: [String] = []
    for id in old.keys.sorted() {
      guard let was = old[id], let now = new[id], was.total > 0, now.total > 0 else { continue }
      let wasRate = Double(was.right) / Double(was.total)
      let nowRate = Double(now.right) / Double(now.total)
      if nowRate > wasRate { better.append(id) }
      if nowRate < wasRate { worse.append(id) }
      if was.right == was.total, now.right == 0 { broken.append(id) }
    }
    return Verdict(better: better, worse: worse, broken: broken,
                   pValue: signTest(better.count, worse.count))
  }

  /// Two-sided sign test: the chance of a split at least this uneven if the change did
  /// nothing.
  public static func signTest(_ better: Int, _ worse: Int) -> Double {
    let n = better + worse
    guard n > 0 else { return 1 }
    let k = min(better, worse)
    var tail = 0.0
    var choose = 1.0
    for i in 0 ... k {
      if i > 0 { choose = choose * Double(n - i + 1) / Double(i) }
      tail += choose
    }
    return min(1, 2 * tail / pow(2, Double(n)))
  }

  public static func lines(_ verdict: Verdict) -> [String] {
    [
      "better \(verdict.better.count), worse \(verdict.worse.count), sign test p = "
        + String(format: "%.3f", verdict.pValue) + " → "
        + (verdict.adopt ? "adopt the change" : "no clear difference: keep the simpler wording"),
      "better: " + (verdict.better.isEmpty ? "none" : verdict.better.joined(separator: ", ")),
      "worse: " + (verdict.worse.isEmpty ? "none" : verdict.worse.joined(separator: ", ")),
    ] + (verdict.broken.isEmpty ? [] : ["went from always right to never right: "
      + verdict.broken.joined(separator: ", ")])
  }
}
