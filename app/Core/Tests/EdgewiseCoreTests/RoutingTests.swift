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
  private let typed = ["I'd rather stay in.", "Not today, thanks."]
  /// Drafted on the device with the riluzole fact in front of the model.
  private let shownWithPrivateFact = ["Yes, I took my riluzole after lunch.", "Not yet."]

  private var history: [Turn] {
    (1 ... 8).map { Turn(speaker: $0.isMultiple(of: 2) ? .user : .partner, text: "Line \($0).") }
  }

  private func request(facts: [MemoryFact], avoid: [String] = [], hint: Bool = false)
    -> DraftRequest {
    DraftRequest(history: history, pendingPartner: nil, facts: facts, examples: typed,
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

  func testTheUsersOwnSentencesStayOnTheDevice() {
    for plan in allPlans {
      for step in plan.steps {
        let text = DraftPrompt.text(request(facts: [], hint: false), for: step, in: plan)
        XCTAssertEqual(text.contains("Not today, thanks."), !step.mayReachCloud, "\(plan) \(step)")
      }
    }
  }

  func testTheCloudGetsFourLinesAndTheDeviceSix() {
    func lines(_ text: String) -> Int {
      text.components(separatedBy: "\n").filter { $0.hasPrefix("Other person:")
        || $0.hasPrefix("The user said:") }.count
    }
    let usual = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                 privateFactsRelevant: false, askedForDifferent: false, hint: false)!
    XCTAssertEqual(lines(DraftPrompt.text(request(facts: []), for: usual.first, in: usual)), 6)
    XCTAssertEqual(lines(DraftPrompt.text(request(facts: []), for: .cloud, in: usual)), 4)

    let different = RoutePlan.decide(onDeviceAvailable: true, cloudAllowed: true,
                                     privateFactsRelevant: false, askedForDifferent: true,
                                     hint: false)!
    XCTAssertEqual(lines(DraftPrompt.text(request(facts: []), for: .cloudThenDevice,
                                          in: different)), 4)

    let noModel = RoutePlan.decide(onDeviceAvailable: false, cloudAllowed: true,
                                   privateFactsRelevant: false, askedForDifferent: false,
                                   hint: false)!
    XCTAssertEqual(lines(DraftPrompt.text(request(facts: []), for: noModel.first, in: noModel)), 4)

    for plan in allPlans {
      for step in plan.steps where step.mayReachCloud {
        XCTAssertLessThanOrEqual(lines(DraftPrompt.text(request(facts: []), for: step, in: plan)),
                                 DraftPrompt.deviceHistoryLines)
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
}
