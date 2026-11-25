import EdgewiseCore
import Foundation
import XCTest

final class DraftAuditTests: XCTestCase {
  private let yesNo = RemarkKind.yesNo.roles

  private func issues(_ text: String, roles: [SlotRole], remark: String,
                      context: [String] = [], hint: String? = nil,
                      expecting expectations: DraftAudit.Expectations = .init())
    -> [[DraftAudit.Issue]] {
    DraftAudit.audit(raw: text, roles: roles, remark: remark, context: context, hint: hint,
                     expecting: expectations).lines.map(\.issues)
  }

  func testInventedDetailsAreCounted() {
    // Real lines from the device logs: the user never said when, or how often.
    let found = issues("""
    1. Yes, I took it twice.
    2. No, I forgot.
    3. Is it time for the next one?
    4. I'm not sure.
    """, roles: yesNo, remark: "Did you take your medicine?")
    XCTAssertEqual(found[0], [.invented])
    XCTAssertEqual(found[1], [])
    XCTAssertEqual(found[2], [])
    let known = DraftAudit.knownWords("Did you take your medicine?")
    XCTAssertEqual(DraftAudit.invented(in: "Yes, I took it after lunch.", known: known),
                   ["lunch"])
    XCTAssertEqual(DraftAudit.invented(in: "Let's ask Emily first.", known: known), ["Emily"])
    // A name that opens the sentence, found by the name tagger.
    XCTAssertTrue(DraftAudit.invented(in: "Tom is coming with us.", known: known)
      .contains("Tom"))
  }

  func testQuestionsAndOrdinaryWordsAreNotInvented() {
    let known = DraftAudit.knownWords(
      "Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home? "
        + "Loves the Seattle Mariners and watches every game.")
    for line in ["Let's go to the game on Sunday.", "I'd rather have lunch at home.",
                 "Yes, the Mariners, of course.", "I'm tired today, maybe tonight.",
                 "Is the TV on? I'm OK.", "Is the game at noon?", "Which one is fresh?",
                 "One moment, please.", "Oh God, what happened?",
                 "No, I’m busy, I’ll call later.", "Salad, it's healthy.",
                 "Birds singing, please.", "Pizza sounds good."] {
      XCTAssertEqual(DraftAudit.invented(in: line, known: known), [], line)
    }
  }

  func testAMeaningThatDoesNotFitItsSlotIsCounted() {
    let found = issues("""
    1. Not yet, I forgot.
    2. I would love to come.
    3. Can you remind me later?
    4. I'm not sure yet.
    """, roles: yesNo, remark: "Did you take your medicine?")
    XCTAssertEqual(found[0], [.wrongSlot])
    XCTAssertEqual(found[1], [.wrongSlot])
    let fine = issues("""
    1. Yes, I took it.
    2. Not yet, can you bring it?
    3. Is it time already?
    4. I'm not sure.
    """, roles: yesNo, remark: "Did you take your medicine?")
    XCTAssertEqual(fine.flatMap { $0 }, [])
    // "Do you mind …" swaps what yes and no mean, so it is left to `ReplyCheck`.
    XCTAssertEqual(issues("1. No, I don't mind.\n2. Yes, I do mind.\n3. Why?\n4. Maybe.",
                          roles: yesNo, remark: "Do you mind if I open the window?")[0], [])
  }

  func testAChoiceSlotMustNameItsOption() {
    let tea = DraftAudit.Expectations(options: ["tea", "coffee"])
    let found = issues("""
    1. Coffee, please.
    2. I want to go home.
    3. Is it fresh?
    4. Neither, thanks.
    """, roles: RemarkKind.choice.roles, remark: "Tea or coffee?", expecting: tea)
    XCTAssertEqual(found[0].filter { !$0.isStyle }, [.wrongSlot])
    XCTAssertEqual(found[1].filter { !$0.isStyle }, [.wrongSlot])
    let fine = issues("1. Tea, please.\n2. Coffee, please.\n3. Is it decaf?\n4. Water instead.",
                      roles: RemarkKind.choice.roles, remark: "Tea or coffee?", expecting: tea)
    XCTAssertEqual(fine.flatMap { $0 }.filter { !$0.isStyle }, [])
  }

  func testOffTopicAndRepeatedRepliesAreCounted() {
    let found = issues("""
    1. Yes, I need more tea.
    2. No, it's fine closed.
    3. Is it cold outside?
    4. Not right now.
    """, roles: yesNo, remark: "Should I open the window a little?",
      expecting: DraftAudit.Expectations(forbid: ["tea", "coffee"],
                                         avoid: ["Not right now."]))
    XCTAssertEqual(found[0], [.offTopic])
    XCTAssertEqual(found[3], [.repeated])
  }

  func testEchoesAreCountedAlsoTurnedRound() {
    let found = issues("""
    1. Yes, I did.
    2. Did I take my medicine?
    3. Did you take your medicine?
    4. I'm not sure.
    """, roles: yesNo, remark: "Did you take your medicine?")
    // In the NO slot the turned-round echo also refuses nothing.
    XCTAssertEqual(found[1], [.wrongSlot, .echo])
    XCTAssertEqual(found[2], [.echo])
  }

  func testAMissingLineIsAFormatProblem() {
    let result = DraftAudit.audit(raw: "1. Yes, please.\n2. No, thank you.", roles: yesNo,
                                  remark: "Tea?", context: [])
    XCTAssertEqual(result.setIssues, [.format])
    XCTAssertFalse(result.isClean)
  }

  func testShortAnswersAreStyleNotErrors() {
    let result = DraftAudit.audit(raw: "1. Tea.\n2. Coffee.\n3. Is it fresh?\n4. Something else.",
                                  roles: RemarkKind.choice.roles, remark: "Tea or coffee?",
                                  context: [],
                                  expecting: DraftAudit.Expectations(options: ["tea", "coffee"]))
    XCTAssertTrue(result.isClean)
    XCTAssertEqual(result.issues, [DraftAudit.Issue.length, .length, .length])
  }

  func testRepeatsAndAssistantWordingAreCounted() {
    let found = issues("""
    1. No, I cannot come.
    2. No, I will not come.
    3. As the user, I would say no.
    4. I cannot come, sorry.
    """, roles: Array(repeating: .no, count: 4), remark: "Do you want to come to dinner?")
    XCTAssertEqual(found[1], [.duplicate])
    XCTAssertEqual(found[2], [.assistantVoice])
  }

  func testHintSentencesAreCheckedForTheHint() {
    let found = issues("""
    1. Morning, I need rest in the morning.
    2. I can go in the morning.
    3. Morning I can come later.
    4. Morning.
    """, roles: Array(repeating: .hinted, count: 4),
      remark: "Do you want to come to the clinic with me tomorrow?", hint: "morning")
    XCTAssertEqual(found[0], [.hintGlued])
    XCTAssertEqual(found[1], [])
    XCTAssertEqual(found[2], [.hintGlued])
    XCTAssertEqual(found[3], [.hintOnly, .length])
    XCTAssertEqual(issues("1. I'd like to stay home.", roles: [.hinted],
                          remark: "Do you want to come?", hint: "morning")[0], [.hintMissing])
  }

  func testShownTilesAreJudgedOnlyByChecksTheAppDoesNotApply() {
    let shown = [Reply(text: "Yes, I took it twice.", role: .yes, slot: 0),
                 Reply(text: "Not yet. Can you bring it?", role: .no, slot: 1)]
    let result = DraftAudit.audit(shown: shown, remark: "Did you take your medicine?",
                                  context: [])
    XCTAssertFalse(result.isIndependentlyClean)
    XCTAssertTrue(DraftAudit.audit(shown: [shown[1]], remark: "Did you take your medicine?",
                                   context: []).isIndependentlyClean)
  }
}

final class EvaluationBankTests: XCTestCase {
  func testEveryRemarkIsReadAsTheKindItWasWrittenFor() {
    for item in EvaluationBank.items {
      XCTAssertEqual(RemarkKind.classify(item.remark), item.kind, item.id)
    }
  }

  func testIdsAreUnique() {
    let ids = EvaluationBank.items.map(\.id) + EvaluationBank.heldOut.map(\.id)
      + EvaluationBank.memoryProbes.map(\.id)
    XCTAssertEqual(Set(ids).count, ids.count)
  }

  func testTheHeldOutQuestionsAreNotInTheTuningBank() {
    let tuned = Set(EvaluationBank.items.map { $0.remark.lowercased() })
    for item in EvaluationBank.heldOut {
      XCTAssertFalse(tuned.contains(item.remark.lowercased()), item.remark)
    }
    // How the classifier reads sentences it was not written against. Printed, and held to a
    // floor only: no rule is to be added for one of these.
    let wrong = EvaluationBank.heldOut.filter { RemarkKind.classify($0.remark) != $0.kind }
    for item in wrong {
      print("[held-out] read as \(RemarkKind.classify(item.remark).rawValue), meant "
        + "\(item.kind.rawValue): \(item.remark)")
    }
    print("[held-out] kind right for \(EvaluationBank.heldOut.count - wrong.count) of "
      + "\(EvaluationBank.heldOut.count)")
    XCTAssertLessThanOrEqual(wrong.count, EvaluationBank.heldOut.count / 5)
  }

  func testEveryGroupIsCovered() {
    let groups = Set(EvaluationBank.items.map(\.group))
    XCTAssertEqual(groups, ["yesNo", "choice", "open", "statement", "early", "fourOfOne",
                            "different", "hint"])
    // Open questions about health bring a device-only fact, so the cloud is asked without
    // it. (A yes-or-no question brings only a fact it names: see `FactRanker.relevant`.)
    for remark in ["How are you feeling today?", "Where does it hurt?",
                   "Did you take your riluzole?"] {
      XCTAssertTrue(FactRanker.relevant(to: remark, in: EvaluationBank.profile)
        .contains { $0.tier == .deviceOnly }, remark)
    }
  }

  func testChoiceOptionsAndForbiddenWordsFitTheirRemarks() {
    for item in EvaluationBank.items where !item.options.isEmpty {
      XCTAssertEqual(item.options.count, 2, item.id)
      for option in item.options {
        XCTAssertTrue(item.remark.lowercased().contains(option), "\(item.id) \(option)")
      }
    }
    for item in EvaluationBank.items where !item.forbid.isEmpty {
      // A forbidden word in the remark itself would mark every good reply.
      for word in item.forbid {
        XCTAssertFalse(item.remark.lowercased().contains(word), "\(item.id) \(word)")
      }
    }
  }

  func testMemoryExpectations() {
    let fish = EvaluationBank.memoryProbes.first { $0.id == "f-fish" }!
    XCTAssertTrue(fish.passes(["Does not like fish anymore."]))
    XCTAssertTrue(fish.passes([]))
    XCTAssertFalse(fish.passes(["Likes fish."]))
    let daughter = EvaluationBank.memoryProbes.first { $0.id == "f-daughter" }!
    XCTAssertTrue(daughter.passes(["Has a daughter named Emily."]))
    XCTAssertFalse(daughter.passes([]))
    let tired = EvaluationBank.memoryProbes.first { $0.id == "f-tired" }!
    XCTAssertFalse(tired.passes(["Is tired."]))
  }

  func testTheSummaryCountsWhatHappened() {
    let clean = DraftAudit.Result(lines: [], setIssues: [])
    let bad = DraftAudit.audit(raw: "1. Yes, I took it twice.", roles: RemarkKind.yesNo.roles,
                               remark: "Did you take your medicine?", context: [])
    let drafts = [
      EvaluationRecord(run: 1, itemID: "a", group: "yesNo", source: .onDevice,
                       reason: .privateFacts, seconds: 1.2, firstTile: 0.6, withheld: 0,
                       raw: bad, shown: clean),
      EvaluationRecord(run: 1, itemID: "b", group: "different", source: .cloud,
                       reason: .askedForDifferent, seconds: 2.0, firstTile: 1.1, withheld: 2,
                       raw: clean, shown: clean),
      EvaluationRecord(run: 2, itemID: "a", group: "yesNo", source: nil, reason: nil,
                       seconds: nil, firstTile: nil, withheld: 0, raw: nil, shown: nil),
    ]
    let memory = [MemoryRecord(run: 1, probeID: "f-tired", stored: ["Is tired."], passed: false,
                               seconds: 0.5)]
    let text = EvaluationSummary.lines(drafts: drafts, memory: memory).joined(separator: "\n")
    XCTAssertTrue(text.contains("drafts 3 over 2 runs, failed 1"), text)
    XCTAssertTrue(text.contains("in the cloud 1"), text)
    XCTAssertTrue(text.contains("kept on the device because a private fact applied 1"), text)
    XCTAssertTrue(text.contains("private facts left out of cloud requests 2"), text)
    XCTAssertTrue(text.contains("yesNo: model right 0 of 2, shown right 1 of 1"), text)
    XCTAssertTrue(text.contains("format 1"), text)
    XCTAssertTrue(text.contains("invented 1"), text)
    XCTAssertTrue(text.contains("memory probes right 0 of 1"), text)
    XCTAssertTrue(text.contains("memory f-tired run 1: stored Is tired."), text)
    XCTAssertTrue(text.contains("items: a 0/2 · b 1/1"), text)
  }
}

final class EvaluationComparisonTests: XCTestCase {
  private func records(_ rights: [String: [Bool]]) -> [EvaluationRecord] {
    let clean = DraftAudit.Result(lines: [], setIssues: [])
    let bad = DraftAudit.Result(lines: [], setIssues: [.format])
    return rights.flatMap { id, runs in
      runs.enumerated().map { run, right in
        EvaluationRecord(run: run + 1, itemID: id, group: "g", source: .onDevice, reason: .usual,
                         seconds: 1, firstTile: 0.5, withheld: 0, raw: right ? clean : bad,
                         shown: nil)
      }
    }
  }

  func testTheSignTestMatchesTheRuleOfThumb() {
    XCTAssertLessThan(EvaluationComparison.signTest(6, 0), 0.05)
    XCTAssertLessThan(EvaluationComparison.signTest(8, 1), 0.05)
    XCTAssertLessThan(EvaluationComparison.signTest(10, 2), 0.05)
    XCTAssertGreaterThan(EvaluationComparison.signTest(5, 0), 0.05)
    XCTAssertGreaterThan(EvaluationComparison.signTest(7, 2), 0.05)
    XCTAssertEqual(EvaluationComparison.signTest(0, 0), 1)
  }

  func testAChangeIsAdoptedOnlyWhenClearlyBetterAndNothingBroke() {
    var before: [String: [Bool]] = [:]
    var after: [String: [Bool]] = [:]
    for index in 0 ..< 8 {
      before["q\(index)"] = [false, false, true]
      after["q\(index)"] = [true, true, true]
    }
    let verdict = EvaluationComparison.compare(before: records(before), after: records(after))
    XCTAssertEqual(verdict.better.count, 8)
    XCTAssertTrue(verdict.adopt)

    before["z"] = [true, true, true]
    after["z"] = [false, false, false]
    let broken = EvaluationComparison.compare(before: records(before), after: records(after))
    XCTAssertEqual(broken.broken, ["z"])
    XCTAssertFalse(broken.adopt)
  }
}

/// Scores the model lines in device logs. Skipped unless EVAL_LOGS names a folder:
///
///   EVAL_LOGS=/path/to/logs swift test --filter LoggedDraftAuditTests
///
/// It reads self-test logs and evaluation logs, and prints what the audit makes of every
/// draft, which is how the audit's own rules are checked against real output before they
/// are trusted. With EVAL_BEFORE and EVAL_AFTER naming two evaluation logs instead, it
/// compares them question by question (`EvaluationComparison`).
final class LoggedDraftAuditTests: XCTestCase {
  func testReplay() throws {
    guard let folder = ProcessInfo.processInfo.environment["EVAL_LOGS"] else {
      throw XCTSkip("Set EVAL_LOGS to a folder of device logs.")
    }
    let files = try FileManager.default.contentsOfDirectory(atPath: folder)
      .filter { $0.hasPrefix("selftest-") && $0.hasSuffix(".log") }.sorted()
    var drafts: [EvaluationRecord] = []
    for (run, file) in files.enumerated() {
      drafts += try selfTestDrafts(in: folder + "/" + file, run: run + 1)
    }
    for file in try FileManager.default.contentsOfDirectory(atPath: folder)
      .filter({ $0.hasPrefix("evaluate-") && $0.hasSuffix(".log") }).sorted() {
      drafts += try Self.evaluationDrafts(in: folder + "/" + file)
    }
    for line in EvaluationSummary.lines(drafts: drafts, memory: []) { print("[audit] \(line)") }
  }

  func testCompareTwoRuns() throws {
    let environment = ProcessInfo.processInfo.environment
    guard let before = environment["EVAL_BEFORE"], let after = environment["EVAL_AFTER"] else {
      throw XCTSkip("Set EVAL_BEFORE and EVAL_AFTER to two evaluation logs.")
    }
    let verdict = EvaluationComparison.compare(before: try Self.evaluationDrafts(in: before),
                                               after: try Self.evaluationDrafts(in: after))
    for line in EvaluationComparison.lines(verdict) { print("[compare] \(line)") }
  }

  /// Prints the tiles the app would show today for every draft in one evaluation log
  /// (EVAL_SHOWN), so a change to the checks can be read against real model text before the
  /// device is asked again: `EVAL_SHOWN=log swift test --filter testShownTiles`.
  func testShownTiles() throws {
    guard let path = ProcessInfo.processInfo.environment["EVAL_SHOWN"] else {
      throw XCTSkip("Set EVAL_SHOWN to an evaluation log.")
    }
    let text = try String(contentsOfFile: path, encoding: .utf8)
    var current: (item: EvaluationBank.Item, run: String)?
    var avoid: [String] = []
    for line in text.components(separatedBy: .newlines) {
      if let range = line.range(of: "[Eval] item ") {
        let parts = line[range.upperBound...].split(separator: " ")
        current = parts.first.flatMap { EvaluationBank.item(id: String($0)) }
          .map { ($0, parts.last.map(String.init) ?? "") }
        avoid = []
      } else if let range = line.range(of: "[Eval] avoid: ") {
        avoid = line[range.upperBound...].components(separatedBy: " | ")
      } else if let range = line.range(of: "[Eval] raw: "), let (item, run) = current {
        let raw = String(line[range.upperBound...]).replacingOccurrences(of: " ⏎ ", with: "\n")
        var roles = item.kind.roles
        var hint: String?
        if case let .hint(words) = item.mode {
          hint = words
          roles = Array(repeating: .hinted, count: 4)
        }
        if case let .direction(chosen) = item.mode {
          roles = Array(repeating: chosen.role, count: 4)
        }
        let facts = FactRanker.relevant(to: [item.remark, hint ?? ""].joined(separator: " "),
                                        in: EvaluationBank.profile)
        let context = hint == nil
          ? ReplyCheck.context(history: item.before, pendingPartner: item.remark, facts: facts)
          : nil
        let parsed = ReplyParser.parse(raw, roles: roles, echoOf: item.remark, excluding: avoid,
                                       context: context, complete: true)
        let shown = hint.map { HintExpansion.built(on: $0, from: parsed, complete: true) }
          ?? ReplyParser.filling(parsed, roles: roles)
        let tiles = (0 ..< 4).map { slot in
          shown.first { $0.slot == slot }?.text ?? (slot < shown.count && shown[slot].slot == nil
            ? shown[slot].text : "—")
        }
        print("[shown] \(item.id) \(run) | \(item.remark) | \(tiles.joined(separator: " | "))")
        current = nil
      }
    }
  }

  /// Self-test logs: each remark follows "[SelfTest] THEM:", the model text "[ReplyEngine]
  /// raw:", and earlier lines of the script are the history.
  private func selfTestDrafts(in path: String, run: Int) throws -> [EvaluationRecord] {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    var drafts: [EvaluationRecord] = []
    var remark: String?
    var history: [String] = []
    var hint: String?
    var direction: Direction?
    for line in text.components(separatedBy: .newlines) {
      if let range = line.range(of: "[SelfTest] THEM: ") {
        var rest = String(line[range.upperBound...])
        hint = nil
        direction = nil
        if let open = rest.range(of: " [", options: .backwards) {
          let tag = String(rest[open.upperBound...].dropLast())
          rest = String(rest[..<open.lowerBound])
          if tag.hasPrefix("hint: ") { hint = String(tag.dropFirst(6)) }
          if tag.hasPrefix("four of: ") { direction = Direction(rawValue: String(tag.dropFirst(9))) }
        }
        if let remark { history.append(remark) }
        remark = rest
      } else if let range = line.range(of: "[SelfTest] USER: ") {
        history.append(String(line[range.upperBound...]))
      } else if let range = line.range(of: "[ReplyEngine] raw"), let remark,
                let colon = line[range.upperBound...].range(of: ": ") {
        let raw = String(line[colon.upperBound...]).replacingOccurrences(of: " ⏎ ", with: "\n")
        let roles = hint != nil ? Array(repeating: SlotRole.hinted, count: 4)
          : direction.map { Array(repeating: $0.role, count: 4) } ?? RemarkKind.classify(remark).roles
        let context = history.suffix(6) + EvaluationBank.profile.map(\.text)
        let result = DraftAudit.audit(raw: raw, roles: roles, remark: remark,
                                      context: Array(context), hint: hint)
        let group = hint != nil ? "hint" : direction != nil ? "fourOfOne"
          : RemarkKind.classify(remark).rawValue
        drafts.append(EvaluationRecord(run: run, itemID: remark, group: group, source: nil,
                                       reason: nil, seconds: nil, firstTile: nil, withheld: 0,
                                       raw: result, shown: nil))
        for line in result.lines where line.issues.contains(where: { !$0.isStyle }) {
          print("[audit] \(line.issues.filter { !$0.isStyle }.map(\.rawValue).joined(separator: ",")): \(line.text)   <- \(remark)")
        }
      }
    }
    return drafts
  }

  /// Evaluation logs: each item is named by its id in `EvaluationBank` ("[Eval] item"),
  /// followed by the model text ("[Eval] raw:") and, for "Different replies", the replies
  /// turned down ("[Eval] avoid:").
  static func evaluationDrafts(in path: String) throws -> [EvaluationRecord] {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    var drafts: [EvaluationRecord] = []
    var current: (item: EvaluationBank.Item, run: Int)?
    var avoid: [String] = []
    for line in text.components(separatedBy: .newlines) {
      if let range = line.range(of: "[Eval] item ") {
        let parts = line[range.upperBound...].split(separator: " ")
        current = parts.first.flatMap { EvaluationBank.item(id: String($0)) }
          .map { ($0, Int(parts.last ?? "") ?? 0) }
        avoid = []
      } else if let range = line.range(of: "[Eval] avoid: ") {
        avoid = line[range.upperBound...].components(separatedBy: " | ")
      } else if let range = line.range(of: "[Eval] raw: "), let (item, run) = current {
        let raw = String(line[range.upperBound...]).replacingOccurrences(of: " ⏎ ", with: "\n")
        var hint: String?
        var roles = item.kind.roles
        if case let .hint(words) = item.mode {
          hint = words
          roles = Array(repeating: .hinted, count: 4)
        }
        if case let .direction(chosen) = item.mode {
          roles = Array(repeating: chosen.role, count: 4)
        }
        let facts = FactRanker.relevant(to: [item.remark, hint ?? ""].joined(separator: " "),
                                        in: EvaluationBank.profile)
        let result = DraftAudit.audit(raw: raw, roles: roles, remark: item.remark,
                                      context: item.before.map(\.text) + facts.map(\.text),
                                      hint: hint, expecting: item.expectations(avoiding: avoid))
        drafts.append(EvaluationRecord(run: run, itemID: item.id, group: item.group,
                                       source: nil, reason: nil, seconds: nil, firstTile: nil,
                                       withheld: 0, raw: result, shown: nil))
        current = nil
      }
    }
    return drafts
  }
}
