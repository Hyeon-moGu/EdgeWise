import EdgewiseCore
import XCTest

final class ConversationRulesTests: XCTestCase {
  // MARK: - Draft keys

  func testADraftIsKeptForTheSameWordingAndKind() {
    XCTAssertEqual(RemarkKind.draftKey("Do you want tea?"), RemarkKind.draftKey("do you want TEA"))
    XCTAssertEqual(RemarkKind.draftKey("Do you want tea?"), "do you want tea|yesNo")
    // More words, or the same words read as another kind, need a new draft.
    XCTAssertNotEqual(RemarkKind.draftKey("Do you want tea?"),
                      RemarkKind.draftKey("Do you want tea or coffee?"))
    XCTAssertNotEqual(RemarkKind.draftKey("You took your medicine."),
                      RemarkKind.draftKey("You took your medicine?"))
  }

  // MARK: - Lines that stay on the device

  private let drafted = Reply(text: "Yes, I took it.", role: .yes, slot: 0)

  func testAnOrdinaryPickedReplyMayBeSent() {
    XCTAssertFalse(Turn.staysOnDevice(picking: drafted, draftedWithPrivateFacts: false,
                                      followUp: nil, after: nil))
    XCTAssertFalse(Turn.staysOnDevice(picking: Reply(text: "Morning works.", role: .hinted),
                                      draftedWithPrivateFacts: false, followUp: nil, after: nil))
  }

  func testRecalledAndPrivatelyDraftedRepliesStayOnTheDevice() {
    XCTAssertTrue(Turn.staysOnDevice(picking: Reply(text: "After lunch.", role: .usual),
                                     draftedWithPrivateFacts: false, followUp: nil, after: nil))
    XCTAssertTrue(Turn.staysOnDevice(picking: drafted, draftedWithPrivateFacts: true,
                                     followUp: nil, after: nil))
  }

  func testAQuestionBackFollowsItsAnswer() {
    let question = Reply(text: "Did you bring my glasses?", role: .ask, slot: 2)
    let privateAnswer = Turn(speaker: .user, text: "Yes, I took my riluzole.",
                             staysOnDevice: true)
    let plainAnswer = Turn(speaker: .user, text: "Yes, I did.")
    XCTAssertTrue(Turn.staysOnDevice(picking: question, draftedWithPrivateFacts: false,
                                     followUp: question, after: privateAnswer))
    XCTAssertFalse(Turn.staysOnDevice(picking: question, draftedWithPrivateFacts: false,
                                      followUp: question, after: plainAnswer))
    // Another tile with no question back on offer.
    XCTAssertFalse(Turn.staysOnDevice(picking: question, draftedWithPrivateFacts: false,
                                      followUp: nil, after: privateAnswer))
  }

  // MARK: - What is mined for facts

  func testTypedWordsAreMinedInFull() {
    XCTAssertEqual(FactParser.toMine("My son lives in Ohio.", typed: true,
                                     answering: "Where does your son live?"),
                   "My son lives in Ohio.")
  }

  func testAPickedTileOnlyConfirmsWhatWasAsked() {
    XCTAssertEqual(FactParser.toMine("Yes, every Sunday.", typed: false,
                                     answering: "Does Emily visit on Sundays?"), "Yes.")
    XCTAssertNil(FactParser.toMine("No, not anymore.", typed: false,
                                   answering: "Does Emily visit on Sundays?"))
    // After an open question or a choice a yes confirms nothing.
    XCTAssertNil(FactParser.toMine("Yes, the soup.", typed: false,
                                   answering: "What do you want for dinner?"))
    XCTAssertNil(FactParser.toMine("Yes, tea.", typed: false,
                                   answering: "Do you want tea or coffee?"))
  }
}
