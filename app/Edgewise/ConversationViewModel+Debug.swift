import EdgewiseCore
import Foundation

// Debug-only test runs started by launch arguments: `-live`, `-partnerscript`, `-selftest`.
#if DEBUG
extension ConversationViewModel {
  /// Starts a conversation with a real person speaking, to test the whole path including the
  /// microphone. Listening starts at once, nod and shake answer, and what was heard, drafted
  /// and said is printed. Started with `-live`; `-live -access off` leaves choosing to taps
  /// or remote commands, so an empty camera view cannot answer.
  func startLiveTest() async {
    let arguments = ProcessInfo.processInfo.arguments
    let handsFree = arguments.firstIndex(of: "-access")
      .map { $0 + 1 < arguments.count && arguments[$0 + 1] == "off" } != true
    access.setMethod(.nodShake, remembered: false)
    access.setEnabled(handsFree, remembered: false)
    // `-live -askback` also tries the question offered after a yes or a no.
    access.setOffersQuestionBack(ProcessInfo.processInfo.arguments.contains("-askback"),
                                 remembered: false)
    ReplyEngine.logsRawOutput = true
    PartnerListener.logsResults = true
    logsLiveSession = true
    if !listener.isOn { await toggleListening() }
    print("[Live] READY, listening: \(listener.isOn), hands-free: \(access.isEnabled), "
      + "facts: \(memory.facts.count)")
  }

  /// Prints what the conversation screen shows, for remote test runs.
  func logState() {
    let route = source.map(ReplyEngine.name) ?? "none"
    print("[Remote] state: \(isThinking ? "thinking" : "idle"), route \(route), "
      + "reason \(routeReason?.rawValue ?? "-"), withheld \(withheldFacts), "
      + "hint \(hint ?? "-"), notice \(notice ?? "-")")
    for (index, reply) in replies.enumerated() {
      print("[Remote]   \(index + 1) slot \((reply.slot ?? -1) + 1) "
        + "\(reply.role?.title ?? "-"): \(reply.text)")
    }
  }

  func logHeard(_ text: String) {
    guard logsLiveSession else { return }
    print("[Live] HEARD: \(text)")
    scriptLineEnded = .now
  }

  /// Plays a scripted other person, to test the whole conversation without anyone speaking.
  /// Started with `-partnerscript`.
  ///
  /// Each fictional line arrives a few words at a time, as live listening delivers it, and
  /// the next line waits for the user's answer. Everything but the microphone takes the real
  /// path: early drafts, the final draft, the answer window, the countdown and speaking.
  func runPartnerScript() async {
    access.setMethod(.nodShake, remembered: false)
    access.setEnabled(true, remembered: false)
    let lines = [
      "Hi! Did you sleep well last night?",
      "Do you want to take your medicine now?",
      "Would you like tea or coffee this morning?",
      "Should I open the window a little?",
      "What would you like to watch tonight?",
      "Emily is coming over on Sunday.",
      "Are you feeling okay right now?",
      "Do you want to go outside after lunch?",
    ]
    print("[Script] \(lines.count) lines. Answer each with a nod (yes) or a shake (no).")
    try? await Task.sleep(for: .seconds(3))
    for (index, line) in lines.enumerated() {
      print("[Script] THEM \(index + 1)/\(lines.count): \(line)")
      // Live recognition delivers words in bursts with short gaps.
      let words = line.split(separator: " ").map(String.init)
      var shown = 0
      while shown < words.count {
        shown = min(words.count, shown + Int.random(in: 2 ... 3))
        partnerSpeaking(words.prefix(shown).joined(separator: " "))
        try? await Task.sleep(for: .milliseconds(Int.random(in: 450 ... 750)))
      }
      try? await Task.sleep(for: AppConfig.shared.endOfTurnPause)
      partnerSaid(line)
      scriptLineEnded = .now

      let deadline = ContinuousClock.now + .seconds(40)
      while turns.last?.speaker != .user, ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(200))
      }
      if turns.last?.speaker != .user {
        print("[Script] no answer within 40 s")
        scriptLineEnded = nil
      }
      // Let the answer be spoken, and leave a moment before the next line.
      while speaker.isSpeaking { try? await Task.sleep(for: .milliseconds(200)) }
      try? await Task.sleep(for: .seconds(2.5))
    }
    print("[Script] DONE")
  }

  /// Holds a fictional conversation with the real models and prints what comes back and how
  /// fast, to check prompt and routing changes. Started with `-selftest`.
  func runSelfTest() async {
    let family = [
      MemoryFact(text: "Has a daughter named Emily who visits on Sundays.", tier: .shareable),
      MemoryFact(text: "Loves the Seattle Mariners and watches every game.", tier: .shareable),
    ]
    let health = [
      MemoryFact(text: "Takes riluzole twice a day.", tier: .deviceOnly),
      MemoryFact(text: "Gets tired in the late afternoon.", tier: .deviceOnly),
    ]
    let script: [(line: String, facts: [MemoryFact], direction: Direction?, say: String?)] = [
      ("Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?", family, nil, "Let's go to the game!"),
      ("Great. Do you want me to get tickets near the front?", [], nil, nil),
      ("How was your day?", [], nil, "Pretty good, thanks."),
      ("How are you feeling this afternoon? Did you take your medicine?", health, nil, nil),
      ("The insurance company denied the wheelchair again.", [], nil, nil),
      ("I got the job!", [], nil, nil),
      ("What do you want for dinner?", [], nil, nil),
      ("Tea or coffee?", [], nil, "Coffee, please."),
      // The replies must be about the window and the TV, not the drinks before them.
      ("Should I open the window a little?", [], nil, nil),
      ("What would you like to watch tonight?", [], nil, nil),
      ("Do you want to come to dinner with us on Friday?", [], .no, nil),
    ]
    ReplyEngine.logsRawOutput = true
    ReplyEngine.hintsStayOnDevice = ProcessInfo.processInfo.arguments.contains("-hintdevice")
    let begin = ContinuousClock.now
    await engine.prepare()
    print("[SelfTest] session prepared in \(Self.seconds(since: begin)) s")

    var history: [Turn] = []
    for item in script {
      history.append(Turn(speaker: .partner, text: item.line))
      let kind = RemarkKind.classify(item.line)
      print("[SelfTest] THEM: \(item.line) [\(item.direction.map { "four of: \($0.rawValue)" } ?? kind.rawValue)]")
      let start = ContinuousClock.now
      var firstTile: String?
      do {
        let result = try await engine.suggest(
          history: history, pendingPartner: nil, kind: kind, direction: item.direction,
          facts: item.facts, avoid: []
        ) { _ in
          if firstTile == nil { firstTile = Self.seconds(since: start) }
        }
        print("[SelfTest]   \(result.source == .onDevice ? "on-device" : "cloud"): first tile \(firstTile ?? "-") s, all \(String(format: "%.1f", result.seconds)) s, withheld \(result.withheldFacts), reason \(result.reason.rawValue)")
        for reply in result.replies {
          print("[SelfTest]   \((reply.slot ?? -1) + 1) \(reply.role?.title ?? "-"): \(reply.text)")
        }
      } catch {
        print("[SelfTest]   FAILED: \(error)")
      }
      if let say = item.say {
        history.append(Turn(speaker: .user, text: say))
        print("[SelfTest] USER: \(say)")
      }
    }

    // Hints: the user types a word or two and the model writes the sentence around it.
    let hinted = [
      ("Do you want to come to the clinic with me tomorrow?", "morning"),
      ("What do you want for dinner?", "soup Emily"),
    ]
    for (line, hint) in hinted {
      history.append(Turn(speaker: .partner, text: line))
      print("[SelfTest] THEM: \(line) [hint: \(hint)]")
      do {
        let result = try await engine.suggest(
          history: history, pendingPartner: nil, kind: RemarkKind.classify(line),
          direction: nil, hint: hint, facts: family, avoid: []
        ) { _ in }
        print("[SelfTest]   \(result.source == .onDevice ? "on-device" : "cloud"): all \(String(format: "%.1f", result.seconds)) s, \(result.replies.count) built on the hint, reason \(result.reason.rawValue)")
        for reply in result.replies {
          print("[SelfTest]   \((reply.slot ?? -1) + 1) \(reply.role?.title ?? "-"): \(reply.text)")
        }
      } catch {
        print("[SelfTest]   FAILED: \(error)")
      }
    }

    let factStart = ContinuousClock.now
    let found = try? await engine.extractFacts(
      partner: "Do you still like going to the lake house in summer?",
      spoken: "Yes, I go every July with my brother Tom."
    )
    print("[SelfTest] memory: \(Self.seconds(since: factStart)) s -> \((found ?? []).map { ($0.sensitive ? "[private] " : "") + $0.text })")

    // Remarks whose kind takes more than their first word to read. They have a history of
    // their own so they do not change the drafts above.
    let kindLines = [
      "So what do you want for dinner?",
      "I'm fine. How about you?",
      "Why don't we go outside for a bit?",
      "Do you mind if I open the window?",
      "Can you tell me what you ate today?",
      "Tell me about your day.",
      "Want some water",
      "Sam, how are you feeling?",
    ]
    var kindHistory: [Turn] = []
    for line in kindLines {
      kindHistory.append(Turn(speaker: .partner, text: line))
      let kind = RemarkKind.classify(line)
      print("[SelfTest] THEM: \(line) [\(kind.rawValue)]")
      let start = ContinuousClock.now
      var firstTile: String?
      do {
        let result = try await engine.suggest(
          history: kindHistory, pendingPartner: nil, kind: kind, direction: nil,
          facts: [], avoid: []
        ) { _ in
          if firstTile == nil { firstTile = Self.seconds(since: start) }
        }
        let route = result.source == .onDevice ? "on-device" : "cloud"
        let all = String(format: "%.1f", result.seconds)
        print("[SelfTest]   \(route): first tile \(firstTile ?? "-") s, all \(all) s, "
          + "withheld \(result.withheldFacts)")
        for reply in result.replies {
          let label = "\((reply.slot ?? -1) + 1) \(reply.role?.title ?? "-")"
          print("[SelfTest]   \(label): \(reply.text)")
        }
      } catch {
        print("[SelfTest]   FAILED: \(error)")
      }
    }

    // Different replies: the user turned down the on-device draft, so the cloud is asked
    // first. The device-only fact must stay out of that request and be counted as withheld;
    // the tiles already shown were drafted with it, so they stay out too.
    let differentLine = "How are you feeling this afternoon? Did you take your medicine?"
    let differentHistory = [Turn(speaker: .partner, text: differentLine)]
    let differentKind = RemarkKind.classify(differentLine)
    print("[SelfTest] THEM: \(differentLine) [different replies]")
    do {
      let first = try await engine.suggest(
        history: differentHistory, pendingPartner: nil, kind: differentKind, direction: nil,
        facts: health, avoid: []
      ) { _ in }
      print("[SelfTest]   first draft: \(ReplyEngine.name(first.source)), reason "
        + "\(first.reason.rawValue): \(first.replies.map(\.text).joined(separator: " | "))")
      let start = ContinuousClock.now
      var firstTile: String?
      let different = try await engine.suggest(
        history: differentHistory, pendingPartner: nil, kind: differentKind, direction: nil,
        askedForDifferent: true, facts: health, avoid: first.replies.map(\.text)
      ) { _ in
        if firstTile == nil { firstTile = Self.seconds(since: start) }
      }
      print("[SelfTest]   \(ReplyEngine.name(different.source)): first tile \(firstTile ?? "-") s, "
        + "all \(String(format: "%.1f", different.seconds)) s, withheld "
        + "\(different.withheldFacts), reason \(different.reason.rawValue)")
      for reply in different.replies {
        print("[SelfTest]   \((reply.slot ?? -1) + 1) \(reply.role?.title ?? "-"): \(reply.text)")
      }
    } catch {
      print("[SelfTest]   FAILED: \(error)")
    }

    // What is learned from an answer: a no said in words, a yes to news about someone else,
    // how the user feels today, and a plain yes to a question about them.
    let probes = [
      ("Do you like fish?", "I don't like fish anymore."),
      ("My sister Ann is a nurse, did you know?", "Yes."),
      ("How are you feeling?", "I'm tired today."),
      ("Is Emily your daughter?", "Yes."),
      ("Did you sleep well last night?", "Yes, I slept well."),
      ("What did you do before you retired?", "I taught high school history for thirty years."),
    ]
    for (partner, spoken) in probes {
      print("[SelfTest] memory probe: \(partner) / \(spoken)")
      let probeStart = ContinuousClock.now
      let learned = try? await engine.extractFacts(partner: partner, spoken: spoken)
      let facts = (learned ?? []).map { ($0.sensitive ? "[private] " : "") + $0.text }
      print("[SelfTest] memory: \(Self.seconds(since: probeStart)) s -> \(facts)")
    }
    print("[SelfTest] DONE")
  }

  static func seconds(since start: ContinuousClock.Instant) -> String {
    let duration = ContinuousClock.now - start
    return String(format: "%.1f", Double(duration.components.seconds)
      + Double(duration.components.attoseconds) / 1e18)
  }
}
#endif
