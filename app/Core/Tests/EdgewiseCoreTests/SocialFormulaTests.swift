import EdgewiseCore
import XCTest

final class SocialFormulaTests: XCTestCase {
  private func first(_ remark: String) -> String? { SocialFormula.replies(to: remark).first }

  func testGreetings() {
    XCTAssertEqual(SocialFormula.replies(to: "Good morning!"),
                   ["Good morning.", "It's good to see you."])
    XCTAssertEqual(first("Good morning, Sam!"), "Good morning.")
    XCTAssertEqual(first("Oh, good afternoon."), "Good afternoon.")
    XCTAssertEqual(first("Hi!"), "Hello.")
    XCTAssertEqual(first("Hello there"), "Hello.")
    XCTAssertEqual(first("Morning"), "Good morning.")
    XCTAssertEqual(SocialFormula.replies(to: "Good night, sleep well."),
                   ["Good night.", "Sleep well."])
  }

  func testThanksAndGoodbyes() {
    XCTAssertEqual(SocialFormula.replies(to: "Thanks for listening to me."),
                   ["You're welcome.", "Anytime."])
    XCTAssertEqual(first("Thank you so much."), "You're welcome.")
    XCTAssertEqual(first("See you tomorrow!"), "See you tomorrow.")
    XCTAssertEqual(first("See you on Sunday, Dad."), "See you on Sunday.")
    XCTAssertEqual(first("See you, Sam."), "See you.")
    XCTAssertEqual(first("Bye!"), "Goodbye.")
    XCTAssertEqual(first("Take care."), "You too.")
    XCTAssertEqual(first("Have a good night."), "You too.")
  }

  func testAffectionAndOccasions() {
    XCTAssertEqual(first("I love you."), "I love you too.")
    XCTAssertEqual(first("Love you so much, Dad."), "I love you too.")
    XCTAssertEqual(first("I missed you."), "I missed you too.")
    XCTAssertEqual(first("Happy birthday!"), "Thank you.")
    XCTAssertEqual(first("Happy New Year!"), "Happy New Year.")
  }

  func testAnApologyIsAccepted() {
    for remark in ["Sorry.", "I'm sorry.", "I am so sorry.", "Sorry I'm late.", "Sorry about that.",
                   "Sorry to keep you waiting.", "I'm sorry I woke you."] {
      XCTAssertEqual(SocialFormula.replies(to: remark), ["That's okay.", "No problem."], remark)
    }
  }

  func testSympathyIsThanked() {
    for remark in ["I'm sorry to hear that.", "Sorry to hear about your back.",
                   "I'm so sorry for your loss.", "I'm sorry you are in pain."] {
      XCTAssertEqual(SocialFormula.replies(to: remark), ["Thank you."], remark)
    }
  }

  func testSorryFollowedBySomethingElseIsNotAFormula() {
    XCTAssertEqual(SocialFormula.replies(to: "I'm sorry, but the doctor can't come."), [])
    XCTAssertEqual(SocialFormula.replies(to: "Sorry, what did you say?"), [])
    XCTAssertEqual(SocialFormula.replies(to: "Sorry, what did you say"), [])
    XCTAssertEqual(SocialFormula.replies(to: "Sorry?"), [])
    XCTAssertEqual(
      SocialFormula.replies(to: "I'm sorry I can't stay; do you want me to call Emily?"), [])
    XCTAssertEqual(SocialFormula.replies(to: "I'm sorry I can't stay; I'll call Emily."), [])
    XCTAssertEqual(SocialFormula.replies(to: "I'm not sorry."), [])
  }

  func testOnlyThePlainFormulaCounts() {
    // More was said: the model answers that.
    XCTAssertNil(first("Good morning! The nurse is running late."))
    XCTAssertNil(first("Hi, I brought your mail from downstairs."))
    XCTAssertNil(first("Thanks, but I already ate."))
    XCTAssertNil(first("I love you too."))
    XCTAssertNil(first("I love your new haircut."))
    XCTAssertNil(first("Good news, the test came back clear."))
    XCTAssertNil(first("I got the job!"))
    XCTAssertNil(first(""))
  }

  func testASetAnswerIsNotTheRemarkHandedBack() {
    XCTAssertTrue(SocialFormula.isSetAnswer("Good morning.", to: "Good morning!"))
    XCTAssertFalse(SocialFormula.isSetAnswer("Good morning.", to: "It's raining again."))
    XCTAssertTrue(SocialFormula.isSetAnswer("That's okay.", to: "Sorry I'm late."))
    XCTAssertTrue(SocialFormula.isSetAnswer("No problem.", to: "I'm sorry I woke you."))
    XCTAssertTrue(SocialFormula.isSetAnswer("Thank you.", to: "I'm sorry to hear that."))
    XCTAssertFalse(SocialFormula.isSetAnswer("Thank you.", to: "Sorry I'm late."))
    XCTAssertFalse(SocialFormula.isSetAnswer("That's okay.", to: "I'm so sorry for your loss."))
    XCTAssertFalse(SocialFormula.isSetAnswer("That's okay.",
                                             to: "I'm sorry, but the doctor can't come."))
    let audit = DraftAudit.audit(shown: [Reply(text: "Good morning.", role: .react, slot: 0)],
                                 remark: "Good morning!", context: [])
    XCTAssertFalse(audit.issues.contains(.echo))
  }
}
