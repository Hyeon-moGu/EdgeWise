import EdgewiseCore
import XCTest

final class RoutePlanTests: XCTestCase {
  private func plan(device: Bool = true, cloud: Bool = true, privateFacts: Bool = false,
                    different: Bool = false, hint: Bool = false) -> RoutePlan? {
    RoutePlan.decide(onDeviceAvailable: device, cloudAllowed: cloud,
                     privateFactsRelevant: privateFacts, askedForDifferent: different,
                     hint: hint)
  }

  func testAnOrdinaryDraftIsOnTheDeviceFirstThroughTheHybridModel() {
    XCTAssertEqual(plan(), RoutePlan(first: .deviceThenCloud, fallback: .cloud, reason: .usual))
  }

  func testAPrivateFactKeepsAnOrdinaryDraftOnTheDevice() {
    XCTAssertEqual(plan(privateFacts: true),
                   RoutePlan(first: .device, fallback: .cloud, reason: .privateFacts))
  }

  func testDifferentRepliesAndHintsAskTheCloudFirstAndFallBackToTheDevice() {
    XCTAssertEqual(plan(different: true),
                   RoutePlan(first: .cloudThenDevice, fallback: .device, reason: .askedForDifferent))
    XCTAssertEqual(plan(hint: true),
                   RoutePlan(first: .cloudThenDevice, fallback: .device, reason: .hint))
    // Also when a private fact is relevant: it is left out, and the screen says so.
    XCTAssertEqual(plan(privateFacts: true, different: true)?.first, .cloudThenDevice)
  }

  func testAHintThatTouchesAPrivateFactNeverLeavesTheDevice() {
    // "riluzole" typed as a hint names the fact even when the fact is left out.
    let made = plan(privateFacts: true, hint: true)
    XCTAssertEqual(made, RoutePlan(first: .device, fallback: nil, reason: .privateFacts))
    XCTAssertFalse(made?.steps.contains { $0.mayReachCloud } ?? true)
  }

  func testCloudOffNeverRoutesToTheCloud() {
    for privateFacts in [false, true] {
      for different in [false, true] {
        for hint in [false, true] {
          let made = plan(cloud: false, privateFacts: privateFacts, different: different,
                          hint: hint)
          XCTAssertEqual(made, RoutePlan(first: .device, fallback: nil, reason: .cloudOff))
          XCTAssertFalse(made?.steps.contains { $0.mayReachCloud } ?? true)
        }
      }
    }
    XCTAssertNil(plan(device: false, cloud: false))
  }

  func testWithoutAnOnDeviceModelTheSDKsHybridModelFallsBackToTheCloud() {
    XCTAssertEqual(plan(device: false),
                   RoutePlan(first: .deviceThenCloud, fallback: .cloud, reason: .noOnDeviceModel))
    XCTAssertEqual(plan(device: false, different: true)?.reason, .noOnDeviceModel)
  }

  func testTheReasonFollowsWhereTheRepliesActuallyCameFrom() {
    let usual = plan()!
    XCTAssertEqual(usual.reason(after: .deviceThenCloud, ranOn: .onDevice), .usual)
    XCTAssertEqual(usual.reason(after: .deviceThenCloud, ranOn: .cloud), .onDeviceFailed)
    XCTAssertEqual(usual.reason(after: .cloud, ranOn: .cloud), .onDeviceFailed)

    let different = plan(different: true)!
    XCTAssertEqual(different.reason(after: .cloudThenDevice, ranOn: .cloud), .askedForDifferent)
    XCTAssertEqual(different.reason(after: .cloudThenDevice, ranOn: .onDevice), .cloudFailed)
    XCTAssertEqual(different.reason(after: .device, ranOn: .onDevice), .cloudFailed)

    let privateFacts = plan(privateFacts: true)!
    XCTAssertEqual(privateFacts.reason(after: .device, ranOn: .onDevice), .privateFacts)
    XCTAssertEqual(privateFacts.reason(after: .cloud, ranOn: .cloud), .onDeviceFailed)

    let noModel = plan(device: false)!
    XCTAssertEqual(noModel.reason(after: .deviceThenCloud, ranOn: .cloud), .noOnDeviceModel)
  }

  func testEveryReasonButTheUsualOneExplainsItself() {
    for reason in RouteReason.allCases {
      XCTAssertEqual(reason.explanation == nil, reason == .usual, reason.rawValue)
    }
  }
}

final class DraftPromptTests: XCTestCase {
  private let riluzole = MemoryFact(text: "Takes riluzole twice a day.", tier: .deviceOnly)
  private let als = MemoryFact(text: "Was diagnosed with ALS two years ago.", tier: .deviceOnly)
  private let tea = MemoryFact(text: "Prefers tea over coffee.", tier: .shareable)
  /// Drafted on the device with the riluzole fact in front of the model.
  private let shownWithPrivateFact = ["Yes, I took my riluzole after lunch.", "Not yet."]

  private var history: [Turn] {
    (1 ... 8).map { Turn(speaker: $0.isMultiple(of: 2) ? .user : .partner, text: "Line \($0).") }
  }

  private func request(facts: [MemoryFact], avoid: [String] = [], hint: Bool = false)
    -> DraftRequest {
    DraftRequest(history: history, pendingPartner: nil, facts: facts,
                 avoid: avoid, reminder: "Give four replies.", isHint: hint)
  }

  private var allPlans: [RoutePlan] {
    var plans: [RoutePlan] = []
    for device in [true, false] {
      for privateFacts in [true, false] {
        for different in [true, false] {
          for hint in [true, false] {
            if let plan = RoutePlan.decide(onDeviceAvailable: device, cloudAllowed: true,
                                           privateFactsRelevant: privateFacts,
                                           askedForDifferent: different, hint: hint) {
              plans.append(plan)
            }
          }
        }
      }
    }
    return plans
  }

  func testDeviceOnlyFactsNeverAppearInACloudPrompt() {
    for plan in allPlans {
      for step in plan.steps where step.mayReachCloud {
        for hint in [false, true] {
          let text = DraftPrompt.text(request(facts: [riluzole, als, tea],
                                              avoid: shownWithPrivateFact, hint: hint),
                                      for: step, in: plan)
          XCTAssertFalse(text.contains("riluzole"), "\(plan) \(step)")
          XCTAssertFalse(text.contains("ALS"), "\(plan) \(step)")
          XCTAssertTrue(text.contains(tea.text), "\(plan) \(step)")
        }
      }
    }
  }

  func testWhatTheUserSaidFromAPrivateFactIsNotSentAsAConversationLine() {
    // The reply was drafted on the device from the riluzole fact and then said; a later
    // request to Gemini must not carry it as history.
    let said = [
      Turn(speaker: .partner, text: "Did you take your medicine?"),
      Turn(speaker: .user, text: "Yes, I took my riluzole this morning.", staysOnDevice: true),
      Turn(speaker: .partner, text: "Good. What do you want for dinner?"),
    ]
    let request = DraftRequest(history: said, pendingPartner: nil, facts: [tea],
                               reminder: "Give four replies.")
    for plan in allPlans {
      for step in plan.steps {
        let text = DraftPrompt.text(request, for: step, in: plan)
        XCTAssertEqual(text.contains("riluzole"), !step.mayReachCloud, "\(plan) \(step)")
        // What the other person said is still there, so the question can be answered.
        XCTAssertTrue(text.contains("What do you want for dinner?"), "\(plan) \(step)")
      }
    }
  }

  func testRejectedTilesDraftedWithPrivateFactsAreNotSent() {
    let plan = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                privateFactsRelevant: true, askedForDifferent: true, hint: false)!
    let text = DraftPrompt.text(request(facts: [riluzole, tea], avoid: shownWithPrivateFact),
                                for: plan.first, in: plan)
    XCTAssertFalse(text.contains("Yes, I took my"))
    XCTAssertFalse(text.contains("Do not repeat"))
    XCTAssertEqual(DraftPrompt.withheld(request(facts: [riluzole, tea]), for: plan.first), 1)
  }

  func testWithoutPrivateFactsTheCloudIsToldWhatNotToRepeat() {
    let plan = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                privateFactsRelevant: false, askedForDifferent: true, hint: false)!
    let text = DraftPrompt.text(request(facts: [tea], avoid: ["Not yet."]), for: plan.first,
                                in: plan)
    XCTAssertTrue(text.contains("Do not repeat these earlier suggestions: Not yet."))
  }

  func testWhatTheUserTypedIsNotSentAsAConversationLineToTheCloud() {
    let said = [
      Turn(speaker: .partner, text: "How are you today?"),
      Turn(speaker: .user, text: "My hands are worse this week.", staysOnDevice: true),
      Turn(speaker: .partner, text: "I'm sorry. Do you want tea?"),
    ]
    let request = DraftRequest(history: said, pendingPartner: nil, facts: [],
                               reminder: "Give four replies.")
    for plan in allPlans {
      for step in plan.steps {
        let text = DraftPrompt.text(request, for: step, in: plan)
        XCTAssertEqual(text.contains("My hands are worse"), !step.mayReachCloud, "\(plan) \(step)")
      }
    }
  }

  func testTheDeviceGetsTheRemarkAndTheExchangeBeforeIt() {
    func lines(_ text: String) -> [String] {
      text.components(separatedBy: "\n").filter { $0.hasPrefix("Other person:")
        || $0.hasPrefix("The user said:") }
    }
    let usual = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                 privateFactsRelevant: false, askedForDifferent: false, hint: false)!
    // Lines 1 to 8 with the user on the even ones; the remark being answered is the last.
    let asked = Array(history.dropLast())
    XCTAssertEqual(lines(DraftPrompt.text(DraftRequest(history: asked, pendingPartner: nil,
                                                       facts: [], reminder: "R"),
                                          for: usual.first, in: usual)),
                   ["Other person: Line 5.", "The user said: Line 6.", "Other person: Line 7."])
    // While the other person is still talking, their words so far are the third line.
    XCTAssertEqual(lines(DraftPrompt.text(DraftRequest(history: history,
                                                       pendingPartner: "Line 9 so far",
                                                       facts: [], reminder: "R"),
                                          for: usual.first, in: usual)),
                   ["Other person: Line 7.", "The user said: Line 8.",
                    "Other person: Line 9 so far"])
    XCTAssertEqual(lines(DraftPrompt.text(request(facts: []), for: .cloud, in: usual)).count, 4)

    let different = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                     privateFactsRelevant: false, askedForDifferent: true,
                                     hint: false)!
    XCTAssertEqual(lines(DraftPrompt.text(request(facts: []), for: .cloudThenDevice,
                                          in: different)).count, 4)

    let noModel = RoutePlan.decide(onDeviceAvailable: false, cloudAllowed: true,
                                   privateFactsRelevant: false, askedForDifferent: false,
                                   hint: false)!
    XCTAssertEqual(lines(DraftPrompt.text(request(facts: []), for: noModel.first, in: noModel))
      .count, 4)

    for plan in allPlans {
      for step in plan.steps {
        XCTAssertLessThanOrEqual(lines(DraftPrompt.text(request(facts: []), for: step, in: plan))
          .count, DraftPrompt.cloudHistoryLines)
      }
    }
  }

  func testTheDeviceSeesEverythingRelevant() {
    let plan = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                privateFactsRelevant: true, askedForDifferent: false, hint: false)!
    let text = DraftPrompt.text(request(facts: [riluzole, tea], avoid: ["Not yet."]),
                                for: .device, in: plan)
    XCTAssertTrue(text.contains("riluzole"))
    XCTAssertTrue(text.contains("The user wants different replies from these: Not yet."))
    XCTAssertTrue(text.hasSuffix("Give four replies."))
    XCTAssertEqual(DraftPrompt.withheld(request(facts: [riluzole, tea]), for: .device), 0)
  }

  func testAHintOnTheDeviceKeepsItsShortForm() {
    let plan = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: false,
                                privateFactsRelevant: false, askedForDifferent: false, hint: true)!
    let text = DraftPrompt.text(request(facts: [tea], avoid: ["Not yet."], hint: true),
                                for: .device, in: plan)
    XCTAssertFalse(text.contains("Not yet."))
    XCTAssertFalse(text.contains("Not today, thanks."))
    XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.hasPrefix("Other person:")
      || $0.hasPrefix("The user said:") }.count, 4)
  }

  func testOnlyARequestMeantForTheCloudIsToldNotToInvent() {
    let rule = "Do not add symptoms, medicines, people or events"
    let different = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                     privateFactsRelevant: false, askedForDifferent: true,
                                     hint: false)!
    XCTAssertEqual(different.first, .cloudThenDevice)
    XCTAssertTrue(DraftPrompt.text(request(facts: [tea]), for: different.first, in: different)
      .contains(rule))
    let usual = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                 privateFactsRelevant: false, askedForDifferent: false,
                                 hint: false)!
    XCTAssertEqual(usual.first, .deviceThenCloud)
    XCTAssertFalse(DraftPrompt.text(request(facts: [tea]), for: usual.first, in: usual)
      .contains(rule))
    let device = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                  privateFactsRelevant: true, askedForDifferent: false,
                                  hint: false)!
    XCTAssertFalse(DraftPrompt.text(request(facts: [tea]), for: .device, in: device)
      .contains(rule))
  }
}

final class HintPrivacyTests: XCTestCase {
  private let sample: [MemoryFact] = [
    MemoryFact(text: "Name is Sam, a retired high school history teacher.", tier: .shareable),
    MemoryFact(text: "Has a daughter named Emily who visits on Sundays.", tier: .shareable),
    MemoryFact(text: "Loves the Seattle Mariners and watches every game.", tier: .shareable),
    MemoryFact(text: "Prefers tea over coffee.", tier: .shareable),
    MemoryFact(text: "Was diagnosed with ALS two years ago.", tier: .deviceOnly),
    MemoryFact(text: "Takes riluzole twice a day.", tier: .deviceOnly),
    MemoryFact(text: "Gets tired in the late afternoon.", tier: .deviceOnly),
  ]

  /// The plan for a hint, with facts picked and narrowed as the app does: up to four for the
  /// remark and the hint, then up to two for the hint.
  private func plan(remark: String, hint: String, facts all: [MemoryFact])
    -> (plan: RoutePlan, request: DraftRequest) {
    let picked = FactRanker.relevant(to: remark + " " + hint, in: all)
    let request = DraftRequest(
      history: [Turn(speaker: .partner, text: remark)], pendingPartner: nil,
      facts: FactRanker.relevant(to: hint, in: picked, limit: 2),
      reminder: HintExpansion.request(for: hint, answering: remark), isHint: true,
      hintNamesPrivateFact: FactRanker.namesDeviceOnlyFact(hint, in: all))
    let plan = RoutePlan.decide(for: request, onDeviceAvailable: true, cloudAllowed: true,
                                askedForDifferent: false)!
    return (plan, request)
  }

  private func cloudPrompts(_ made: (plan: RoutePlan, request: DraftRequest)) -> [String] {
    made.plan.steps.filter(\.mayReachCloud).map {
      DraftPrompt.text(made.request, for: $0, in: made.plan)
    }
  }

  func testAHintNamingAPrivateFactLeftOutByTheLimitStaysOnTheDevice() {
    let dinner = sample + [
      MemoryFact(text: "Likes dinner at six.", tier: .shareable),
      MemoryFact(text: "Dinner is usually soup.", tier: .shareable),
      MemoryFact(text: "Eats dinner in the kitchen.", tier: .shareable),
      MemoryFact(text: "Wants pasta for dinner on Fridays.", tier: .shareable),
      MemoryFact(text: "Does not want fish for dinner.", tier: .shareable),
    ]
    let made = plan(remark: "What do you want for dinner tonight?", hint: "ALS", facts: dinner)
    XCTAssertFalse(made.request.hasPrivateFacts, "the limit is meant to have dropped the fact")
    XCTAssertEqual(made.plan, RoutePlan(first: .device, fallback: nil, reason: .privateFacts))
    XCTAssertTrue(cloudPrompts(made).isEmpty)
    XCTAssertFalse(cloudPrompts(made).contains { $0.contains("ALS") })
  }

  func testAHintNamingAPersonWithAPrivateFactStaysOnTheDevice() {
    let emily = sample + [
      MemoryFact(text: "Emily lives in Portland.", tier: .shareable),
      MemoryFact(text: "Emily works as a nurse.", tier: .shareable),
      MemoryFact(text: "Emily is going through a divorce.", tier: .deviceOnly),
    ]
    let made = plan(remark: "What do you want for dinner?", hint: "Emily", facts: emily)
    XCTAssertEqual(made.plan, RoutePlan(first: .device, fallback: nil, reason: .privateFacts))
    XCTAssertTrue(cloudPrompts(made).isEmpty)
  }

  func testAHintNamingNoPrivateFactAsksTheCloudFirst() {
    let made = plan(remark: "Do you want to come to the clinic with me tomorrow?",
                    hint: "morning", facts: sample)
    XCTAssertFalse(made.request.touchesPrivateFacts)
    XCTAssertEqual(made.plan, RoutePlan(first: .cloudThenDevice, fallback: .device,
                                        reason: .hint))
    XCTAssertFalse(cloudPrompts(made).contains { prompt in
      ["ALS", "riluzole", "tired"].contains { prompt.contains($0) }
    })
  }

  func testOnlyDeviceOnlyFactsCountAsNamed() {
    XCTAssertTrue(FactRanker.namesDeviceOnlyFact("riluzole", in: sample))
    XCTAssertTrue(FactRanker.namesDeviceOnlyFact("ALS", in: sample))
    XCTAssertFalse(FactRanker.namesDeviceOnlyFact("Emily", in: sample))
    XCTAssertFalse(FactRanker.namesDeviceOnlyFact("morning", in: sample))
  }

  func testRepliesShownFromAPrivateHintAreNotNamedToTheCloud() {
    let remark = "Is there anything you need from the pharmacy?"
    var shown = ShownReplies()
    shown.record(["I need more riluzole, please.", "Is my riluzole ready?"], askedForMore: false,
                 drawOnPrivateFacts: true)
    // More, then Yes: the hint is gone, the replies it brought are still to be avoided.
    let asked = ReplyRequest(history: [Turn(speaker: .partner, text: remark)],
                             pendingPartner: nil, kind: .yesNo, direction: .yes, hint: nil,
                             facts: FactRanker.relevant(to: remark, in: sample),
                             avoid: shown.toAvoid(askedForMore: true),
                             avoidDrawsOnPrivateFacts: shown.drawOnPrivateFacts)
    let plan = RoutePlan.decide(for: asked.draft, onDeviceAvailable: true, cloudAllowed: true,
                                askedForDifferent: false)!
    for step in plan.steps where step.mayReachCloud {
      XCTAssertFalse(DraftPrompt.text(asked.draft, for: step, in: plan).contains("riluzole"))
    }
    XCTAssertTrue(DraftPrompt.text(asked.draft, for: .device, in: plan).contains("riluzole"))
  }

  func testAPrivateHintStaysOnTheDeviceWhenHintsAreDraftedLikeOtherRequests() {
    let request = DraftRequest(history: [Turn(speaker: .partner, text: "What do you need?")],
                               pendingPartner: nil, facts: [], reminder: "riluzole",
                               isHint: true, hintNamesPrivateFact: true)
    for different in [false, true] {
      XCTAssertEqual(RoutePlan.decide(for: request, onDeviceAvailable: true, cloudAllowed: true,
                                      askedForDifferent: different, hintAsksCloudFirst: false),
                     RoutePlan(first: .device, fallback: nil, reason: .privateFacts))
    }
  }

  func testADeviceOnlyDraftThatSawAPrivateLineIsPrivateToo() {
    // With the cloud off, the device sees a line said from a private fact and can repeat it.
    let history = [
      Turn(speaker: .partner, text: "Did you take your medicine?"),
      Turn(speaker: .user, text: "Yes, I took my riluzole.", staysOnDevice: true),
      Turn(speaker: .partner, text: "Okay. Anything else you need?"),
    ]
    let request = DraftRequest(history: history, pendingPartner: nil, facts: [], reminder: "")
    XCTAssertTrue(DraftPrompt.drawsOnPrivateFacts(request, for: .device))
    XCTAssertFalse(DraftPrompt.drawsOnPrivateFacts(request, for: .deviceThenCloud))
    let avoided = DraftRequest(history: [], pendingPartner: nil, facts: [],
                               avoid: ["I need more riluzole."], avoidDrawsOnPrivateFacts: true,
                               reminder: "")
    XCTAssertTrue(DraftPrompt.drawsOnPrivateFacts(avoided, for: .device))
    XCTAssertFalse(DraftPrompt.drawsOnPrivateFacts(avoided, for: .cloud))
  }
}
