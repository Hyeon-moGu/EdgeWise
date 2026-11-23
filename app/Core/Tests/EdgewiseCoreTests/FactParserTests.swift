import EdgewiseCore
import XCTest

final class FactParserTests: XCTestCase {
  func testNoneMeansNothingToRemember() {
    XCTAssertEqual(FactParser.parse("none"), [])
    XCTAssertEqual(FactParser.parse("None.\n"), [])
  }

  func testPrivateTagMarksASensitiveFact() {
    let facts = FactParser.parse("[private] Takes riluzole twice a day.")
    XCTAssertEqual(facts, [.init(text: "Takes riluzole twice a day.", sensitive: true)])
  }

  func testTagsTheModelInventedAreRemovedAndNotSensitive() {
    // Seen on the on-device model: "[public] Tom is a brother."
    let facts = FactParser.parse("[public] Tom is a brother.")
    XCTAssertEqual(facts, [.init(text: "Tom is a brother.", sensitive: false)])
  }

  func testBulletsAreStrippedAndOnlyTwoFactsAreKept() {
    let facts = FactParser.parse("- Has a daughter named Emily.\n• Loves the Mariners.\n* Prefers tea.")
    XCTAssertEqual(facts.map(\.text), ["Has a daughter named Emily.", "Loves the Mariners."])
  }

  func testAFactTakenFromTheExchangeIsGrounded() {
    let source = "Do you still like going to the lake house in summer? Yes, I go every July with my brother Tom."
    XCTAssertTrue(FactParser.isGrounded("Goes to the lake house in July with brother Tom.", in: source))
    XCTAssertTrue(FactParser.isGrounded("Has a brother named Tom.", in: source))
  }

  func testAFactTheModelMadeUpIsNotGrounded() {
    // Seen on the on-device model for the same exchange.
    let source = "Do you still like going to the lake house in summer? Yes, I go every July with my brother Tom."
    XCTAssertFalse(FactParser.isGrounded("He has diabetes and takes insulin every day.", in: source))
    XCTAssertFalse(FactParser.isGrounded("Sarah is a nurse and works at the local hospital.", in: source))
  }

  // MARK: - What a fact may be drawn from

  func testAFactFromTheQuestionIsNotKeptWhenTheUserSaidNo() {
    // Every word of "likes the lake house" was said, but by the other person, and the user
    // disagreed.
    let question = "Do you still like going to the lake house in summer?"
    let source = FactParser.groundingSource(partner: question, spoken: "No.")
    XCTAssertFalse(FactParser.isGrounded("Likes going to the lake house in summer.", in: source))
    XCTAssertFalse(FactParser.isWorthMining(partner: question, spoken: "No."))
  }

  func testAgreeingLetsTheQuestionSupportAFact() {
    let question = "Is Emily your daughter?"
    let source = FactParser.groundingSource(partner: question, spoken: "Yes.")
    XCTAssertTrue(FactParser.isGrounded("Has a daughter named Emily.", in: source))
    XCTAssertTrue(FactParser.isWorthMining(partner: question, spoken: "Yes."))
  }

  func testAnAgreementThatIsTakenBackSupportsNothingFromTheQuestion() {
    let question = "Do you still like going to the lake house in summer?"
    for reply in ["Yes, but not anymore.", "Yeah, I used to.", "Sure, but I don't go now."] {
      let source = FactParser.groundingSource(partner: question, spoken: reply)
      XCTAssertFalse(FactParser.isGrounded("Likes going to the lake house in summer.", in: source),
                     reply)
    }
  }

  func testTheUsersOwnWordsAlwaysCount() {
    // A "no" followed by something the user states about themselves.
    let source = FactParser.groundingSource(partner: "Do you want coffee?",
                                            spoken: "No, I always drink green tea in the morning.")
    XCTAssertTrue(FactParser.isGrounded("Drinks green tea in the morning.", in: source))
    XCTAssertFalse(FactParser.isGrounded("Wants coffee.", in: source))
  }

  func testWhatCountsAsAgreeing() {
    for reply in ["Yes.", "Yeah, every July.", "Of course!", "I do.", "That’s right.", "Definitely."] {
      XCTAssertTrue(FactParser.affirms(reply), reply)
    }
    for reply in ["No.", "Not really.", "Maybe.", "I don't know.", "What time?", "Yes and no.",
                  "Okay.", ""] {
      XCTAssertFalse(FactParser.affirms(reply), reply)
    }
    // Words that only sometimes agree count when they stand alone, not when they start a
    // sentence about something else.
    for reply in ["Right.", "Sure, every week.", "Always!", "I am."] {
      XCTAssertTrue(FactParser.affirms(reply), reply)
    }
    for reply in ["Right now I'm tired.", "Always wanted to try it.", "I am tired.",
                  "Sure thing is hard to say."] {
      XCTAssertFalse(FactParser.affirms(reply), reply)
    }
  }

  func testShortRepliesWithNothingToLearnAreNotSentToAModel() {
    XCTAssertFalse(FactParser.isWorthMining(partner: "How was your day?", spoken: "Hm."))
    XCTAssertTrue(FactParser.isWorthMining(partner: "What do you like to do?", spoken: "Swimming."))
  }
}
