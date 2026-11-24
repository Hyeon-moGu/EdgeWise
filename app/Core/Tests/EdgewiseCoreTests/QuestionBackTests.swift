import EdgewiseCore
import XCTest

final class QuestionBackTests: XCTestCase {
  func testThePromptNamesTheQuestionAndTheAnswerAndEndsWithTheFormat() {
    let prompt = QuestionBack.prompt(remark: "Are you in pain right now?",
                                     answer: "No, I am not in pain.")
    XCTAssertTrue(prompt.contains("\"Are you in pain right now?\""))
    XCTAssertTrue(prompt.contains("\"No, I am not in pain.\""))
    XCTAssertTrue(prompt.hasSuffix("Write only the question, 3 to 9 words."))
  }

  func testAQuestionThatFollowsOnIsOffered() {
    XCTAssertEqual(QuestionBack.parse("When will the doctor come again?",
                                      remark: "Did the doctor come by today?",
                                      answer: "No, the doctor did not come."),
                   "When will the doctor come again?")
    XCTAssertEqual(QuestionBack.parse("Did you sleep well too?",
                                      remark: "Did you sleep well last night?",
                                      answer: "Yes, I slept well."),
                   "Did you sleep well too?")
  }

  func testNumberingQuotesAndLabelsAreTakenOff() {
    let remark = "Do you want some water?"
    let answer = "Yes, please."
    XCTAssertEqual(QuestionBack.parse("1. Can you add some ice?", remark: remark, answer: answer),
                   "Can you add some ice?")
    XCTAssertEqual(QuestionBack.parse("\"Can you add some ice?\"", remark: remark,
                                      answer: answer), "Can you add some ice?")
    XCTAssertEqual(QuestionBack.parse("Question: Can you add some ice?\nAnother line.",
                                      remark: remark, answer: answer), "Can you add some ice?")
  }

  func testAQuestionAboutTheUsersOwnPastIsNotOffered() {
    // Seen on the iPad, 2026-11-25.
    XCTAssertNil(QuestionBack.parse("Did I take it after lunch?",
                                    remark: "Did you take your medicine this morning?",
                                    answer: "Yes, I took it after lunch."))
    XCTAssertNil(QuestionBack.parse("Am I tired today?", remark: "Are you okay?",
                                    answer: "Yes, I am okay."))
    // Asking for something is fine.
    XCTAssertEqual(QuestionBack.parse("Do I need to take it now?",
                                      remark: "Did you take your medicine?", answer: "No."),
                   "Do I need to take it now?")
  }

  func testTheHelpersQuestionIsNotOffered() {
    // Seen on the iPad: the small model wrote the other person's side.
    XCTAssertNil(QuestionBack.parse("How can I help you now?", remark: "Are you in pain right now?",
                                    answer: "Yes, I am in pain."))
    XCTAssertNil(QuestionBack.parse("Did you remember to call me?",
                                    remark: "Did you take your medicine this morning?",
                                    answer: "No, I did not take it."))
    XCTAssertNil(QuestionBack.parse("Is there anything else I can do?",
                                    remark: "Do you want me to call the nurse?",
                                    answer: "No, I do not need her."))
    // Asking for something stays.
    XCTAssertEqual(QuestionBack.parse("Can I have some ice in it?",
                                      remark: "Do you want some water?", answer: "Yes, please."),
                   "Can I have some ice in it?")
  }

  func testTheirQuestionAgainIsNotOffered() {
    XCTAssertNil(QuestionBack.parse("Did you sleep well last night?",
                                    remark: "Did you sleep well last night?",
                                    answer: "Yes, I slept well."))
    // Turned round: the user asking themselves what they were asked.
    XCTAssertNil(QuestionBack.parse("Did I sleep well last night?",
                                    remark: "Did you sleep well last night?",
                                    answer: "No."))
  }

  func testAStatementOrARefusalIsNotOffered() {
    let remark = "Do you want the window open?"
    XCTAssertNil(QuestionBack.parse("The window is open now.", remark: remark, answer: "Yes."))
    XCTAssertNil(QuestionBack.parse("I'm sorry, but I cannot write that?", remark: remark,
                                    answer: "Yes."))
    XCTAssertNil(QuestionBack.parse("", remark: remark, answer: "Yes."))
    XCTAssertNil(QuestionBack.parse("Why?", remark: remark, answer: "Yes."))
  }
}
