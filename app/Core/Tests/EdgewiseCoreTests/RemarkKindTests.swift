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

  func testAChoiceAskedInTwoBreathsIsOneQuestion() {
    // Heard on the iPad as two sentences when the speaker paused at the comma.
    let remark = "Do you want the lights off? Or a little on?"
    XCTAssertEqual(RemarkKind.classify(remark), .choice)
    XCTAssertEqual(RemarkKind.focus(of: remark), remark)
    XCTAssertEqual(RemarkKind.classify("Do you want to go out? Or would you rather stay in?"),
                   .choice)
    // A new question that is not the other half of a choice stays on its own.
    XCTAssertEqual(RemarkKind.focus(of: "Do you want the lights off? Are you cold?"),
                   "Are you cold?")
  }

  func testWordsThatCarryARemarkOnMayLeaveTheQuestionAsItWas() {
    let asked = "Did you sleep well last night?"
    XCTAssertTrue(RemarkKind.asksTheSame("Did you sleep well last night? I hope you did.",
                                         as: asked))
    // Heard on the iPad from someone else in the room, right after the question.
    XCTAssertTrue(RemarkKind.asksTheSame("Did you sleep well last night? Antonio.", as: asked))
    // The second half changes what is asked.
    XCTAssertFalse(RemarkKind.asksTheSame("Do you want the lights off? Or a little on?",
                                          as: "Do you want the lights off?"))
    XCTAssertFalse(RemarkKind.asksTheSame("Hi. Did you sleep well last night?", as: "Hi."))
    XCTAssertFalse(RemarkKind.asksTheSame("Did you sleep well? Are you in pain?",
                                          as: "Did you sleep well?"))
    XCTAssertFalse(RemarkKind.asksTheSame("Emily is coming on Sunday. She is bringing the kids.",
                                          as: "Emily is coming on Sunday."))
    // The question is taken back.
    XCTAssertFalse(RemarkKind.asksTheSame("Do you want the window open? Actually, never mind.",
                                          as: "Do you want the window open?"))
    XCTAssertFalse(RemarkKind.asksTheSame("Do you want the window open? No, wait.",
                                          as: "Do you want the window open?"))
  }

  func testAQuestionThatSaysNothingAboutItsKind() {
    // Found in review, 2026-11-25: a nod would have answered this one.
    XCTAssertEqual(RemarkKind.classify("Your pain, on a scale of one to ten?"), .open)
    XCTAssertEqual(RemarkKind.classify("Your date of birth?"), .open)
    XCTAssertEqual(RemarkKind.classify("Your daughter is coming on Sunday?"), .yesNo)
    XCTAssertEqual(RemarkKind.classify("Tickets near the front?"), .yesNo)
    // What a helper asks in a few words stays yes or no.
    for remark in ["You okay", "Want some water", "More tea?", "Need anything from the kitchen?",
                   "Feeling any better this afternoon?", "You okay with that plan for Friday?",
                   "Ready for your bath now, Sam?", "Coming to dinner with us on Friday?"] {
      XCTAssertEqual(RemarkKind.classify(remark), .yesNo, remark)
    }
  }

  func testAShortTagPressesTheQuestionBeforeIt() {
    XCTAssertEqual(RemarkKind.classify("How do you feel? Like, honestly?"), .open)
    XCTAssertEqual(RemarkKind.focus(of: "How do you feel? Like, honestly?"), "How do you feel?")
    XCTAssertEqual(RemarkKind.classify("What do you want for dinner? Really?"), .open)
    // A tag after a statement is the question; a second real question is the one to answer.
    XCTAssertEqual(RemarkKind.classify("It's cold in here. Right?"), .yesNo)
    XCTAssertEqual(RemarkKind.focus(of: "Did you eat? Are you sure?"), "Are you sure?")
  }

  func testSoundsAloneAreNotARemark() {
    // Heard on the iPad between real remarks.
    XCTAssertTrue(RemarkKind.isOnlySounds("Oh."))
    XCTAssertTrue(RemarkKind.isOnlySounds("Hmm. Mm."))
    XCTAssertTrue(RemarkKind.isOnlySounds("Mm-hm"))
    XCTAssertTrue(RemarkKind.isOnlySounds("Uh-huh."))
    XCTAssertFalse(RemarkKind.isOnlySounds("Hmm. How is it, then? Mm."))
    XCTAssertFalse(RemarkKind.isOnlySounds("Oh, you're awake."))
    XCTAssertFalse(RemarkKind.isOnlySounds("Okay."))
    XCTAssertFalse(RemarkKind.isOnlySounds("Hi."))
    XCTAssertFalse(RemarkKind.isOnlySounds(""))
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

  // MARK: - Questions without a question mark

  private func assertKinds(_ expected: [(String, RemarkKind)],
                           file: StaticString = #filePath, line: UInt = #line) {
    for (remark, kind) in expected {
      XCTAssertEqual(RemarkKind.classify(remark), kind, remark, file: file, line: line)
    }
  }

  func testShortQuestionsAreReadFromTheirWording() {
    // Speech recognition left the mark out; these were read as statements, with no YES tile.
    assertKinds([
      ("Want some water", .yesNo),
      ("You okay", .yesNo),
      ("Need anything", .yesNo),
    ])
  }

  func testShortRemarksThatAskNothingStayStatements() {
    assertKinds([
      ("Need to go now.", .statement),
      ("Anything is fine.", .statement),
      ("Okay.", .statement),
      ("Well done.", .statement),
      ("You need to take your medicine now.", .statement),
      ("You look great today.", .statement),
    ])
  }

  func testTagQuestionsWithoutTheirMark() {
    assertKinds([
      ("It's cold in here, isn't it", .yesNo),
      ("You took your medicine, didn't you", .yesNo),
      ("haven't you eaten", .yesNo),
    ])
  }

  func testTakingOffALeadingWordDoesNotMakeAQuestion() {
    assertKinds([
      ("So do I.", .statement),
      ("Now is the time.", .statement),
      ("No, what I mean is we should go.", .statement),
      ("Emily asked how are you", .statement),
      ("Yeah, so do I.", .statement),
      ("Emily loves it, and so do I.", .statement),
    ])
    XCTAssertEqual(RemarkKind.classify("So do you want tea"), .yesNo)
  }

  func testNewsAndRemarksStayStatements() {
    assertKinds([
      ("I got the job!", .statement),
      ("The insurance company denied the wheelchair again.", .statement),
      ("Emily is coming over on Sunday.", .statement),
    ])
  }

  // MARK: - Requests for an answer

  func testRequestsThatAskForAnAnswerAreOpen() {
    assertKinds([
      ("Tell me about your day.", .open),
      ("Tell me what happened.", .open),
      ("Tell me about your day. I want to hear everything.", .open),
    ])
  }

  func testInstructionsAreNotRequestsForAnAnswer() {
    assertKinds([
      ("Tell me if it hurts.", .statement),
      ("Tell me when you're ready.", .statement),
    ])
  }

  func testTheFocusOfARequestIsTheRequest() {
    XCTAssertEqual(RemarkKind.focus(of: "Tell me about your day. I want to hear everything."),
                   "Tell me about your day.")
  }

  // MARK: - Leading words and names

  func testLeadingWordsDoNotDecideTheKind() {
    // Found by running the old rules: each of these was read as yes or no.
    assertKinds([
      ("So what did the doctor say?", .open),
      ("Well, what do you want for dinner?", .open),
      ("And how was your day?", .open),
      ("Okay, where do you want to sit?", .open),
    ])
  }

  func testANameBeforeOrAfterTheQuestionDoesNotDecideTheKind() {
    assertKinds([
      ("Sam, how are you feeling?", .open),
      ("Sam how are you feeling?", .open),
      ("What do you want for dinner, Sam?", .open),
    ])
  }

  func testAContractedOpenerOpensAnOpenQuestion() {
    assertKinds([
      ("When's dinner?", .open),
      ("When\u{2019}s dinner?", .open),
      ("When did you take it?", .open),
    ])
  }

  func testAnOpenerDecidesEvenWithoutAnAuxiliary() {
    assertKinds([
      ("How you doing?", .open),
      ("What time is it?", .open),
      ("Which one do you want?", .open),
      ("How many pills did you take?", .open),
    ])
  }

  // MARK: - Clauses

  func testTheLastClauseThatAsksDecides() {
    assertKinds([
      ("What do you think, should we go?", .yesNo),
      ("Emily called, do you want to call her back?", .yesNo),
      ("If it rains, what will we do?", .open),
      ("Is it okay, what I said?", .yesNo),
      ("What about you, do you want some?", .yesNo),
      ("My sister Ann is a nurse, did you know?", .yesNo),
    ])
  }

  func testASideClauseWithWhenIsNotTheQuestion() {
    assertKinds([
      ("When you get home, can you call me?", .yesNo),
      ("When you're ready, do you want to go outside?", .yesNo),
      ("When you get home can you call me?", .yesNo),
    ])
  }

  // MARK: - Questions handed back and suggestions

  func testTheQuestionHandedBackIsOpen() {
    // Found by running the old rules: "How about you?" was read as yes or no.
    assertKinds([
      ("I'm fine. How about you?", .open),
      ("What about you?", .open),
      ("And you?", .open),
      ("I'm fine, how about you?", .open),
    ])
  }

  func testSuggestionsWithHowAboutStayYesOrNo() {
    assertKinds([
      ("How about some tea?", .yesNo),
      ("What about Sunday?", .yesNo),
      ("How about you go first?", .yesNo),
      ("Tickets near the front?", .yesNo),
    ])
  }

  func testSuggestionsWordedAsWhyQuestionsAreYesOrNo() {
    assertKinds([
      ("Why don't we go out?", .yesNo),
      ("Why not stay here tonight?", .yesNo),
      ("What if we go tomorrow?", .yesNo),
      ("Why don't you come with us?", .yesNo),
    ])
  }

  func testWhyQuestionsThatAskWhyStayOpen() {
    assertKinds([
      ("Why don't you like fish?", .open),
      ("Why not?", .open),
      ("What if it rains?", .open),
    ])
  }

  func testAskingForAYesToWhatCameBefore() {
    assertKinds([
      ("Do you want to go to the park? I think it would be good for you. What do you say?",
       .yesNo),
      ("Let's go out. How does that sound?", .yesNo),
    ])
  }

  // MARK: - Auxiliary questions that ask for something

  func testAuxiliaryQuestionsThatAskToBeToldAreOpen() {
    assertKinds([
      ("Can you tell me what you ate?", .open),
      ("Do you know where the remote is?", .open),
      ("Could you tell me your name?", .open),
      ("Do you want to tell me what happened?", .open),
    ])
  }

  func testAuxiliaryQuestionsAnsweredYesOrNoStayYesOrNo() {
    assertKinds([
      ("Do you know what I mean?", .yesNo),
      ("Do you remember the lake house?", .yesNo),
      ("Can you tell me if it hurts?", .yesNo),
      ("Do you remember when we went to the lake?", .yesNo),
      ("Do you know Emily?", .yesNo),
      ("Will you tell me when you're tired?", .yesNo),
      ("Remember what I said?", .yesNo),
    ])
  }

  func testMindQuestionsAreNotTiedToANod() {
    // A bare yes could mean "Yes, I mind" or "Yes, go ahead".
    assertKinds([
      ("Do you mind if I open the window?", .open),
      ("Would you mind turning the TV down?", .open),
    ])
  }

  func testWonderingAsks() {
    assertKinds([
      ("I wonder what you'd like for dinner.", .open),
      ("I was wondering if you'd like to go outside.", .yesNo),
    ])
  }

  // MARK: - Choices

  func testOrThatOffersNoChoiceIsYesOrNo() {
    assertKinds([
      ("Do you want a snack or anything?", .yesNo),
      ("Is it Tuesday or what?", .yesNo),
      ("Did you sleep an hour or so?", .yesNo),
    ])
  }

  func testChoicesStayChoices() {
    assertKinds([
      ("Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?",
       .choice),
      ("Tea or coffee?", .choice),
      ("Which one, the red or the blue?", .choice),
    ])
  }

  func testTheLastQuestionStillDecides() {
    assertKinds([
      ("How are you feeling this afternoon? Did you take your medicine?", .yesNo),
      ("Did you eat? What did you have?", .open),
    ])
  }

  func testScriptedLinesKeepTheKindTheyWereLoggedWith() {
    // The other person's lines in the self-test and the practice script, with the kinds in
    // the device logs, so later runs stay comparable with them.
    assertKinds([
      ("Great. Do you want me to get tickets near the front?", .yesNo),
      ("How was your day?", .open),
      ("What do you want for dinner?", .open),
      ("Should I open the window a little?", .yesNo),
      ("What would you like to watch tonight?", .open),
      ("Do you want to come to dinner with us on Friday?", .yesNo),
      ("Do you want to come to the clinic with me tomorrow?", .yesNo),
      ("Hi! Did you sleep well last night?", .yesNo),
      ("Do you want to take your medicine now?", .yesNo),
      ("Would you like tea or coffee this morning?", .choice),
      ("Are you feeling okay right now?", .yesNo),
      ("Do you want to go outside after lunch?", .yesNo),
    ])
  }

  // MARK: - Remarks that only look like questions

  func testRemarksThatEndLikeATagStayStatements() {
    // Found by running the tag rule on everyday remarks: any sentence that ended in an
    // auxiliary and a subject was read as a yes-or-no question.
    assertKinds([
      ("I did it!", .statement),
      ("Let's do it.", .statement),
      ("You can do it.", .statement),
      ("I can't do it.", .statement),
      ("This is it.", .statement),
      ("I knew it was you.", .statement),
      ("Go on, do it.", .statement),
    ])
  }

  func testTagQuestionsInOtherShapes() {
    assertKinds([
      ("You like fish don't you", .yesNo),
      ("You're coming are you", .yesNo),
      ("you didn't take it did you", .yesNo),
      ("Emily isn't coming, is she", .yesNo),
      ("Sit down, will you", .yesNo),
    ])
  }

  func testTellingSomeoneToDoItIsNotAQuestion() {
    assertKinds([
      ("Please do it.", .statement),
      ("Sure, have it your way.", .statement),
    ])
  }

  func testAuxiliariesThatOpenARemarkWithoutItsSubject() {
    assertKinds([
      ("Must be nice.", .statement),
      ("Haven't seen her today.", .statement),
      ("Shouldn't be long.", .statement),
      ("must we go now", .yesNo),
      ("wasn't it nice", .yesNo),
    ])
  }

  func testShortRemarksThatOnlyLookLikeShortQuestions() {
    assertKinds([
      ("No need for that.", .statement),
      ("You sure look nice today.", .statement),
      ("You sure about that", .yesNo),
      ("You sure you're okay", .yesNo),
      ("Oh no, you okay", .yesNo),
    ])
  }

  func testAfterALeadingWordAnAnswerOrAStoryIsNotAQuestion() {
    // Found by running the leading-word rule on answers: without a question mark each of
    // these was read as an open question.
    assertKinds([
      ("Yes, when Emily gets here.", .statement),
      ("Sure, why not.", .statement),
      ("So when Emily called I told her you were sleeping.", .statement),
      ("Oh, how nice of you.", .statement),
    ])
  }

  func testAfterALeadingWordAQuestionWithoutItsMarkIsStillRead() {
    assertKinds([
      ("So what did the doctor say", .open),
      ("Um, when's dinner", .open),
      ("So what time is it", .open),
      ("Okay how about some tea", .yesNo),
      ("So do you want tea", .yesNo),
    ])
  }

  func testAfterLookAnOpenerSaysWhatToLookAt() {
    assertKinds([
      ("Look who's here!", .statement),
      ("Look how big it is.", .statement),
      ("Look, what do you want", .open),
      ("Look, what do you want?", .open),
    ])
  }

  func testWonderInsideAnotherQuestionDecidesNothing() {
    assertKinds([
      ("What are you wondering about?", .open),
      ("Makes you wonder, doesn't it?", .yesNo),
      ("No wonder you're tired.", .statement),
    ])
  }

  func testAnOpenQuestionAfterASideClauseWithWhen() {
    assertKinds([
      ("When you were little where did you live?", .open),
      ("When you get home what do you want for dinner?", .open),
      ("When you are ready will you tell me?", .yesNo),
    ])
  }

  func testAskingWhetherSomethingWasSaidIsYesOrNo() {
    assertKinds([
      ("Didn't you tell me you liked fish?", .yesNo),
      ("Did you tell me you had a brother?", .yesNo),
    ])
  }

  func testPressingForAnAnswerKeepsTheQuestionBeforeIt() {
    assertKinds([
      ("Did you take your medicine? Tell me the truth.", .yesNo),
      ("Did you eat? Tell me the truth, please.", .yesNo),
      ("Tell me the truth.", .open),
      ("Did you eat? Tell me what you had.", .open),
    ])
    XCTAssertEqual(RemarkKind.focus(of: "Did you take your medicine? Tell me the truth."),
                   "Did you take your medicine?")
  }

  // MARK: - Odd input

  func testEmptyAndPunctuationOnlyRemarksAreStatements() {
    assertKinds([("", .statement), ("   ", .statement), ("?", .statement), ("...", .statement)])
    XCTAssertEqual(RemarkKind.focus(of: ""), "")
  }

  func testCapitalsAndCurlyQuotesDoNotChangeTheKind() {
    assertKinds([
      ("WHAT DO YOU WANT FOR DINNER", .open),
      ("\u{201C}Do you want some tea?\u{201D}", .yesNo),
      ("It\u{2019}s cold in here, isn\u{2019}t it", .yesNo),
      ("don\u{2019}t you want some", .yesNo),
    ])
  }

  func testAVeryLongRemarkIsReadByItsLastQuestion() {
    let story = Array(repeating: "I went to the store and they were out of bread.", count: 40)
      .joined(separator: " ")
    XCTAssertEqual(RemarkKind.classify(story), .statement)
    XCTAssertEqual(RemarkKind.classify(story + " Is that okay?"), .yesNo)
    XCTAssertEqual(RemarkKind.focus(of: story + " Is that okay?"), "Is that okay?")
  }
}
