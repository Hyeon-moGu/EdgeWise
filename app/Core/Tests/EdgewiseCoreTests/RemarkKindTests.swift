import EdgewiseCore
import XCTest

final class RemarkKindTests: XCTestCase {
  func testTheFocusIsTheLastQuestion() {
    XCTAssertEqual(RemarkKind.focus(of: "Emily called. Do you want to go to the game, or stay home?"),
                   "Do you want to go to the game, or stay home?")
    XCTAssertEqual(RemarkKind.focus(of: "How are you? Did you take your medicine?"),
                   "Did you take your medicine?")
    XCTAssertEqual(RemarkKind.focus(of: "Should I open the window a little?"),
                   "Should I open the window a little?")
  }

  func testWithoutAQuestionTheFocusIsTheLastSentence() {
    XCTAssertEqual(RemarkKind.focus(of: "I got the job! We start on Monday."),
                   "We start on Monday.")
    XCTAssertEqual(RemarkKind.focus(of: "the insurance company denied it again"),
                   "the insurance company denied it again")
  }

  func testAVeryLongSentenceKeepsItsEnd() {
    let long = (1 ... 40).map { "word\($0)" }.joined(separator: " ")
    let focus = RemarkKind.focus(of: long)
    XCTAssertEqual(focus.split(separator: " ").count, 30)
    XCTAssertTrue(focus.hasSuffix("word40"))
  }

  func testYesNoQuestions() {
    XCTAssertEqual(RemarkKind.classify("Do you want some tea?"), .yesNo)
    XCTAssertEqual(RemarkKind.classify("Can you pass me the remote?"), .yesNo)
    XCTAssertEqual(RemarkKind.classify("Great. Do you want me to get tickets near the front?"), .yesNo)
    XCTAssertEqual(RemarkKind.classify("Tickets near the front?"), .yesNo)
  }

  func testChoiceQuestions() {
    XCTAssertEqual(RemarkKind.classify("Tea or coffee?"), .choice)
    XCTAssertEqual(
      RemarkKind.classify("Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?"),
      .choice
    )
  }

  func testOrNotIsStillYesOrNo() {
    XCTAssertEqual(RemarkKind.classify("Do you want to go or not?"), .yesNo)
    XCTAssertEqual(RemarkKind.classify("Should I call a taxi or something?"), .yesNo)
  }

  func testOpenQuestions() {
    XCTAssertEqual(RemarkKind.classify("How was your day?"), .open)
    XCTAssertEqual(RemarkKind.classify("What do you want for dinner?"), .open)
    XCTAssertEqual(RemarkKind.classify("Where's the remote?"), .open)
  }

  func testSuggestionsPhrasedAsWhatAboutAreYesOrNo() {
    XCTAssertEqual(RemarkKind.classify("How about some tea?"), .yesNo)
    XCTAssertEqual(RemarkKind.classify("What about Sunday?"), .yesNo)
  }

  func testStatements() {
    XCTAssertEqual(RemarkKind.classify("The insurance company denied the wheelchair again."), .statement)
    XCTAssertEqual(RemarkKind.classify("I got the job!"), .statement)
    XCTAssertEqual(RemarkKind.classify("I'm so tired of this weather."), .statement)
  }

  func testLastQuestionDecidesWhenThereAreTwo() {
    XCTAssertEqual(
      RemarkKind.classify("How are you feeling this afternoon? Did you take your medicine?"),
      .yesNo
    )
    XCTAssertEqual(RemarkKind.classify("Did you eat? What did you have?"), .open)
  }

  func testQuestionsWithoutAQuestionMark() {
    // Speech recognition sometimes drops the punctuation.
    XCTAssertEqual(RemarkKind.classify("did you sleep okay"), .yesNo)
    XCTAssertEqual(RemarkKind.classify("what did the doctor say"), .open)
  }

  func testThirdSlotIsAlwaysAQuestionBack() {
    for kind in [RemarkKind.yesNo, .choice, .open, .statement, .scene] {
      XCTAssertEqual(kind.roles.count, 4)
      XCTAssertEqual(kind.roles[2], .ask, "\(kind)")
    }
  }

  func testSlotRolesFollowTheKindOfRemark() {
    XCTAssertEqual(RemarkKind.yesNo.roles, [.yes, .no, .ask, .unsure])
    XCTAssertEqual(RemarkKind.choice.roles, [.first, .second, .ask, .neither])
    XCTAssertEqual(RemarkKind.statement.roles, [.react, .feel, .ask, .next])
  }
}
