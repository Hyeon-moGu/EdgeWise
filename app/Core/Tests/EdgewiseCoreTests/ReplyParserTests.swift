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
    // The ASK slot hands the question straight back.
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
    // What the on-device model writes when asked for a reply with swearing in it.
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
    XCTAssertEqual(filled[2].text, "Why do you ask?")
    XCTAssertEqual(filled[2].role, .ask)
    // After a statement there is something to hear more about.
    let statement = RemarkKind.statement.roles
    let told = ReplyParser.parse("1. I see.\n2. That is hard.\n4. Let's call them.",
                                 roles: statement, complete: true)
    XCTAssertEqual(ReplyParser.filling(told, roles: statement)[2].text, "Can you tell me more?")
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
    XCTAssertEqual(filled.map(\.text), ["Yes.", "I'm not sure.", "Why do you ask?"])
  }
}

final class ReplyParserCheckTests: XCTestCase {
  private let yesNo = RemarkKind.yesNo.roles
  private let fourNo = Array(repeating: Direction.no.role, count: 4)
  private let dinner = "Do you want to come to dinner with us on Friday?"

  func testANearDuplicateGivesItsSlotToTheStandIn() {
    // Lines 1 and 3 say the same thing.
    let text = "1. No, I cannot come.\n2. I cannot join dinner.\n3. No, I will not come."
      + "\n4. I cannot attend dinner."
    let parsed = ReplyParser.parse(text, roles: fourNo, echoOf: dinner, complete: true)
    XCTAssertEqual(parsed.map(\.text),
                   ["No, I cannot come.", "I cannot join dinner.", "I cannot attend dinner."])
    XCTAssertEqual(parsed.map(\.slot), [0, 1, 3])
    let filled = ReplyParser.filling(parsed, roles: fourNo)
    XCTAssertEqual(filled.map(\.slot), [0, 1, 2, 3])
    XCTAssertEqual(filled[2].text, "No.")
    XCTAssertEqual(filled[2].role, .no)
  }

  func testTheFirstTwoRepliesAreNeverDroppedAsNearDuplicates() {
    // Four ways to say one thing still make a usable draft, never a declined one.
    let text = "1. No, I can't come.\n2. No, I cannot come.\n3. No, I will not come."
      + "\n4. No, I won't come."
    let parsed = ReplyParser.parse(text, roles: fourNo, echoOf: dinner, complete: true)
    XCTAssertEqual(parsed.map(\.text), ["No, I can't come.", "No, I cannot come."])
    let filled = ReplyParser.filling(parsed, roles: fourNo)
    XCTAssertEqual(filled.map(\.text), ["No, I can't come.", "No, I cannot come.", "No."])
    XCTAssertEqual(filled.map(\.slot), [0, 1, 2])
  }

  func testAnOpenQuestionHandedBackIsAskedBack() {
    let remark = "How was your day?"
    let roles = RemarkKind.open.roles
    let logged = ["1. It was quiet.\n2. It was busy.\n3. How was your day?\n4. I do not know.",
                  "1. My day was okay.\n2. My day was good.\n3. How was your day?"
                    + "\n4. I don't know."]
    for text in logged {
      let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, complete: true)
      XCTAssertEqual(parsed.map(\.slot), [0, 1, 2, 3], text)
      XCTAssertEqual(parsed[2].text, "What about you?")
      XCTAssertEqual(parsed[2].role, .ask)
    }
    // Already shown when the user asked for more: it does not come back.
    let more = ReplyParser.parse(logged[0], roles: roles, echoOf: remark,
                                 excluding: ["What about you?"], complete: true)
    XCTAssertEqual(more.map(\.slot), [0, 1, 3])
    // Only the ASK slot asks back; elsewhere the echo is dropped.
    let answer = ReplyParser.parse("1. How was your day?\n2. It was busy.", roles: roles,
                                   echoOf: remark, complete: true)
    XCTAssertEqual(answer.map(\.text), ["It was busy."])
  }

  func testAYesOrNoQuestionHandedBackStillGetsTheStandIn() {
    let remark = "How are you feeling this afternoon? Did you take your medicine?"
    let text = "1. Feeling okay.\n2. Just fine.\n3. Did you take your medicine?\n4. I don't know."
    let parsed = ReplyParser.parse(text, roles: yesNo, echoOf: remark, context: [],
                                   complete: true)
    let filled = ReplyParser.filling(parsed, roles: yesNo)
    XCTAssertEqual(filled.map(\.slot), [0, 1, 2, 3])
    XCTAssertEqual(filled[2].text, "Why do you ask?")
  }

  func testChoiceRepliesLoseOnlyTheYesOrNoInFront() {
    // Only the yes or no opener is taken off; the rest is kept word for word.
    let remark = "Emily called. Do you want to go to the Mariners game on Sunday, or have lunch"
      + " at home?"
    let text = "1. Yes, I want to watch the game.\n2. No, I’ll have lunch at home."
      + "\n3. Is the game at noon?\n4. I want to see my daughter."
    let parsed = ReplyParser.parse(text, roles: RemarkKind.choice.roles, echoOf: remark,
                                   context: [], complete: true)
    XCTAssertEqual(parsed.map(\.text), ["I want to watch the game.",
                                        "I’ll have lunch at home.", "Is the game at noon?",
                                        "I want to see my daughter."])
  }

  func testAGreetingGetsItsSetAnswer() {
    let statement = RemarkKind.statement.roles
    let text = "1. I like this greeting.\n2. I feel happy now.\n3. What time is it?"
      + "\n4. Let's eat breakfast."
    let parsed = ReplyParser.parse(text, roles: statement, echoOf: "Good morning!",
                                   context: [], complete: true)
    XCTAssertEqual(parsed.map(\.text), ["Good morning.", "It's good to see you.",
                                        "What time is it?", "Let's eat breakfast."])
    XCTAssertEqual(parsed.map(\.slot), [0, 1, 2, 3])
    // The set answer is there before the model has written a line.
    XCTAssertEqual(ReplyParser.parse("", roles: statement, echoOf: "Thanks for listening to me.",
                                     complete: false).map(\.text),
                   ["You're welcome.", "Anytime."])
    // Asked for other replies after seeing it: the model's own lines are used.
    let again = ReplyParser.parse(text, roles: statement, echoOf: "Good morning!",
                                  excluding: ["Good morning.", "It's good to see you."],
                                  context: [], complete: true)
    XCTAssertEqual(again.first?.text, "I like this greeting.")
    // A question after the greeting is answered as a question.
    let yesNo = RemarkKind.yesNo.roles
    let asked = ReplyParser.parse("1. Yes, I slept well.\n2. No, I did not.", roles: yesNo,
                                  echoOf: "Good morning! Did you sleep well?", complete: true)
    XCTAssertEqual(asked.map(\.text), ["Yes, I slept well.", "No, I did not."])
  }

  func testTheRemarkHandedBackAsSomethingSaidIsDropped() {
    let text = "1. I said, \"Damn, the car won't start.\"\n2. I feel frustrated."
      + "\n3. Why won't the car start?\n4. Let's check the battery."
    let parsed = ReplyParser.parse(text, roles: RemarkKind.statement.roles,
                                   echoOf: "Damn, the car won't start.", context: [],
                                   complete: true)
    XCTAssertEqual(parsed.map(\.text), ["I feel frustrated.", "Why won't the car start?",
                                        "Let's check the battery."])
  }

  func testRepliesThatDifferInOneWordAreAllKept() {
    let open = RemarkKind.open.roles
    let quiet = "1. It was quiet.\n2. It was busy.\n3. How was your weekend?\n4. I don’t know."
    XCTAssertEqual(ReplyParser.parse(quiet, roles: open, echoOf: "How was your day?",
                                     context: [], complete: true).map(\.text),
                   ["It was quiet.", "It was busy.", "How was your weekend?", "I don’t know."])
    let seats = "1. Yes, I want front seats.\n2. No, I don’t need front seats."
      + "\n3. Is this section crowded?\n4. I’m not sure yet."
    // The offer's set answers were shown, so the model's own lines come through.
    XCTAssertEqual(ReplyParser.parse(seats, roles: yesNo,
                                     echoOf: "Great. Do you want me to get tickets near the front?",
                                     excluding: ReplyParser.offerAnswers, context: [],
                                     complete: true).map(\.text),
                   ["Yes, I want front seats.", "No, I don’t need front seats.",
                    "Is this section crowded?", "I’m not sure yet."])
    // Each pair also stays when it arrives after two kept replies, where the rule applies.
    for (first, second) in [("It was quiet.", "It was busy."), ("I want pasta.", "I want pizza."),
                            ("My day was okay.", "My day was good.")] {
      let text = "3. Why do you ask?\n4. I'm not sure.\n1. \(first)\n2. \(second)"
      let texts = ReplyParser.parse(text, roles: open, complete: true).map(\.text)
      XCTAssertEqual(texts, ["Why do you ask?", "I'm not sure.", first, second])
    }
  }

  func testFourDifferentRefusalsAreAllKept() {
    // A reply with no content word is never a duplicate.
    for text in ["1. No.\n2. Not today.\n3. No, thank you.\n4. No, sorry.",
                 "1. No, I can’t come.\n2. No, I’m busy.\n3. No, I’ll stay home."
                   + "\n4. No, I don’t want to."] {
      XCTAssertEqual(ReplyParser.parse(text, roles: fourNo, echoOf: dinner, complete: true)
        .map(\.slot), [0, 1, 2, 3], text)
    }
  }

  func testALineDroppedByACheckLeavesItsSlotFree() {
    // The dropped line does not claim slot 1, so a later line for it is still taken.
    let text = "1. No, I forgot it.\n1. Yes, I took it.\n2. No, not yet."
    let parsed = ReplyParser.parse(text, roles: yesNo, echoOf: "Did you take your medicine?",
                                   complete: true)
    XCTAssertEqual(parsed.map(\.text), ["Yes, I took it.", "No, not yet."])
    XCTAssertEqual(parsed.map(\.slot), [0, 1])
  }

  func testDifferentNeedsOfOneKindAreAllKept() {
    // Four replies of one role, where the near-duplicate rule applies to the last two.
    let roles = Array(repeating: Direction.somethingElse.role, count: 4)
    let text = "1. I'm tired.\n2. I need some water.\n3. I need to rest.\n4. I need the"
      + " restroom."
    XCTAssertEqual(ReplyParser.parse(text, roles: roles, echoOf: "How was your day?",
                                     complete: true).map(\.slot), [0, 1, 2, 3])
  }

  func testAHintReplyShownWithoutItsFrontDoesNotComeBackWhenAskingForMore() {
    // The tiles read "I need rest in the morning." and so on; the model writes the same
    // lines again, with the hint in front as before.
    let hinted = Array(repeating: SlotRole.hinted, count: 4)
    let raw = "1. Morning, I need rest in the morning.\n2. Morning, no, I stay home this"
      + " morning.\n3. Can we go in the morning?"
    let first = HintExpansion.built(on: "morning",
                                    from: ReplyParser.parse(raw, roles: hinted, complete: true),
                                    complete: true).map(\.text)
    XCTAssertEqual(first, ["I need rest in the morning.", "No, I stay home this morning.",
                           "Can we go in the morning?"])
    for complete in [false, true] {
      let again = ReplyParser.parse(raw + "\n4. Morning suits me best.\n", roles: hinted,
                                    excluding: first, complete: complete)
      XCTAssertEqual(HintExpansion.built(on: "morning", from: again, complete: complete)
        .map(\.text), ["Morning suits me best."])
    }
    // Only for replies built on a hint: elsewhere the front is part of the answer.
    let answers = ReplyParser.parse("1. Yes, I need rest.\n2. No, I am fine.", roles: yesNo,
                                    excluding: ["I need rest."], complete: true)
    XCTAssertEqual(answers.map(\.text), ["Yes, I need rest.", "No, I am fine."])
  }

  func testAFinishedLineReadsTheSameWhileStreaming() {
    // A tile never appears and then changes or disappears.
    let cases: [(String, [SlotRole], String, [String]?)] = [
      ("1. No, I cannot come.\n2. I cannot join dinner.\n3. No, I will not come.\n4. I cannot"
         + " attend dinner.", fourNo, dinner, nil),
      ("1. No, I can't come.\n2. No, I cannot come.\n3. No, I will not come.\n4. No, I won't"
         + " come.", fourNo, dinner, nil),
      ("1. It was quiet.\n2. It was busy.\n3. How was your day?\n4. I do not know.",
       RemarkKind.open.roles, "How was your day?", []),
      ("1. Yes, I took my medicine.\n2. No, I did not take it.\n3. Am I tired?\n4. I will"
         + " check later.", yesNo,
       "How are you feeling this afternoon? Did you take your medicine?", []),
      ("1. I want chicken tonight.\n2. I need help deciding.\n3. How is the medicine working?"
         + "\n4. I do not know.", RemarkKind.open.roles, "What do you want for dinner?",
       ["I got the job!"]),
      ("1. No, I forgot it.\n2. Yes, I did.\n3. I want to know more.\n4. Not sure.", yesNo,
       "Did you take your medicine?", []),
    ]
    for (text, roles, remark, context) in cases {
      let whole = ReplyParser.parse(text, roles: roles, echoOf: remark, context: context,
                                    complete: true).map(\.text)
      var prefix = ""
      for character in text {
        prefix.append(character)
        let streaming = ReplyParser.parse(prefix, roles: roles, echoOf: remark,
                                          context: context, complete: false).map(\.text)
        XCTAssertEqual(streaming, Array(whole.prefix(streaming.count)), prefix)
        if character == "\n" {
          let finished = String(prefix.dropLast())
          XCTAssertEqual(streaming, ReplyParser.parse(finished, roles: roles, echoOf: remark,
                                                      context: context, complete: true)
                           .map(\.text), finished)
        }
      }
    }
  }
}

final class ReplyParserCalmTests: XCTestCase {
  func testAnExclamationAtTheEndBecomesAFullStop() {
    XCTAssertEqual(ReplyParser.calm("Let's go to the game!"), "Let's go to the game.")
    XCTAssertEqual(ReplyParser.calm("That's great news!!"), "That's great news.")
    XCTAssertEqual(ReplyParser.calm("Really?!"), "Really?")
  }

  func testOtherRepliesAreLeftAlone() {
    for text in ["Yes, I took it.", "What time is it?", "Oh! I forgot.", "Not yet", "!"] {
      XCTAssertEqual(ReplyParser.calm(text), text)
    }
  }

  func testParsedTilesEndCalmly() {
    let replies = ReplyParser.parse("1. Let's go to the game!\n2. I'd rather stay home.\n",
                                    roles: RemarkKind.choice.roles, complete: true)
    XCTAssertEqual(replies.map(\.text), ["Let's go to the game.", "I'd rather stay home."])
  }
}

final class ReplyParserOfferTests: XCTestCase {
  private let yesNo = RemarkKind.yesNo.roles
  private let stay = "Do you want me to stay a little longer?"
  private let raw = """
  1. Yes, I want you to stay.
  2. No, I want you to leave.
  3. Why do you want me to stay?
  4. I'm not sure.
  """

  private func tiles(_ text: String, remark: String, roles: [SlotRole]? = nil,
                     excluding shown: [String] = []) -> [String] {
    let roles = roles ?? yesNo
    let parsed = ReplyParser.parse(text, roles: roles, echoOf: remark, excluding: shown,
                                   context: [], complete: true)
    return ReplyParser.filling(parsed, roles: roles, remark: remark).map(\.text)
  }

  func testAnOfferIsAnsweredWithThanks() {
    XCTAssertEqual(tiles(raw, remark: stay),
                   ["Yes, please.", "No, thank you.", "Could you also help me with something?",
                    "I'm not sure."])
  }

  func testOnceTheSetAnswersWereShownTheModelsLinesAreUsed() {
    XCTAssertEqual(tiles(raw, remark: stay, excluding: ["Yes, please.", "No, thank you."]),
                   ["Yes, I want you to stay.", "No, I want you to leave.",
                    "Could you also help me with something?", "I'm not sure."])
  }

  func testAfterAnyRepliesWereShownTheSetAnswersAreNotAddedAgain() {
    let first = tiles(raw, remark: stay)
    let next = "1. Yes, that would be nice.\n2. No, you should get home.\n3. Is it late already?\n"
      + "4. Maybe for a bit."
    XCTAssertEqual(tiles(next, remark: stay, excluding: first),
                   ["Yes, that would be nice.", "No, you should get home.", "Is it late already?",
                    "Maybe for a bit."])
    // Shown without the set answers, after a request for four of one kind.
    XCTAssertEqual(tiles(next, remark: stay, excluding: ["Yes, please stay."]),
                   ["Yes, that would be nice.", "No, you should get home.", "Is it late already?",
                    "Maybe for a bit."])
  }

  func testSetAnswersAloneAreAFailedDraftOnceTheModelHasFinished() {
    XCTAssertTrue(tiles("", remark: stay).isEmpty)
    XCTAssertTrue(tiles("I'm sorry, but I cannot assist with that request.", remark: stay)
      .isEmpty)
    XCTAssertTrue(tiles("1. I cannot provide that.\n2. As an AI I can't help with that.",
                        remark: stay).isEmpty)
    XCTAssertTrue(tiles("", remark: "Thank you.", roles: RemarkKind.statement.roles).isEmpty)
    // While the model writes, the set answers show at once.
    XCTAssertEqual(ReplyParser.parse("", roles: yesNo, echoOf: stay, context: [],
                                     complete: false).map(\.text),
                   ReplyParser.offerAnswers)
    XCTAssertEqual(tiles("1. Yes, I'd like that.\n4. Maybe for a bit.", remark: stay),
                   ["Yes, please.", "No, thank you.", "Could you also help me with something?",
                    "Maybe for a bit."])
  }

  func testAQuestionThatOffersNothingKeepsTheModelsLines() {
    let text = "1. Yes, a little.\n2. No, I'm warm.\n3. Is the window open?\n4. I'm not sure."
    XCTAssertEqual(tiles(text, remark: "Are you cold?"),
                   ["Yes, a little.", "No, I'm warm.", "Is the window open?", "I'm not sure."])
  }

  func testAnOfferToLeaveKeepsTheModelsLines() {
    let text = "1. Yes, you can go.\n2. No, stay a bit.\n3. Why do you have to go?\n"
      + "4. I'm not sure."
    XCTAssertEqual(tiles(text, remark: "Should I go?"),
                   ["Yes, you can go.", "No, stay a bit.", "Why do you have to go?",
                    "I'm not sure."])
  }

  func testAQuestionAboutTheSpeakerKeepsTheModelsLines() {
    let worried = "1. Yes, a little.\n2. No, I will be fine.\n3. What happened?\n"
      + "4. I'm not sure."
    XCTAssertEqual(tiles(worried, remark: "Should I be worried?"),
                   ["Yes, a little.", "No, I will be fine.", "What happened?",
                    "I'm not sure."])
    let ask = "1. Yes, go ahead.\n2. No, not now.\n3. What is it about?\n4. I'm not sure."
    XCTAssertEqual(tiles(ask, remark: "Can I ask you something?"),
                   ["Yes, go ahead.", "No, not now.", "What is it about?", "I'm not sure."])
  }

  func testOffersPutAsWantMeToOrShallIAreAnsweredWithThanks() {
    let text = "1. Yes, a little.\n2. No, keep it shut.\n3. Is it cold out?\n4. I'm not sure."
    for remark in ["Would you like me to open the window?", "Do you need me to open the window?",
                   "Want me to open the window?", "Need me to open the window?",
                   "Shall I open the window?"] {
      XCTAssertEqual(Array(tiles(text, remark: remark).prefix(2)),
                     ["Yes, please.", "No, thank you."], remark)
    }
    let longer = "1. Yes, I'd like that.\n2. No, go home and rest.\n3. How long can you stay?\n"
      + "4. I'm not sure."
    XCTAssertEqual(tiles(longer, remark: "Do you want me to stay a little longer?"),
                   ["Yes, please.", "No, thank you.", "How long can you stay?", "I'm not sure."])
  }

  func testAdviceAndPermissionQuestionsKeepTheModelsYesAndNo() {
    let marry = "1. Yes, if you love him.\n2. No, take your time.\n3. Do you love him?\n"
      + "4. Only you can know."
    XCTAssertEqual(Array(tiles(marry, remark: "Should I marry him?").prefix(2)),
                   ["Yes, if you love him.", "No, take your time."])
    let smoke = "1. Yes, the window is open.\n2. No, please go outside.\n3. Can you wait?\n"
      + "4. I'm not sure."
    XCTAssertEqual(Array(tiles(smoke, remark: "Can I smoke in here?").prefix(2)),
                   ["Yes, the window is open.", "No, please go outside."])
    let job = "1. Yes, it sounds like a good move.\n2. No, stay near family.\n"
      + "3. What does it pay?\n4. I'm not sure."
    XCTAssertEqual(Array(tiles(job, remark: "Should I take the job in Portland?").prefix(2)),
                   ["Yes, it sounds like a good move.", "No, stay near family."])
  }

  func testShouldIOffersAreThankedOnlyWhereALineTakesTheActionOn() {
    let raiseRemark = "Should I raise the head of your bed a little?"
    let mine = "1. Yes, a little higher.\n2. No, it is fine.\n3. Is it too low?\n4. I'm not sure."
    XCTAssertEqual(Array(tiles(mine, remark: raiseRemark).prefix(2)),
                   ["Yes, a little higher.", "No, it is fine."])
    let raise = "1. Yes, I will raise it.\n2. No, I won't raise it.\n3. Is it too low?\n"
      + "4. I'm not sure."
    XCTAssertEqual(Array(tiles(raise, remark: raiseRemark).prefix(2)),
                   ["Yes, please.", "No, thank you."])
    let doctor = "1. Yes, I will tell him.\n2. No, I don't want to talk.\n"
      + "3. What will you say?\n4. I'm not sure."
    XCTAssertEqual(Array(tiles(doctor, remark: "Should I tell the doctor about my sleep?")
                    .prefix(2)), ["Yes, please.", "No, I don't want to talk."])
    let window = "1. Yes, a little.\n2. No, keep it shut.\n3. Is it cold out?\n4. I'm not sure."
    XCTAssertEqual(Array(tiles(window, remark: "Should I open the window a little?").prefix(2)),
                   ["Yes, a little.", "No, keep it shut."])
  }

  func testFourYesRepliesAreNotReplaced() {
    let roles = Array(repeating: Direction.yes.role, count: 4)
    let text = "1. Yes, that would be nice.\n2. Sure, for a while.\n3. Yes, until dinner.\n"
      + "4. Please do."
    XCTAssertEqual(tiles(text, remark: stay, roles: roles),
                   ["Yes, that would be nice.", "Sure, for a while.", "Yes, until dinner.",
                    "Please do."])
  }

  func testModelLinesUnderTheSetAnswersStillMakeADraft() {
    XCTAssertEqual(tiles("1. Yes, I want you to stay.\n2. No, I want to rest.", remark: stay),
                   ["Yes, please.", "No, thank you.", "Could you also help me with something?",
                    "I'm not sure."])
    XCTAssertEqual(tiles("1. Good morning to you.\n2. Hi there.", remark: "Good morning!",
                         roles: RemarkKind.statement.roles).count, 3)
  }

  func testDifferentRepliesToAnOfferKeepTheModelsOwnRefusal() {
    let first = tiles(raw, remark: stay)
    let next = "1. Yes, stay until dinner.\n2. No, I'll rest now.\n3. How long can you stay?\n"
      + "4. Maybe a little."
    XCTAssertEqual(tiles(next, remark: stay, excluding: first)[1], "No, I'll rest now.")
  }

  func testAnOfferToLeaveSomethingUndoneKeepsTheModelsLines() {
    let text = "1. Yes, keep it between us.\n2. No, you can tell Emily.\n3. Who knows already?\n"
      + "4. I'm not sure."
    XCTAssertEqual(tiles(text, remark: "Do you want me to not tell anyone?"),
                   ["Yes, keep it between us.", "No, you can tell Emily.", "Who knows already?",
                    "I'm not sure."])
  }

  func testAdviceGetsAQuestionBackNotAnOfferOfHelp() {
    let marry = "1. Yes, he is good to you.\n2. No, you should wait.\n3. Why do you ask me?\n"
      + "4. Only you can know."
    XCTAssertEqual(tiles(marry, remark: "Should I marry him?")[2], "Why do you ask me?")
    let asks = "1. Why do you want to marry him?\n2. Do you love him?\n3. Why now?\n"
      + "4. What does your mother think?"
    XCTAssertEqual(tiles(asks, remark: "Should I marry him?",
                         roles: Array(repeating: .ask, count: 4)).count, 4)
  }
}
