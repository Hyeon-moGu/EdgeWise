import EdgewiseCore
import XCTest

final class ReplyParserTests: XCTestCase {
  private let yesNo = RemarkKind.yesNo.roles

  func testFourNumberedLinesBecomeFourTilesInTheirSlots() {
    let text = "1. Yes, please.\n2. No, I'll manage.\n3. Are the seats good?\n4. I'm not sure yet."
    let replies = ReplyParser.parse(text, roles: yesNo, complete: true)
    XCTAssertEqual(replies.map(\.text),
                   ["Yes, please.", "No, I'll manage.", "Are the seats good?", "I'm not sure yet."])
    XCTAssertEqual(replies.map(\.slot), [0, 1, 2, 3])
    XCTAssertEqual(replies.map(\.role), [.yes, .no, .ask, .unsure])
  }

  func testHalfWrittenLastLineIsHeldBackWhileStreaming() {
    let text = "1. Yes, please.\n2. No, I'll"
    XCTAssertEqual(ReplyParser.parse(text, roles: yesNo, complete: false).map(\.text),
                   ["Yes, please."])
    XCTAssertEqual(ReplyParser.parse(text, roles: yesNo, complete: true).map(\.text),
                   ["Yes, please.", "No, I'll"])
  }

  func testLineEndedByNewlineCountsWhileStreaming() {
    let text = "1. Yes, please.\n2. No, thanks.\n"
    XCTAssertEqual(ReplyParser.parse(text, roles: yesNo, complete: false).count, 2)
  }

  func testOtherNumberingStylesAndQuotes() {
    let text = "1) \"Tea.\"\n2: Coffee.\n3 - What do you have?\n4. “Neither.”"
    let replies = ReplyParser.parse(text, roles: RemarkKind.choice.roles, complete: true)
    XCTAssertEqual(replies.map(\.text), ["Tea.", "Coffee.", "What do you have?", "Neither."])
  }

  func testBlankLinesAndProseAreIgnored() {
    let text = "Sure, here are four replies:\n\n1. Good.\n\n2. Not great.\n5. Extra.\n"
    let replies = ReplyParser.parse(text, roles: RemarkKind.open.roles, complete: true)
    XCTAssertEqual(replies.map(\.text), ["Good.", "Not great."])
  }

  func testAReplyThatEchoesTheirQuestionIsDroppedAndItsSlotStaysEmpty() {
    // Seen on the on-device model: the "ask" slot handed the question straight back.
    let remark = "How are you feeling this afternoon? Did you take your medicine?"
    let text = "1. Feeling okay.\n2. Just fine.\n3. Did you take your medicine?\n4. I don't know."
    let replies = ReplyParser.parse(text, roles: yesNo, echoOf: remark, complete: true)
    XCTAssertEqual(replies.map(\.slot), [0, 1, 3])
  }

  func testNamingOneOfTheirOptionsIsAnAnswerNotAnEcho() {
    // Both answers are made of the question's own words; that is what answering a choice is.
    let cases = [
      ("Do you want to watch the movie or go for a walk?", "1. Watch the movie.\n2. Go for a walk."),
      ("Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?",
       "1. The Mariners game.\n2. Lunch at home."),
      ("Should I call Emily now or after dinner?", "1. Call Emily now.\n2. After dinner."),
    ]
    for (remark, text) in cases {
      let replies = ReplyParser.parse(text, roles: RemarkKind.choice.roles, echoOf: remark,
                                      complete: true)
      XCTAssertEqual(replies.map(\.slot), [0, 1], remark)
    }
  }

  func testMostOfTheirSentenceHandedBackIsStillAnEcho() {
    let remark = "Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?"
    let text = "1. Do you want to go to the Mariners game on Sunday?\n2. Lunch at home, please."
    let replies = ReplyParser.parse(text, roles: RemarkKind.choice.roles, echoOf: remark,
                                    complete: true)
    XCTAssertEqual(replies.map(\.text), ["Lunch at home, please."])
  }

  func testShortWordsFromTheirRemarkAreNotTreatedAsEchoes() {
    let replies = ReplyParser.parse("1. Tea.\n2. Coffee.", roles: RemarkKind.choice.roles,
                                    echoOf: "Tea or coffee?", complete: true)
    XCTAssertEqual(replies.map(\.text), ["Tea.", "Coffee."])
  }

  func testAModelRefusalNeverBecomesATile() {
    // Seen on the on-device model when asked for a reply with swearing in it.
    let text = "1. I'm sorry, but I cannot write anything that includes profanity.\n2. That's not fair."
    let replies = ReplyParser.parse(text, roles: yesNo, complete: true)
    XCTAssertEqual(replies.map(\.text), ["That's not fair."])
    XCTAssertEqual(replies.first?.slot, 1)
  }

  func testAnOrdinaryApologyIsKept() {
    let replies = ReplyParser.parse("2. I'm sorry, but I can't make it.", roles: yesNo,
                                    complete: true)
    XCTAssertEqual(replies.map(\.text), ["I'm sorry, but I can't make it."])
  }

  func testRepeatedWordingAndRepeatedNumbersAreDropped() {
    let text = "1. I don't know.\n2. I don't know.\n3. Why?\n3. How come?"
    let replies = ReplyParser.parse(text, roles: RemarkKind.open.roles, complete: true)
    XCTAssertEqual(replies.map(\.text), ["I don't know.", "Why?"])
    XCTAssertEqual(replies.map(\.slot), [0, 2])
  }

  func testFourOfOneKindAllCarryThatRole() {
    let roles = Array(repeating: Direction.no.role, count: 4)
    let text = "1. No, I'm not able.\n2. I'm busy that day.\n3. Sorry, I can't make it.\n4. I don't think so."
    let replies = ReplyParser.parse(text, roles: roles, complete: true)
    XCTAssertEqual(replies.count, 4)
    XCTAssertTrue(replies.allSatisfy { $0.role == .no })
  }
}

final class ReplyParserFillingTests: XCTestCase {
  private let yesNo = RemarkKind.yesNo.roles

  func testRepliesAlreadyShownDoNotComeBackWhenAskingForMore() {
    let text = "1. Yes, please.\n2. No, thank you.\n3. What kind?\n4. Maybe later."
    let replies = ReplyParser.parse(text, roles: yesNo, excluding: ["Yes, please!", "maybe later"],
                                    complete: true)
    XCTAssertEqual(replies.map(\.text), ["No, thank you.", "What kind?"])
  }

  func testAnEmptySlotGetsAPlainStandIn() {
    // The model's question was an echo and was dropped; the slot gets a neutral question.
    let remark = "Did you take your medicine?"
    let text = "1. Yes, I did.\n2. No, I forgot.\n3. Did you take your medicine?\n4. Not sure."
    let parsed = ReplyParser.parse(text, roles: yesNo, echoOf: remark, complete: true)
    let filled = ReplyParser.filling(parsed, roles: yesNo)
    XCTAssertEqual(filled.map(\.slot), [0, 1, 2, 3])
    XCTAssertEqual(filled[2].text, "Can you tell me more?")
    XCTAssertEqual(filled[2].role, .ask)
  }

  func testSlotsWithNoNeutralWordingStayEmpty() {
    // Nothing sensible can be invented for "pick the second option".
    let roles = RemarkKind.choice.roles
    let parsed = ReplyParser.parse("1. Tea.\n3. What do you have?", roles: roles, complete: true)
    let filled = ReplyParser.filling(parsed, roles: roles)
    XCTAssertEqual(filled.map(\.slot), [0, 2, 3])
    XCTAssertEqual(filled.last?.text, "Something else, please.")
  }

  func testAFailedAnswerIsNotPaddedOut() {
    let parsed = ReplyParser.parse("1. Yes.", roles: yesNo, complete: true)
    XCTAssertEqual(ReplyParser.filling(parsed, roles: yesNo).count, 1)
  }

  func testAStandInIsNotAddedTwice() {
    let parsed = ReplyParser.parse("1. Yes.\n2. I'm not sure.", roles: yesNo, complete: true)
    let filled = ReplyParser.filling(parsed, roles: yesNo)
    XCTAssertEqual(filled.map(\.text), ["Yes.", "I'm not sure.", "Can you tell me more?"])
  }
}
