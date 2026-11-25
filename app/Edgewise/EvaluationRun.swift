#if DEBUG
  import Foundation
  import UIKit

  /// Asks the real models the fixed questions of `EvaluationBank` several times, scores every
  /// draft with `DraftAudit`, and prints the summary table after each run and at the end.
  /// Started with `-evaluate [-runs N]` (`tools/device.sh evaluate`). Every line is
  /// fictional.
  ///
  /// The raw model text is printed after each item ("[Eval] raw:"), so a log can be scored
  /// again on the Mac after the audit's rules change, and two logs compared question by
  /// question (`LoggedDraftAuditTests`).
  @MainActor
  enum EvaluationRun {
    static func run(engine: ReplyEngine, runs: Int) async {
      // The style learned from what was typed on this iPad would make two runs differ for
      // reasons the bank does not control.
      engine.setStyle(summary: nil)
      ReplyEngine.hintsStayOnDevice = ProcessInfo.processInfo.arguments.contains("-hintdevice")
      ReplyEngine.usesTrialWording = ProcessInfo.processInfo.arguments.contains("-trialwording")
      await engine.prepare()
      let config = AppConfig.shared
      print("[Eval] START \(runs) \(runs == 1 ? "run" : "runs"), "
        + "\(EvaluationBank.items.count) questions, \(EvaluationBank.memoryProbes.count) memory "
        + "probes · \(UIDevice.current.model), iPadOS \(UIDevice.current.systemVersion) · "
        + "on-device model \(engine.onDeviceAvailable ? "yes" : "no") · cloud "
        + "\(engine.cloudAllowed ? config.cloudModelName : "off") · request wording "
        + "\(ReplyEngine.requestFingerprint)"
        + (config.replyInstructions != nil ? " · instructions from Remote Config" : "")
        + (ReplyEngine.hintsStayOnDevice ? " · hints on the device first" : "")
        + (ReplyEngine.usesTrialWording ? " · trial wording" : "")
        + " · style profile cleared, model loaded before timing")
      var drafts: [EvaluationRecord] = []
      var memory: [MemoryRecord] = []
      // `-heldout`: the questions nothing was tuned on, read once (see `EvaluationBank`).
      let heldOut = ProcessInfo.processInfo.arguments.contains("-heldout")
      if heldOut { print("[Eval] held-out bank, \(EvaluationBank.heldOut.count) questions") }
      for run in 1 ... max(runs, 1) {
        for item in heldOut ? EvaluationBank.heldOut : EvaluationBank.items {
          drafts.append(await draft(item, run: run, engine: engine))
        }
        for probe in heldOut ? [] : EvaluationBank.memoryProbes {
          memory.append(await learn(probe, run: run, engine: engine))
        }
        // A table after every run, so a hang late in the evaluation does not lose it all.
        if run < runs {
          for line in EvaluationSummary.lines(drafts: drafts, memory: memory).prefix(14) {
            print("[Eval] after run \(run): \(line)")
          }
        }
      }
      print("[Eval] SUMMARY")
      for line in EvaluationSummary.lines(drafts: drafts, memory: memory) {
        print("[Eval] \(line)")
      }
      print("[Eval] DONE")
    }

    private static func draft(_ item: EvaluationBank.Item, run: Int, engine: ReplyEngine) async
      -> EvaluationRecord {
      // Drafted early, the remark is what the other person has said so far.
      let history = item.pending ? item.before
        : item.before + [Turn(speaker: .partner, text: item.remark)]
      let pending = item.pending ? item.remark : nil
      let kind = RemarkKind.classify(item.remark)
      var hint: String?
      var direction: Direction?
      if case let .hint(words) = item.mode { hint = words }
      if case let .direction(chosen) = item.mode { direction = chosen }
      // Picked the way the app picks them (`MemoryStore.relevant`).
      let facts = FactRanker.relevant(to: [item.remark, hint ?? ""].joined(separator: " "),
                                      in: EvaluationBank.profile)
      let failed = EvaluationRecord(run: run, itemID: item.id, group: item.group, source: nil,
                                    reason: nil, seconds: nil, firstTile: nil, withheld: 0,
                                    raw: nil, shown: nil)

      print("[Eval] item \(item.id) run \(run)")
      if kind != item.kind { print("[Eval]   read as \(kind.rawValue), meant \(item.kind.rawValue)") }
      var avoid: [String] = []
      if item.mode == .different {
        // The draft the user turned down. Without it there is nothing to differ from, so the
        // item counts as failed rather than as an ordinary draft.
        let firstDraft = try? await engine.suggest(history: history, pendingPartner: pending,
                                                   kind: kind, direction: nil, facts: facts,
                                                   avoid: [], onPartial: { _ in })
        guard let first = firstDraft else {
          print("[Eval]   FAILED: the first draft failed")
          return failed
        }
        avoid = first.replies.map(\.text)
        print("[Eval] avoid: \(avoid.joined(separator: " | "))")
      }

      let start = ContinuousClock.now
      var firstTile: Double?
      do {
        let result = try await engine.suggest(
          history: history, pendingPartner: pending, kind: kind, direction: direction,
          hint: hint, askedForDifferent: item.mode == .different, facts: facts, avoid: avoid
        ) { _ in
          if firstTile == nil { firstTile = seconds(since: start) }
        }
        // After a fallback the first tile may have come from the attempt that was dropped.
        if [.onDeviceFailed, .cloudFailed].contains(result.reason) { firstTile = nil }
        let roles = hint != nil ? Array(repeating: SlotRole.hinted, count: 4)
          : direction.map { Array(repeating: $0.role, count: 4) } ?? kind.roles
        // Only what this request carried: a cloud draft is not given the device-only facts.
        let context = item.before.map(\.text) + result.sentFacts
        let expectations = item.expectations(avoiding: avoid)
        let raw = DraftAudit.audit(raw: result.rawText, roles: roles, remark: item.remark,
                                   context: context, hint: hint, expecting: expectations)
        let shown = DraftAudit.audit(shown: result.replies, remark: item.remark,
                                     context: context, hint: hint, expecting: expectations)
        print("[Eval] raw: \(result.rawText.replacingOccurrences(of: "\n", with: " ⏎ "))")
        print("[Eval]   \(ReplyEngine.name(result.source)) \(result.reason.rawValue) "
          + String(format: "%.1f s, first tile %@ s, ", result.seconds,
                   firstTile.map { String(format: "%.1f", $0) } ?? "-")
          + "withheld \(result.withheldFacts) · model \(describe(raw.issues)) · shown "
          + describe(shown.issues.filter(\.isIndependent)))
        for line in raw.lines where line.issues.contains(where: { !$0.isStyle }) {
          print("[Eval]     \(line.issues.filter { !$0.isStyle }.map(\.rawValue).joined(separator: ",")): \(line.text)")
        }
        return EvaluationRecord(run: run, itemID: item.id, group: item.group,
                                source: result.source, reason: result.reason,
                                seconds: result.seconds, firstTile: firstTile,
                                withheld: result.withheldFacts, raw: raw, shown: shown)
      } catch {
        print("[Eval]   FAILED: \(error)")
        return failed
      }
    }

    private static func learn(_ probe: EvaluationBank.MemoryProbe, run: Int,
                              engine: ReplyEngine) async -> MemoryRecord {
      let start = ContinuousClock.now
      let found = (try? await engine.extractFacts(partner: probe.partner,
                                                  spoken: probe.spoken)) ?? []
      let stored = found.map(\.text)
      let record = MemoryRecord(run: run, probeID: probe.id, stored: stored,
                                passed: probe.passes(stored), seconds: seconds(since: start))
      print("[Eval] memory \(probe.id) run \(run): \(record.passed ? "right" : "WRONG"), "
        + (stored.isEmpty ? "nothing stored" : stored.joined(separator: " | ")))
      return record
    }

    private static func describe(_ issues: [DraftAudit.Issue]) -> String {
      let serious = issues.filter { !$0.isStyle }
      return serious.isEmpty ? "right" : serious.map(\.rawValue).joined(separator: ",")
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
      let duration = ContinuousClock.now - start
      return Double(duration.components.seconds)
        + Double(duration.components.attoseconds) / 1e18
    }
  }
  /// Writes the question back for fictional yes-or-no exchanges, to check the wording of
  /// `QuestionBack` on the device. Started with `-questionback`.
  @MainActor
  enum QuestionBackTrial {
    static let pairs: [(remark: String, answer: String)] = [
      ("Are you in pain right now?", "No, I am not in pain."),
      ("Are you in pain right now?", "Yes, I am in pain."),
      ("Did you take your medicine this morning?", "Yes, I took it this morning."),
      ("Did you take your medicine this morning?", "No, I did not take it."),
      ("Did the doctor come by today?", "No, the doctor did not come."),
      ("Did you sleep well last night?", "Yes, I slept well."),
      ("Do you want me to call the nurse?", "No, I do not need her."),
      ("Should I open the window a little?", "Yes, please open it."),
      ("Is Emily coming on Sunday?", "Yes, she is coming."),
      ("Are you warm enough?", "No, I am cold."),
      ("Do you want some water?", "Yes, please."),
      ("Did you like the soup?", "No, it was too salty."),
    ]

    static func run(engine: ReplyEngine) async {
      ReplyEngine.logsRawOutput = true
      await engine.prepare()
      print("[QB] START \(pairs.count) exchanges")
      for pair in pairs {
        let start = ContinuousClock.now
        let question = try? await engine.questionBack(remark: pair.remark, answer: pair.answer)
        let elapsed = ContinuousClock.now - start
        let seconds = Double(elapsed.components.seconds)
          + Double(elapsed.components.attoseconds) / 1e18
        print("[QB] \(pair.remark) | \(pair.answer) -> \(question ?? "(none)") "
          + String(format: "%.1f s", seconds))
      }
      print("[QB] DONE")
    }
  }
#endif
