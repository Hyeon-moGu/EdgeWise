import EdgewiseCore
import XCTest

final class ReplyRequestTests: XCTestCase {
  private let tea = MemoryFact(text: "Prefers tea over coffee.", tier: .shareable)
  private let emily = MemoryFact(text: "Has a daughter named Emily who visits on Sundays.",
                                 tier: .shareable)
  private let riluzole = MemoryFact(text: "Takes riluzole twice a day.", tier: .deviceOnly)

  private func asked(_ remark: String, kind: RemarkKind? = nil, direction: Direction? = nil,
                     hint: String? = nil, facts: [MemoryFact] = [],
                     pending: String? = nil) -> ReplyRequest {
    ReplyRequest(history: [Turn(speaker: .partner, text: remark)], pendingPartner: pending,
                 kind: kind ?? RemarkKind.classify(pending ?? remark), direction: direction,
                 hint: hint, facts: facts, avoid: [])
  }

  // MARK: - Wording

  func testTheClosingLineQuotesTheQuestionBeingAnswered() {
    XCTAssertEqual(
      asked("Hi. Do you want tea?").draft.reminder,
      "Give four replies the user could say to \"Do you want tea?\", numbered 1 to 4, one per "
        + "line: 1 says yes, 2 says no, 3 asks a new question about it, 4 is unsure or says "
        + "later. Each is a full sentence of 3 to 10 words.")
    XCTAssertEqual(
      asked("Do you want tea?", direction: .no).draft.reminder,
      "Give four different replies the user could say to \"Do you want tea?\", numbered 1 to "
        + "4, one per line, all of this kind: replies that decline or say no. Each is a full "
        + "sentence of 3 to 10 words.")
    // A photo is talked about, not answered.
    XCTAssertEqual(
      asked("A cafe menu.", kind: .scene).draft.reminder,
      "Give four replies the user could say, numbered 1 to 4, one per line: 1 and 2 are two "
        + "different comments on what the user sees, 3 asks a question about it, 4 asks for "
        + "something else. Each is a full sentence of 3 to 10 words.")
    XCTAssertEqual(asked("Do you want tea?", hint: "morning").draft.reminder,
                   HintExpansion.request(for: "morning", answering: "Do you want tea?"))
  }

  func testWhatIsStillBeingSaidIsTheRemarkAnswered() {
    let request = asked("Hello.", pending: "Do you want to go")
    XCTAssertEqual(request.remark, "Do you want to go")
    XCTAssertTrue(request.draft.reminder.contains("to \"Do you want to go\""))
  }

  func testAHintAnswersTheQuestionItWasTypedFor() {
    let bring = "What would you like me to bring from home?"
    let history = [Turn(speaker: .partner, text: bring),
                   Turn(speaker: .partner, text: "Take your time.")]
    let hinted = ReplyRequest(history: history, pendingPartner: nil, kind: .statement,
                              direction: nil, hint: "glasses", facts: [],
                              hintAnswers: HintExpansion.remark(answeredIn: history), avoid: [])
    XCTAssertEqual(hinted.remark, bring)
    XCTAssertEqual(hinted.draft.reminder, HintExpansion.request(for: "glasses", answering: bring))
    // Without it, and for every request that is not a hint, the last remark is answered.
    let plain = ReplyRequest(history: history, pendingPartner: nil, kind: .statement,
                             direction: nil, hint: nil, facts: [], hintAnswers: bring,
                             avoid: [])
    XCTAssertEqual(plain.remark, "Take your time.")
    XCTAssertEqual(asked(bring, hint: "glasses").draft.reminder,
                   HintExpansion.request(for: "glasses", answering: bring))
  }

  func testTheStyleLineFollowsTheInstructions() {
    XCTAssertEqual(DraftPrompt.instructions("Draft replies.", style: "Speaks briefly."),
                   "Draft replies.\nSpeaks briefly.")
    XCTAssertEqual(DraftPrompt.instructions("Draft replies.", style: nil), "Draft replies.")
  }

  // MARK: - Slots and facts

  func testTheSlotsFollowTheHintTheDirectionOrTheRemark() {
    XCTAssertEqual(asked("Do you want tea?").roles, RemarkKind.yesNo.roles)
    XCTAssertEqual(asked("Do you want tea?", direction: .askBack).roles,
                   Array(repeating: .ask, count: 4))
    XCTAssertEqual(asked("Do you want tea?", direction: .askBack, hint: "milk").roles,
                   Array(repeating: .hinted, count: 4))
  }

  func testAHintCarriesOnlyTheFactsAboutWhatItNames() {
    let facts = [tea, emily, riluzole]
    XCTAssertEqual(asked("Who is coming?", hint: "Emily", facts: facts).draft.facts, [emily])
    XCTAssertEqual(asked("Who is coming?", facts: facts).draft.facts, facts)
  }

  func testADraftIsUsableWithTwoRepliesOrOneHintedSentence() {
    let one = [Reply(text: "Yes.", role: .yes, slot: 0)]
    let two = one + [Reply(text: "No.", role: .no, slot: 1)]
    XCTAssertFalse(asked("Do you want tea?").isUsable(one))
    XCTAssertTrue(asked("Do you want tea?").isUsable(two))
    XCTAssertTrue(asked("Do you want tea?", hint: "milk").isUsable(one))
    XCTAssertFalse(asked("Do you want tea?", hint: "milk").isUsable([]))
  }

  func testRepliesFromADeviceOnlyFactOrAHintNamingOneArePrivate() {
    let fromFact = asked("Did you take it?", facts: [riluzole]).draft
    XCTAssertTrue(DraftPrompt.drawsOnPrivateFacts(fromFact, for: .device))
    // A request that may reach the cloud went without the fact.
    XCTAssertFalse(DraftPrompt.drawsOnPrivateFacts(fromFact, for: .cloud))
    let named = ReplyRequest(history: [], pendingPartner: nil, kind: .open, direction: nil,
                             hint: "riluzole", facts: [], hintNamesPrivateFact: true, avoid: [])
    XCTAssertTrue(DraftPrompt.drawsOnPrivateFacts(named.draft, for: .device))
    // Without a hint there is nothing typed to name a fact.
    let plain = ReplyRequest(history: [], pendingPartner: nil, kind: .open, direction: nil,
                             hint: nil, facts: [], hintNamesPrivateFact: true, avoid: [])
    XCTAssertFalse(plain.draft.hintNamesPrivateFact)
  }

  // MARK: - Photo

  func testThePhotoPromptLeavesOutLinesThatStayOnTheDevice() {
    let history = [
      Turn(speaker: .partner, text: "Did you take your medicine?"),
      Turn(speaker: .user, text: "Yes, I took my riluzole.", staysOnDevice: true),
      Turn(speaker: .partner, text: "What should we order?"),
    ]
    let prompt = DraftPrompt.photo(history: history)
    XCTAssertTrue(prompt.hasPrefix("Conversation so far:\nOther person: Did you take your "
      + "medicine?\nOther person: What should we order?\n\nThe user took this photo"))
    for fact in [riluzole.text, "riluzole", "ALS"] {
      XCTAssertFalse(prompt.contains(fact), fact)
    }
    XCTAssertTrue(prompt.hasSuffix("First person, at most 9 words each."))
  }

  func testThePhotoPromptWithNothingToShareIsTheRequestAlone() {
    let prompt = DraftPrompt.photo(history: [
      Turn(speaker: .user, text: "I typed this.", staysOnDevice: true),
    ])
    XCTAssertEqual(prompt, """
    The user took this photo to talk about what is in it with the person they are with. \
    Describe the photo in one sentence, then write four different things the user could say \
    about it: for example asking for something in it, commenting on it, or asking a question. \
    First person, at most 9 words each.
    """)
  }

  // MARK: - Where it ran

  func testTheSourceComesFromTheStepAndTheModelVersion() {
    XCTAssertEqual(ReplySource(after: .device, modelVersion: ""), .onDevice)
    XCTAssertEqual(ReplySource(after: .deviceThenCloud, modelVersion: "apple-on-device"),
                   .onDevice)
    XCTAssertEqual(ReplySource(after: .cloudThenDevice, modelVersion: "Apple"), .onDevice)
    XCTAssertEqual(ReplySource(after: .cloud, modelVersion: "gemini-3.5-flash-lite"), .cloud)
    XCTAssertEqual(ReplySource(after: .deviceThenCloud, modelVersion: ""), .cloud)
  }
}
