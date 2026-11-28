import EdgewiseCore
import XCTest

final class ReplyCheckTests: XCTestCase {
  private let yesNo = RemarkKind.yesNo.roles

  private func check(_ text: String, _ role: SlotRole?, remark: String? = nil,
                     context: [String]? = nil) -> String? {
    ReplyCheck.checked(text, role: role, answering: remark, context: context)
  }

  // MARK: - Lines that are never shown

  func testALineWithNoWordsIsNotShown() {
    XCTAssertNil(check("", .answer))
    XCTAssertNil(check(" ... ", .answer))
  }

  func testTheRequestsOwnWordingIsNeverSpoken() {
    // "The user wants tea." would be said aloud as if someone else were talking.
    for role in [SlotRole.yes, .no, .ask, .answer, .hinted] {
      XCTAssertNil(check("The user wants tea.", role), role.rawValue)
    }
    XCTAssertNil(check("The user wants tea.", nil))
    XCTAssertNil(check("The user's answer is soup.", .hinted))
    XCTAssertEqual(check("The usual, please.", .answer), "The usual, please.")
    XCTAssertEqual(check("The tea is cold.", .react), "The tea is cold.")
  }

  // MARK: - YES and NO hold what their label says

  func testAYesTileNeverOpensWithNo() {
    // A nod speaks the YES tile.
    let remark = "Did you take your medicine?"
    XCTAssertNil(check("No, I forgot it.", .yes, remark: remark))
    XCTAssertNil(check("Nope, not yet.", .yes, remark: remark))
    XCTAssertNil(check("Nah, I skipped it.", .yes, remark: remark))
    // The same line is right where a shake speaks it.
    XCTAssertEqual(check("No, I forgot it.", .no, remark: remark), "No, I forgot it.")

    // The slot falls back to the plain "Yes.", so a nod can only say yes.
    let text = "1. No, I forgot it.\n2. No, not yet.\n3. Which one?\n4. I'm not sure."
    let filled = ReplyParser.filling(ReplyParser.parse(text, roles: yesNo, echoOf: remark,
                                                       complete: true), roles: yesNo)
    XCTAssertEqual(filled.first?.slot, 0)
    XCTAssertEqual(filled.first?.text, "Yes.")
    XCTAssertEqual(filled.first?.role, .yes)
  }

  func testANoThatAgreesStaysOnTheYesTile() {
    // "No" followed by problem, worries and the like agrees.
    XCTAssertEqual(check("No problem.", .yes, remark: "Can you wait a minute?"), "No problem.")
    XCTAssertEqual(check("No worries, take your time.", .yes, remark: "Can you wait a minute?"),
                   "No worries, take your time.")
    // To "Do you mind ...?" the polite yes starts with no.
    XCTAssertEqual(check("No, I don't mind.", .yes, remark: "Do you mind if I open the window?"),
                   "No, I don't mind.")
    XCTAssertEqual(check("No, I don’t mind at all.", .yes,
                         remark: "Would you mind if Emily came along?"),
                   "No, I don’t mind at all.")
  }

  func testMindOnlyCountsWhereTheUserIsAskedWhetherTheyMind() {
    // "Never mind" is said all the time; a nod must still not speak "No, I forgot it."
    for remark in ["Never mind. Did you take your medicine?",
                   "never mind did you take your medicine",
                   "I changed my mind. Did you take your medicine?"] {
      XCTAssertNil(check("No, I forgot it.", .yes, remark: remark), remark)
    }
    XCTAssertNil(check("No, I didn't.", .yes, remark: "Did you change your mind?"))
    XCTAssertEqual(check("No, go ahead.", .yes, remark: "Mind if I sit here?"), "No, go ahead.")
    XCTAssertEqual(check("No, not at all.", .yes, remark: "You don't mind, do you?"),
                   "No, not at all.")
  }

  func testARefusalToDoYouMindStaysOnTheNoTile() {
    // Yes and no change places: the plain "No." in its place would let them open the window.
    let remark = "Do you mind if I open the window?"
    XCTAssertEqual(check("Yes, I do mind.", .no, remark: remark), "Yes, I do mind.")
    XCTAssertEqual(check("Yes, please keep it closed.", .no, remark: remark),
                   "Yes, please keep it closed.")
    XCTAssertNil(check("Yes, I do.", .no, remark: "Never mind. Do you want to come?"))
  }

  func testANoTileNeverOpensWithYes() {
    // A shake speaks the NO tile.
    let remark = "Do you want to come to dinner with us on Friday?"
    for line in ["Yes, I would love to come.", "Yeah, sure.", "Yep, I'll be there.", "Yup."] {
      XCTAssertNil(check(line, .no, remark: remark), line)
    }
    XCTAssertEqual(check("Yes, I would love to come.", .yes, remark: remark),
                   "Yes, I would love to come.")
    // Only the word itself counts, not words that start like it.
    XCTAssertEqual(check("Yesterday was too busy.", .no, remark: remark),
                   "Yesterday was too busy.")
    XCTAssertEqual(check("No, thank you.", .no, remark: remark), "No, thank you.")

    let roles = Array(repeating: Direction.no.role, count: 4)
    let text = "1. No, I cannot come.\n2. Yes, I would love to come.\n3. I'm busy that day."
      + "\n4. Not this Friday."
    let filled = ReplyParser.filling(ReplyParser.parse(text, roles: roles, echoOf: remark,
                                                       complete: true), roles: roles)
    XCTAssertEqual(filled.map(\.slot), [0, 1, 2, 3])
    XCTAssertEqual(filled[1].text, "No.")
  }

  // MARK: - The ASK tile asks

  func testAYesOrNoInFrontOfAnOpenAnswerOrAChoiceIsTakenOff() {
    XCTAssertEqual(check("Yes, I want soup.", .answer, remark: "What would you like for lunch?"),
                   "I want soup.")
    XCTAssertEqual(check("Yes, something healthy.", .answer), "Something healthy.")
    XCTAssertEqual(check("No, I want the lights off.", .first,
                         remark: "Do you want the lights off, or a little on?"),
                   "I want the lights off.")
    XCTAssertEqual(check("Yes, I want coffee.", .second), "I want coffee.")
  }

  func testOnlyAYesOrNoSetOffAsAnOpenerIsTakenOff() {
    XCTAssertEqual(check("No one called today.", .answer), "No one called today.")
    XCTAssertEqual(check("No, thanks.", .answer), "No, thanks.")
    XCTAssertEqual(check("Nobody, really.", .answer), "Nobody, really.")
    // Where a yes or a no is the answer, or a natural way to react, it stays.
    XCTAssertEqual(check("Yes, I took it.", .yes, remark: "Did you take your medicine?"),
                   "Yes, I took it.")
    XCTAssertEqual(check("Yes, that is wonderful!", .react), "Yes, that is wonderful!")
    XCTAssertEqual(check("No, I want water.", .neither), "No, I want water.")
  }

  func testAnAskTileIsAQuestion() {
    XCTAssertNil(check("I want to know more.", .ask))
    XCTAssertNil(check("Tell me about it.", .ask))
    // The same line is fine in a slot that is not a question.
    XCTAssertEqual(check("I want to know more.", .answer), "I want to know more.")

    let text = "1. Yes, I did.\n2. No, not yet.\n3. I want to know more.\n4. I'm not sure."
    let filled = ReplyParser.filling(ReplyParser.parse(text, roles: yesNo, complete: true),
                                     roles: yesNo)
    XCTAssertEqual(filled.map(\.text), ["Yes, I did.", "No, not yet.", "Why do you ask?",
                                        "I'm not sure."])
  }

  func testShortAndUnmarkedQuestionsStayOnTheAskTile() {
    // Each ends in a question mark; "feel" is not a medical word.
    for line in ["Tired?", "Why?", "How do you feel now?", "Celebrate?"] {
      XCTAssertEqual(check(line, .ask, remark: "I got the job!", context: []), line)
    }
    // Speech-like questions without the mark start with a question word or an auxiliary.
    XCTAssertEqual(check("What time is it", .ask), "What time is it")
    XCTAssertEqual(check("What’s the plan", .ask), "What’s the plan")
    XCTAssertEqual(check("Can we go later", .ask), "Can we go later")
  }

  func testTheUserIsNeverAskedHowTheyFeel() {
    // Only the user knows whether they are tired.
    let remark = "How are you feeling this afternoon? Did you take your medicine?"
    for line in ["Am I tired?", "Am I tired yet?", "Am I tired again?",
                 "Am I tired this afternoon?", "Am I hungry?", "Am I cold?"] {
      XCTAssertNil(check(line, .ask, remark: remark, context: []), line)
    }
    let text = "1. Yes, I took my medicine.\n2. No, I did not take it.\n3. Am I tired?"
      + "\n4. I will check later."
    let filled = ReplyParser.filling(ReplyParser.parse(text, roles: yesNo, echoOf: remark,
                                                       complete: true), roles: yesNo)
    // "I will check later." has the user go and check; the plain stand-in takes its place.
    XCTAssertEqual(filled.map(\.text), ["Yes, I took my medicine.", "No, I did not take it.",
                                        "Why do you ask?", "I'm not sure."])
  }

  // MARK: - Speaking from the user's side

  func testTheUserIsNotAskedWhatTheyDid() {
    let medicine = "Did you take your medicine?"
    XCTAssertNil(check("Did I forget again?", .ask, remark: medicine, context: []))
    XCTAssertNil(check("Did I sleep well last night?", .ask,
                       remark: "Did you sleep well last night?", context: []))
    XCTAssertNil(check("Why am I so tired now?", .ask, remark: "I'm so tired today.",
                       context: []))
    // What the other person can answer stays.
    XCTAssertEqual(check("Did I miss lunch?", .ask, remark: "It's two o'clock.", context: []),
                   "Did I miss lunch?")
    XCTAssertEqual(check("Am I late for dinner?", .ask, context: []), "Am I late for dinner?")
    XCTAssertEqual(check("Did you sleep well too?", .ask,
                         remark: "Did you sleep well last night?", context: []),
                   "Did you sleep well too?")
  }

  func testTheNotSureTileDoesNotSendTheUserToCheck() {
    XCTAssertNil(check("I am unsure, I will check later.", .unsure, remark: "Are you scared?"))
    XCTAssertNil(check("I'll check later.", .unsure, remark: "You okay"))
    XCTAssertEqual(check("I am not sure yet.", .unsure), "I am not sure yet.")
    XCTAssertEqual(check("Maybe later.", .unsure), "Maybe later.")
  }

  func testAnOfferIsAcceptedOrDeclinedNotDoneByTheUser() {
    let window = "Should I open the window a little?"
    XCTAssertEqual(check("Yes, I will open it.", .yes, remark: window), "Yes, please.")
    XCTAssertEqual(check("No, I will not open it.", .no, remark: window), "No, thank you.")
    XCTAssertEqual(check("No, I won't open it.", .no, remark: window), "No, thank you.")
    XCTAssertEqual(check("Yes, I'll call her.", .yes,
                         remark: "Do you want me to call the nurse?"), "Yes, please.")
    XCTAssertEqual(check("Yes, I want to stay.", .yes,
                         remark: "Do you want me to stay a bit longer?"), "Yes, please.")
    XCTAssertEqual(check("Yes, I want you to stay.", .yes,
                         remark: "Do you want me to stay a bit longer?"),
                   "Yes, I want you to stay.")
    // A reply that already speaks from the user's side is kept as written.
    XCTAssertEqual(check("Yes, I want the window open.", .yes, remark: window),
                   "Yes, I want the window open.")
    XCTAssertEqual(check("No, keep it closed.", .no, remark: window), "No, keep it closed.")
    // Nothing is offered: the user really is the one who would come.
    XCTAssertEqual(check("Yes, I will come.", .yes,
                         remark: "Do you want to come to dinner with us on Friday?"),
                   "Yes, I will come.")
    // "What should I do?" offers nothing.
    XCTAssertEqual(check("Yes, I will do it.", .yes, remark: "What should I do?"),
                   "Yes, I will do it.")
  }

  func testAnOfferIsDeclinedNotTakenOverByTheUser() {
    XCTAssertEqual(check("No, I want to go.", .no,
                         remark: "Do you want me to stay a little longer?"), "No, I want to go.")
    XCTAssertEqual(check("No, I don't want to talk.", .no,
                         remark: "Should I tell the doctor you've been having trouble sleeping?"),
                   "No, I don't want to talk.")
    XCTAssertEqual(check("No, I'm fine.", .no,
                         remark: "Do you want me to stay a little longer?"), "No, I'm fine.")
    // Nothing is offered: the user's own plan is kept.
    XCTAssertEqual(check("No, I want to go home.", .no,
                         remark: "Do you want to stay here tonight?"), "No, I want to go home.")
  }

  func testAQuestionAboutTheSpeakerIsNotAnOffer() {
    XCTAssertEqual(check("Yes, I will be fine.", .yes, remark: "Should I be worried?"),
                   "Yes, I will be fine.")
    XCTAssertEqual(check("No, I will be fine.", .no, remark: "Should I be worried?"),
                   "No, I will be fine.")
    XCTAssertEqual(check("Yes, I will ask.", .yes, remark: "Can I ask you something?"),
                   "Yes, I will ask.")
    // An offer put as "want me to" stays an offer whatever its verb.
    XCTAssertEqual(check("Yes, I want you to be quiet.", .yes,
                         remark: "Do you want me to be quiet?"), "Yes, I want you to be quiet.")
    XCTAssertEqual(check("No, I will not be quiet.", .no, remark: "Do you want me to be quiet?"),
                   "No, thank you.")
  }

  func testAskingIsAnOfferOnlyWhenNobodyIsAskedLeaveToSpeak() {
    XCTAssertEqual(check("Yes, I will ask her.", .yes,
                         remark: "Should I ask the nurse for another blanket?"), "Yes, please.")
    XCTAssertEqual(check("No, I will not ask.", .no,
                         remark: "Shall I ask them to bring your lunch?"), "No, thank you.")
    // "Can I ask, …" only opens the question that offers.
    XCTAssertEqual(check("Yes, I will call Emily.", .yes,
                         remark: "Can I ask, do you want me to call Emily?"), "Yes, please.")
    XCTAssertEqual(check("Yes, I will ask.", .yes, remark: "Can I ask?"), "Yes, I will ask.")
  }

  func testTheVerbOfAnOfferComesAfterAnAdverbAndNotAfterHaveOrNot() {
    XCTAssertEqual(check("Yes, I will leave it.", .yes, remark: "Should I just leave it?"),
                   "Yes, please.")
    XCTAssertEqual(check("Yes, I will bring it.", .yes, remark: "Could I also bring tea?"),
                   "Yes, please.")
    // Asking about something done, borrowing and "not" offer nothing.
    XCTAssertEqual(check("Yes, I would have liked that.", .yes,
                         remark: "Should I have called first?"), "Yes, I would have liked that.")
    XCTAssertEqual(check("Why didn't you call?", .ask, remark: "Should I have called first?"),
                   "Why didn't you call?")
    XCTAssertEqual(check("Yes, I can borrow it.", .yes,
                         remark: "Could I possibly borrow your charger?"), "Yes, I can borrow it.")
    XCTAssertEqual(check("No, I will tell her.", .no, remark: "Should I not tell her?"),
                   "No, I will tell her.")
  }

  func testWhatSomeoneElseWantsIsNotAnOffer() {
    for remark in ["Does Emily want me to pick her up?",
                   "Did the doctor want me to wait outside?",
                   "Do they need me to sign anything?",
                   "You don't want me to stay, do you?"] {
      XCTAssertEqual(check("No, I want to rest.", .no, remark: remark), "No, I want to rest.",
                     remark)
    }
    XCTAssertEqual(check("No, I want to rest.", .no, remark: "Would you like me to stay?"),
                   "No, I want to rest.")
  }

  func testUnderAnOfferTheQuestionBackMayAskForHelp() {
    // "me" after "help" is the user asking, not taking the offer on.
    XCTAssertEqual(check("Could you help me get up?", .ask, remark: "Can I get you anything?"),
                   "Could you help me get up?")
    XCTAssertEqual(check("Can you help me sit up?", .ask, remark: "Can I help you with that?"),
                   "Can you help me sit up?")
    XCTAssertEqual(check("Will I be able to go home?", .ask,
                         remark: "Do you want me to be honest?"), "Will I be able to go home?")
    XCTAssertNil(check("When do I take my pills?", .ask,
                       remark: "Do you want me to take your tray?"))
    XCTAssertNil(check("Can I get more pillows?", .ask, remark: "Can I get you anything?"))
  }

  func testFourNoRepliesToAnOfferAreNotAllMadeThanks() {
    let roles = Array(repeating: Direction.no.role, count: 4)
    let text = "1. No, I'll be fine on my own.\n2. No, I want to rest now.\n"
      + "3. No, I will manage.\n4. No, I don't want to keep you."
    let parsed = ReplyParser.parse(text, roles: roles,
                                   echoOf: "Do you want me to stay a little longer?",
                                   context: [], complete: true)
    XCTAssertEqual(parsed.map(\.text), ["No, I'll be fine on my own.", "No, I want to rest now.",
                                        "No, I will manage.", "No, I don't want to keep you."])
  }

  func testAnOfferToLeaveIsNotDeclinedWithThanks() {
    XCTAssertEqual(check("No, I'll miss you.", .no, remark: "Should I go?"), "No, I'll miss you.")
  }

  func testUnderAnOfferTheQuestionBackDoesNotSwapPlacesOrAskWhy() {
    let raise = "Should I raise the head of your bed a little?"
    let stay = "Do you want me to stay a little longer?"
    XCTAssertEqual(check("Why does the head need raising?", .ask, remark: raise),
                   "Why does the head need raising?")
    XCTAssertNil(check("Should I raise it more later?", .ask, remark: raise))
    XCTAssertNil(check("Why do you want me to stay?", .ask, remark: stay))
    XCTAssertEqual(check("Can you stay until Emily comes?", .ask, remark: stay),
                   "Can you stay until Emily comes?")
  }

  func testAChoiceBetweenOffersAsksForOne() {
    let call = "Should I call Emily now or after dinner?"
    XCTAssertEqual(check("I should call Emily now.", .first, remark: call),
                   "Call Emily now, please.")
    XCTAssertEqual(check("I will call her after dinner.", .second, remark: call),
                   "Call her after dinner, please.")
    XCTAssertEqual(check("I'll call her now.", .first, remark: call), "Call her now, please.")
    XCTAssertEqual(check("After dinner is better.", .second, remark: call),
                   "After dinner is better.")
    // Not an offer: the user's own choice is kept.
    XCTAssertEqual(check("I will watch a movie.", .first,
                         remark: "Do you want to watch a movie or go for a walk?"),
                   "I will watch a movie.")
  }

  func testARefusalCutOffAfterWantIsFinished() {
    XCTAssertEqual(check("No, I do not want.", .no,
                         remark: "Do you want to come to dinner with us on Friday?"),
                   "No, I do not want to.")
    XCTAssertEqual(check("No, I don't want.", .no,
                         remark: "Do you want to talk about the funeral?"),
                   "No, I don't want to.")
    // "to" would be the wrong word after "Do you want some water?".
    XCTAssertEqual(check("No, I do not want.", .no, remark: "Do you want some water?"),
                   "No, I do not want.")
    XCTAssertEqual(check("No, I do not want water.", .no, remark: "Do you want to drink?"),
                   "No, I do not want water.")
  }

  func testAmIQuestionsTheOtherPersonCanAnswerStay() {
    // Only "am I" with a feeling is dropped.
    XCTAssertEqual(check("Am I late for dinner?", .ask), "Am I late for dinner?")
    XCTAssertEqual(check("Am I coming with you?", .ask), "Am I coming with you?")
    XCTAssertEqual(check("Are you tired?", .ask), "Are you tired?")
  }

  // MARK: - A medical question out of nowhere

  /// A self-test conversation up to the dinner question.
  private let dinnerHistory = [
    Turn(speaker: .partner, text: "Emily called. Do you want to go to the Mariners game on"
           + " Sunday, or have lunch at home?"),
    Turn(speaker: .user, text: "Let's go to the game!"),
    Turn(speaker: .partner, text: "Great. Do you want me to get tickets near the front?"),
    Turn(speaker: .partner, text: "How was your day?"),
    Turn(speaker: .user, text: "Pretty good, thanks."),
    Turn(speaker: .partner,
         text: "How are you feeling this afternoon? Did you take your medicine?"),
    Turn(speaker: .partner, text: "The insurance company denied the wheelchair again."),
    Turn(speaker: .partner, text: "I got the job!"),
    Turn(speaker: .partner, text: "What do you want for dinner?"),
  ]

  func testAMedicalQuestionUnderADinnerQuestionIsDropped() {
    // The medicine would come from a remark four turns earlier, not from the dinner question,
    // the news before it or a remembered fact.
    let remark = "What do you want for dinner?"
    let context = ReplyCheck.context(history: dinnerHistory, pendingPartner: nil, facts: [])
    XCTAssertEqual(context, ["I got the job!"])
    XCTAssertNil(check("How is the medicine working?", .ask, remark: remark, context: context))
    XCTAssertNil(check("Did the doctor call?", .ask, remark: remark, context: context))
    // Without a context the check is off.
    XCTAssertEqual(check("How is the medicine working?", .ask, remark: remark),
                   "How is the medicine working?")
    // Only the ASK tile is checked, so no answer is ever lost to this rule.
    XCTAssertEqual(check("I need my pills first.", .answer, remark: remark, context: context),
                   "I need my pills first.")

    let text = "1. I want chicken tonight.\n2. I need help deciding.\n3. How is the medicine"
      + " working?\n4. I do not know."
    let roles = RemarkKind.open.roles
    let filled = ReplyParser.filling(ReplyParser.parse(text, roles: roles, echoOf: remark,
                                                       context: context, complete: true),
                                     roles: roles)
    XCTAssertEqual(filled[2].text, "Can you tell me more?")
  }

  func testAMedicalQuestionStaysWhenTheRemarkIsAboutHealth() {
    let history = Array(dinnerHistory.prefix(6))
    let remark = "How are you feeling this afternoon? Did you take your medicine?"
    let context = ReplyCheck.context(history: history, pendingPartner: nil, facts: [])
    XCTAssertEqual(check("Did you check my symptoms?", .ask, remark: remark, context: context),
                   "Did you check my symptoms?")
  }

  func testACallbackToThePreviousRemarkStays() {
    // There is no general drift rule: a callback and a drift look the same in words.
    let history = Array(dinnerHistory.prefix(3))
    let remark = "Great. Do you want me to get tickets near the front?"
    let context = ReplyCheck.context(history: history, pendingPartner: nil, facts: [])
    XCTAssertEqual(context, ["Emily called. Do you want to go to the Mariners game on Sunday,"
                               + " or have lunch at home?", "Let's go to the game!"])
    XCTAssertEqual(check("Is it sunny on Sunday?", .ask, remark: remark, context: context),
                   "Is it sunny on Sunday?")
  }

  func testAMedicalQuestionStaysAfterAnExchangeAboutMedicine() {
    // The remark says "it", the exchange before it says what "it" is.
    let history = [Turn(speaker: .partner, text: "Did you take your medicine?"),
                   Turn(speaker: .user, text: "No, I forgot.")]
    let remark = "Okay. Do you want it now?"
    let context = ReplyCheck.context(history: history, pendingPartner: remark, facts: [])
    XCTAssertEqual(check("Is it time for my medicine?", .ask, remark: remark, context: context),
                   "Is it time for my medicine?")
    // Without that exchange the same question would come out of nowhere.
    XCTAssertNil(check("Is it time for my medicine?", .ask, remark: remark, context: []))
    // A fact sent with the request counts as well.
    let facts = [MemoryFact(text: "Takes blood pressure pills in the morning.", tier: .deviceOnly)]
    let withFact = ReplyCheck.context(history: [], pendingPartner: remark, facts: facts)
    XCTAssertEqual(check("Is it time for my medicine?", .ask, remark: remark, context: withFact),
                   "Is it time for my medicine?")
  }

  func testAskingForHelpIsNeverDropped() {
    // Nothing before it is about health, and it is still the right thing to be able to say.
    let remark = "What do you want for dinner?"
    let context = ReplyCheck.context(history: dinnerHistory, pendingPartner: nil, facts: [])
    for line in ["Can you call the nurse?", "Could you bring my medicine?",
                 "Can I have my pills?", "Should we call the doctor?",
                 "Please can you call the doctor?"] {
      XCTAssertEqual(check(line, .ask, remark: remark, context: context), line)
    }
    XCTAssertEqual(check("Can you call the nurse?", .ask, remark: "Are you okay?", context: []),
                   "Can you call the nurse?")
    // A question about the medicine itself is still out of nowhere there.
    XCTAssertNil(check("Where are my pills?", .ask, remark: remark, context: context))
    XCTAssertNil(check("What did the nurse say?", .ask, remark: remark, context: context))
  }

  func testAMedicineQuestionStaysUnderAnAllergyQuestion() {
    XCTAssertEqual(check("Is this medicine safe?", .ask,
                         remark: "Are you allergic to penicillin?", context: []),
                   "Is this medicine safe?")
  }

  func testWordsThatOnlyLookMedicalAreKept() {
    let remark = "Are you comfortable?"
    for line in ["Where is my other pillow?", "Is the nursery open today?",
                 "Where is my tablet?"] {
      XCTAssertEqual(check(line, .ask, remark: remark, context: []), line)
    }
  }

  func testAMedicalQuestionStaysWhenHealthIsNamedInOtherWords() {
    let question = "Is it time for my medicine?"
    // The fact was sent because the remark names the drug; only its dosing says health.
    let named = "Did you take your riluzole?"
    let facts = [MemoryFact(text: "Takes riluzole twice a day.", tier: .deviceOnly)]
    let context = ReplyCheck.context(history: [Turn(speaker: .partner, text: named)],
                                     pendingPartner: nil, facts: facts)
    XCTAssertEqual(context, ["Takes riluzole twice a day."])
    XCTAssertEqual(check(question, .ask, remark: named, context: context), question)
    XCTAssertNil(check(question, .ask, remark: named, context: []))
    for remark in ["Did the drugs help?", "I'm going to the pharmacy. Do you need anything?",
                   "Did you take your meds?"] {
      XCTAssertEqual(check(question, .ask, remark: remark, context: []), question, remark)
    }
  }

  // MARK: - Near duplicates

  func testTheSameRefusalInOtherWordsIsANearDuplicate() {
    XCTAssertTrue(ReplyCheck.isNearDuplicate("No, I cannot come.", "No, I will not come."))
    XCTAssertTrue(ReplyCheck.isNearDuplicate("No, I can't come.", "No, I won’t come."))
    XCTAssertFalse(ReplyCheck.isNearDuplicate("I cannot join dinner.", "I cannot attend dinner."))
    XCTAssertFalse(ReplyCheck.isNearDuplicate("No, I cannot come.", "I cannot join dinner."))
  }

  func testOneDifferentWordIsNotANearDuplicate() {
    XCTAssertFalse(ReplyCheck.isNearDuplicate("It was quiet.", "It was busy."))
    XCTAssertFalse(ReplyCheck.isNearDuplicate("I want pasta.", "I want pizza."))
    XCTAssertFalse(ReplyCheck.isNearDuplicate("My day was okay.", "My day was good."))
  }

  func testWordsThatOnlyStartAlikeAreNotNearDuplicates() {
    for (one, two) in [("I need rest.", "I need the restroom."),
                       ("I need a bath.", "I need the bathroom."),
                       ("Maybe next week.", "Maybe next weekend."),
                       ("I want salad.", "I want salami.")] {
      XCTAssertFalse(ReplyCheck.isNearDuplicate(one, two), "\(one) / \(two)")
    }
    XCTAssertTrue(ReplyCheck.isNearDuplicate("I want front seats.", "I want a front seat."))
    XCTAssertTrue(ReplyCheck.isNearDuplicate("I'm busy that day.", "I am busy that day"))
  }

  func testAQuestionAndAStatementAreNotNearDuplicates() {
    XCTAssertFalse(ReplyCheck.isNearDuplicate("Can we go in the morning?",
                                              "We can go in the morning."))
    XCTAssertTrue(ReplyCheck.isNearDuplicate("Can we go in the morning?",
                                             "Could we go in the morning?"))
  }

  func testOppositeAnswersAreNotNearDuplicates() {
    // The same words, but one says yes and the other no.
    XCTAssertFalse(ReplyCheck.isNearDuplicate("Yes, I want front seats.",
                                              "No, I don’t need front seats."))
  }

  func testRepliesWithNoContentWordAreNeverNearDuplicates() {
    let first = ["No.", "Not today.", "No, thank you.", "No, sorry."]
    let second = ["No, I can’t come.", "No, I’m busy.", "No, I’ll stay home.",
                  "No, I don’t want to."]
    for replies in [first, second] {
      for (index, one) in replies.enumerated() {
        for two in replies[(index + 1)...] {
          XCTAssertFalse(ReplyCheck.isNearDuplicate(one, two), "\(one) / \(two)")
        }
      }
    }
    XCTAssertFalse(ReplyCheck.isNearDuplicate("No.", "No, thank you."))
  }

  // MARK: - Asking the same question back

  func testAnOpenQuestionAboutTheUserCanBeHandedBack() {
    XCTAssertTrue(ReplyCheck.handsBack("How was your day?"))
    XCTAssertTrue(ReplyCheck.handsBack("Hi there. What do you want for dinner?"))
    XCTAssertTrue(ReplyCheck.handsBack("Where did you go today?"))
    XCTAssertEqual(ReplyCheck.sameQuestionBack, "What about you?")
  }

  func testOtherRemarksAreNotHandedBack() {
    XCTAssertFalse(ReplyCheck.handsBack("Did you take your medicine?"))
    XCTAssertFalse(ReplyCheck.handsBack("How was the trip?"))
    XCTAssertFalse(ReplyCheck.handsBack("Why do you say that?"))
    XCTAssertFalse(ReplyCheck.handsBack("I had a long day. What about you?"))
    XCTAssertFalse(ReplyCheck.handsBack("I got the job!"))
  }

  // MARK: - Context

  func testTheContextOfACommittedRemarkIsTheExchangeBeforeIt() {
    let history = [Turn(speaker: .partner, text: "Did you sleep well?"),
                   Turn(speaker: .user, text: "Not really."),
                   Turn(speaker: .partner, text: "Do you want coffee?"),
                   Turn(speaker: .user, text: "Yes, please."),
                   Turn(speaker: .partner, text: "Should I open the window?")]
    let facts = [MemoryFact(text: "Likes strong coffee.", tier: .shareable)]
    XCTAssertEqual(ReplyCheck.context(history: history, pendingPartner: nil, facts: facts),
                   ["Do you want coffee?", "Yes, please.", "Likes strong coffee."])
  }

  func testTheContextOfAPendingRemarkKeepsTheLastCommittedOne() {
    let history = [Turn(speaker: .partner, text: "Did you sleep well?"),
                   Turn(speaker: .user, text: "Not really."),
                   Turn(speaker: .partner, text: "Do you want coffee?")]
    XCTAssertEqual(ReplyCheck.context(history: history, pendingPartner: "Should I open the",
                                      facts: []),
                   ["Do you want coffee?"])
    // With only the user's own lines, all of them are kept.
    let spoken = [Turn(speaker: .user, text: "Hello."), Turn(speaker: .user, text: "I'm tired.")]
    XCTAssertEqual(ReplyCheck.context(history: spoken, pendingPartner: "Oh no.", facts: []),
                   ["Hello.", "I'm tired."])
    XCTAssertEqual(ReplyCheck.context(history: [], pendingPartner: nil, facts: []), [])
  }

  func testAdviceAndLeaveKeepTheirWhyQuestionAndTheirOwnNo() {
    XCTAssertEqual(check("Why do you want to marry him?", .ask, remark: "Should I marry him?"),
                   "Why do you want to marry him?")
    XCTAssertEqual(check("Why do you need it?", .ask, remark: "Can I take your blood pressure?"),
                   "Why do you need it?")
    XCTAssertEqual(check("No, I will miss the garden.", .no, remark: "Should I sell the house?"),
                   "No, I will miss the garden.")
    XCTAssertEqual(check("No, I'll get cold.", .no, remark: "Should I open the window?"),
                   "No, I'll get cold.")
    // A clear offer still drops "Why…?" and a question that swaps places.
    XCTAssertNil(check("Why do you want to stay?", .ask, remark: "Do you want me to stay?"))
    XCTAssertNil(check("Should I call her now?", .ask, remark: "Should I call Emily?"))
  }
}
