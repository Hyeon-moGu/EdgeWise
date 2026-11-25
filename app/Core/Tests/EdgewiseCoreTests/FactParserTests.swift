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

  // MARK: - The whole path a fact takes

  private let lakeHouse = "Do you still like going to the lake house in summer?"
  private let lakeHouseReply = "Yes, I go every July with my brother Tom."

  /// What the app keeps of one model answer: the exchange gives the source, the model's
  /// first line is parsed, and the fact is checked against the source.
  private func kept(_ modelText: String, partner: String,
                    spoken: String) -> FactParser.FoundFact? {
    let source = FactParser.groundingSource(partner: partner, spoken: spoken)
    guard let fact = FactParser.parse(modelText).first,
          FactParser.isGrounded(fact.text, in: source) else { return nil }
    return fact
  }

  func testAFactWrittenAboutTheUserIsKeptWithoutItsSubject() {
    // Measured (selftest-1123-234629): this line was lost because "user" was never said.
    XCTAssertEqual(kept("[private] The user has a brother named Tom.", partner: lakeHouse,
                        spoken: lakeHouseReply),
                   .init(text: "Has a brother named Tom.", sensitive: true))
  }

  func testOnlyALeadingSubjectIsRemoved() {
    XCTAssertEqual(FactParser.canonical("The user has a brother named Tom."),
                   "Has a brother named Tom.")
    XCTAssertEqual(FactParser.canonical("the person likes tea."), "Likes tea.")
    XCTAssertEqual(FactParser.canonical("User loves the Mariners."), "Loves the Mariners.")
    XCTAssertEqual(FactParser.canonical("He has two cats."), "Has two cats.")
    XCTAssertEqual(FactParser.canonical("has a dog named Max."), "Has a dog named Max.")
    // A name that starts like a subject is not a subject.
    XCTAssertEqual(FactParser.canonical("Shelly is a sister."), "Shelly is a sister.")
    XCTAssertEqual(FactParser.canonical("Tom is a brother."), "Tom is a brother.")
  }

  func testTheModelsUsualLakeHouseFactsAreStillKept() {
    // Measured: 8 of 10 self-test runs wrote the first line, one wrote the second.
    XCTAssertEqual(kept("[private] Has a brother named Tom.", partner: lakeHouse,
                        spoken: lakeHouseReply),
                   .init(text: "Has a brother named Tom.", sensitive: true))
    XCTAssertEqual(kept("Goes to the lake house every July with Tom.", partner: lakeHouse,
                        spoken: lakeHouseReply)?.text,
                   "Goes to the lake house every July with Tom.")
  }

  func testEveryNameAndNumberInAFactMustHaveBeenSaid() {
    XCTAssertNil(kept("Has a brother named Bob.", partner: lakeHouse, spoken: lakeHouseReply))
    let pets = "Do you have pets?"
    XCTAssertNil(kept("Has a cat named Felix.", partner: pets, spoken: "My dog Felix is ten."))
    XCTAssertNotNil(kept("Has a dog named Felix.", partner: pets, spoken: "My dog Felix is ten."))
    XCTAssertNotNil(kept("Has two cats.", partner: pets, spoken: "I have two cats."))
    XCTAssertNil(kept("Has 2 cats.", partner: pets, spoken: "I have two cats."))
    let diagnosis = "When were you diagnosed?"
    let said = "I was diagnosed with ALS two years ago."
    XCTAssertEqual(kept("[private] Was diagnosed with ALS two years ago.", partner: diagnosis,
                        spoken: said),
                   .init(text: "Was diagnosed with ALS two years ago.", sensitive: true))
    XCTAssertNil(kept("[private] Was diagnosed with MS two years ago.", partner: diagnosis,
                      spoken: said))
  }

  func testAFactMustHaveThePolarityThatWasSaid() {
    let fish = "Do you like fish?"
    XCTAssertNil(kept("Likes fish.", partner: fish, spoken: "I don't like fish anymore."))
    XCTAssertEqual(kept("Does not like fish anymore.", partner: fish,
                        spoken: "I don't like fish anymore.")?.text,
                   "Does not like fish anymore.")
    // Agreeing with a negative question confirms the negative.
    let negative = "You don't like fish, right?"
    XCTAssertNotNil(kept("Does not like fish.", partner: negative, spoken: "Right."))
    XCTAssertNil(kept("Likes fish.", partner: negative, spoken: "Right."))
  }

  func testCannotAndAllergicKeepTheirOwnPolarity() {
    let allergies = "Any allergies?"
    let said = "I can't eat nuts, I'm allergic."
    XCTAssertNotNil(kept("Is allergic to nuts.", partner: allergies, spoken: said))
    XCTAssertNotNil(kept("Cannot eat nuts.", partner: allergies, spoken: said))
  }

  func testALeadingNoDoesNotMakeTheRestNegative() {
    let coffee = "Do you want coffee?"
    let said = "No, I always drink green tea in the morning."
    XCTAssertEqual(kept("Drinks green tea in the morning.", partner: coffee, spoken: said)?.text,
                   "Drinks green tea in the morning.")
    XCTAssertNil(kept("Wants coffee.", partner: coffee, spoken: said))
  }

  func testTheOtherPersonsOwnNewsIsNotConfirmedByAYes() {
    XCTAssertNil(kept("Has a sister named Ann who is a nurse.",
                      partner: "My sister Ann is a nurse, did you know?", spoken: "Yes."))
    XCTAssertNil(kept("Has a sister named Ann who is a nurse.",
                      partner: "Do you know my sister Ann is a nurse?", spoken: "Yes."))
    // Their trip, and a passing plan besides.
    let trip = "I'm going to Seattle next week, want to come?"
    XCTAssertEqual(FactParser.parse("Is going to Seattle next week."), [])
    XCTAssertNil(kept("Is going to Seattle next week.", partner: trip, spoken: "Yes!"))
    XCTAssertFalse(FactParser.isGrounded("Is going to Seattle.",
                                         in: FactParser.groundingSource(partner: trip,
                                                                        spoken: "Yes!")))
  }

  func testAYesConfirmsAQuestionAboutTheUser() {
    XCTAssertNotNil(kept("Has a daughter named Emily.", partner: "Is Emily your daughter?",
                         spoken: "Yes."))
    XCTAssertNotNil(kept("Loves the Mariners.", partner: "You love the Mariners.",
                         spoken: "Yes!"))
    XCTAssertNotNil(kept("Has a brother named Tom who lives in Boston.",
                         partner: "Does your brother Tom still live in Boston?", spoken: "Yes."))
  }

  func testAYesConfirmsOnlyTheQuestionItAnswers() {
    XCTAssertNil(kept("Likes fish.", partner: "Do you like fish? Do you want some tonight?",
                      spoken: "Yes."))
    XCTAssertNotNil(kept("Likes fish.", partner: "Do you like fish?", spoken: "Yes."))
  }

  func testAYesToADidQuestionConfirmsNothing() {
    let medicine = "Did you take your medicine?"
    let said = "Yes, I took it twice."  // A real tile from selftest-1124-014058.
    XCTAssertEqual(FactParser.groundingSource(partner: medicine, spoken: said), said)
    XCTAssertNil(kept("Takes medicine twice.", partner: medicine, spoken: said))
  }

  func testWhatTheUserSaysAboutTheOtherPersonIsNotAboutTheUser() {
    XCTAssertEqual(FactParser.groundingSource(partner: "Nice soup.",
                                              spoken: "You always make great soup."), "")
    XCTAssertNil(kept("Makes great soup.", partner: "Nice soup.",
                      spoken: "You always make great soup."))
  }

  func testAQuestionTheUserAsksIsNotMined() {
    XCTAssertFalse(FactParser.isWorthMining(partner: "What time is the game?",
                                            spoken: "Is the game at noon?"))
    XCTAssertEqual(FactParser.groundingSource(partner: "What time is the game?",
                                              spoken: "Is the game at noon?"), "")
  }

  func testWhatHappenedOrIsNeededNowIsNotAFactAboutThePerson() {
    // Found in review, 2026-11-25; "Has slept well." was stored in three evaluation runs.
    for fact in ["Has slept well.", "Has eaten.", "Has already taken pills.", "Is scared.",
                 "Is ready for bed.", "Is comfortable with the mask on.", "Needs the bathroom.",
                 "Needs more morphine.", "Is worried about the surgery."] {
      XCTAssertFalse(FactParser.isLasting(fact), fact)
    }
    for fact in ["Has lived in Seattle for twenty years.", "Has never liked coffee.",
                 "Has been married since 1980.", "Has a brother named Tom.",
                 "Needs a wheelchair.", "Needs help with stairs.", "Is scared of dogs.",
                 "Is good at chess."] {
      XCTAssertTrue(FactParser.isLasting(fact), fact)
    }
  }

  func testAFactThatRestsOnAYesAloneMustBeOfAKindThatLasts() {
    func kept(_ fact: String, partner: String, spoken: String) -> [String] {
      FactParser.kept(FactParser.parse(fact), partner: partner, spoken: spoken).map(\.text)
    }
    // A nod to a question about the moment leaves nothing behind.
    XCTAssertEqual(kept("Has pain in the back.", partner: "Do you have pain in your back?",
                        spoken: "Yes."), [])
    XCTAssertEqual(kept("Is hungry for soup.", partner: "Are you hungry for soup?",
                        spoken: "Yes."), [])
    XCTAssertEqual(kept("Goes outside in the garden.",
                        partner: "Do you go outside in the garden?", spoken: "Yes."), [])
    // Who is in their life, what they like, what they have: kept.
    XCTAssertEqual(kept("Emily is a daughter.", partner: "Is Emily your daughter?",
                        spoken: "Yes."), ["Emily is a daughter."])
    XCTAssertEqual(kept("Likes fish.", partner: "Do you like fish?", spoken: "Yes."),
                   ["Likes fish."])
    XCTAssertEqual(kept("Has diabetes.", partner: "Do you have diabetes?", spoken: "Yes."),
                   ["Has diabetes."])
    // What the user said in their own words is judged as before.
    XCTAssertEqual(kept("Goes outside in the garden every morning.", partner: "What do you do?",
                        spoken: "I go outside in the garden every morning."),
                   ["Goes outside in the garden every morning."])
  }

  func testPassingStatesAreNotKept() {
    let feeling = "How are you feeling?"
    for fact in ["Is tired today.", "Is tired.", "Is feeling okay right now."] {
      XCTAssertNil(kept(fact, partner: feeling, spoken: "I'm tired today."), fact)
    }
    XCTAssertNil(kept("Slept well.", partner: "Did you sleep well last night?",
                      spoken: "Yes, I slept well."))
  }

  func testOneDaysPlansAndWishesAreNotKept() {
    XCTAssertNil(kept("Wants pizza for dinner.", partner: "What do you want for dinner?",
                      spoken: "I want pizza."))
    XCTAssertNil(kept("Is busy on Friday.",
                      partner: "Do you want to come to dinner with us on Friday?",
                      spoken: "No, I'm busy Friday."))
    XCTAssertNil(kept("Is going to the game on Sunday.",
                      partner: "Are you going to the game on Sunday?", spoken: "Yes."))
    XCTAssertNil(kept("Wants front seats.",
                      partner: "Great. Do you want me to get tickets near the front?",
                      spoken: "Yes, I want front seats."))
  }

  func testAPastThatDescribesALifeIsKept() {
    let before = "What did you do before?"
    XCTAssertNotNil(kept("Used to teach history.", partner: before,
                         spoken: "I used to teach history."))
    XCTAssertNil(kept("Teaches history.", partner: before, spoken: "I used to teach history."))
    XCTAssertNotNil(kept("Taught high school history for thirty years.", partner: before,
                         spoken: "I taught high school history for thirty years."))
  }

  func testWhatIsLasting() {
    // The sample profile, and other routines, conditions and histories.
    for fact in ["Has a daughter named Emily who visits on Sundays.",
                 "Was diagnosed with ALS two years ago.", "Gets tired in the late afternoon.",
                 "Takes riluzole twice a day.", "Prefers tea over coffee.",
                 "Name is Sam, a retired high school history teacher.",
                 "Is tired of hospital food.", "Is good at chess.",
                 "Is taking riluzole twice a day.", "Likes cold weather.",
                 "Has a dog named Max.", "Used to teach history.",
                 "Visits Emily every Sunday.", "Does not like fish anymore."] {
      XCTAssertTrue(FactParser.isLasting(fact), fact)
      XCTAssertEqual(FactParser.parse(fact).map(\.text), [fact], fact)
    }
    for fact in ["Is tired today.", "Is tired.", "Is feeling okay right now.", "Slept well.",
                 "Wants pizza for dinner.", "Is busy on Friday.",
                 "Is going to the game on Sunday.", "Wants front seats.", "Is watching TV.",
                 "Has a cold.", "Enjoyed the game.", "Is not hungry.", "Is in pain.",
                 "Has an appointment tomorrow.", "Took medicine after lunch."] {
      XCTAssertFalse(FactParser.isLasting(fact), fact)
      XCTAssertEqual(FactParser.parse(fact), [], fact)
    }
  }

  // MARK: - Facts that would be false in other ways

  func testAListNumberIsNotPartOfTheFact() {
    // Every number in a fact must have been said, so "1." would lose the whole line.
    XCTAssertEqual(kept("1. [private] Has a brother named Tom.\n2. none", partner: lakeHouse,
                        spoken: lakeHouseReply),
                   .init(text: "Has a brother named Tom.", sensitive: true))
    XCTAssertEqual(FactParser.parse("1) Has two cats.\n2) Likes green tea.").map(\.text),
                   ["Has two cats.", "Likes green tea."])
    // A number that belongs to the fact stays, and still has to have been said.
    let dose = "I take 2.5 mg of riluzole twice a day."
    XCTAssertEqual(kept("[private] Takes 2.5 mg of riluzole twice a day.",
                        partner: "What do you take?", spoken: dose)?.text,
                   "Takes 2.5 mg of riluzole twice a day.")
    XCTAssertEqual(FactParser.parse("72 years old.").map(\.text), ["72 years old."])
    XCTAssertNil(kept("1. Has 2 brothers.", partner: lakeHouse, spoken: lakeHouseReply))
  }

  func testANegativeQuestionIsNotConfirmedByAYes() {
    // "Yes, I do." to "Don't you like fish?" means the user likes fish, and a bare "Yes." to
    // "You don't like fish, right?" can mean either. Neither may become "Does not like fish."
    let exchanges = [("Don't you like fish?", "Yes, I do."), ("Don't you like fish?", "Yes."),
                     ("You don't like fish, right?", "Yes."),
                     ("You don't like fish, right?", "I do."),
                     ("You don’t like fish, do you?", "Yes.")]
    for (partner, spoken) in exchanges {
      XCTAssertNil(kept("Does not like fish.", partner: partner, spoken: spoken),
                   "\(partner) \(spoken)")
    }
    XCTAssertNil(kept("Does not have a daughter named Emily.",
                      partner: "Isn't Emily your daughter?", spoken: "Yes."))
    XCTAssertNil(kept("Does not live in Seattle.", partner: "Don't you live in Seattle?",
                      spoken: "Right."))
    // Agreeing with the remark as it stands confirms it.
    for reply in ["Right.", "That’s right.", "Correct.", "Exactly."] {
      XCTAssertNotNil(kept("Does not like fish.", partner: "You don't like fish, right?",
                           spoken: reply), reply)
    }
    XCTAssertNotNil(kept("Never eats meat.", partner: "You never eat meat, right?",
                         spoken: "Right."))
    // The positive half of a tag question is confirmed, with its own polarity.
    let tag = "You like fish, don't you?"
    XCTAssertNotNil(kept("Likes fish.", partner: tag, spoken: "Yes."))
    XCTAssertNil(kept("Does not like fish.", partner: tag, spoken: "Yes."))
    // "Used to" is not a "not": a yes confirms it.
    XCTAssertNotNil(kept("Used to teach.", partner: "You used to teach, right?", spoken: "Yes."))
  }

  func testAConfirmedClauseEndsBeforeTheReply() {
    // "right?" is dropped from the question; what is left must not run into the reply, or
    // its "hate" would make the fish clause negative.
    let source = FactParser.groundingSource(partner: "You like fish, right?",
                                            spoken: "Yes I hate cooking it.")
    XCTAssertEqual(source, "You like fish. Yes I hate cooking it.")
    XCTAssertTrue(FactParser.isGrounded("Likes fish.", in: source))
    XCTAssertFalse(FactParser.isGrounded("Hates fish.", in: source))
  }

  func testTheClauseAFactIsDrawnFromDecidesItsPolarity() {
    // A second clause that shares a word and is positive does not make the first one so.
    let home = "No, I'm not from Seattle, I'm from Portland."
    XCTAssertNotNil(kept("Is from Portland.", partner: "Are you from Seattle?", spoken: home))
    XCTAssertNil(kept("Is from Seattle.", partner: "Are you from Seattle?", spoken: home))
    let drinks = "I drink tea, I never drink coffee."
    XCTAssertNotNil(kept("Drinks tea.", partner: "Tea or coffee?", spoken: drinks))
    XCTAssertNotNil(kept("Never drinks coffee.", partner: "Tea or coffee?", spoken: drinks))
    XCTAssertNil(kept("Drinks coffee.", partner: "Tea or coffee?", spoken: drinks))
    // "loves" and "hates" say how, not what: the clause with the drink in it decides.
    let taste = "I love tea, I hate coffee."
    XCTAssertNotNil(kept("Loves tea.", partner: "Tea or coffee?", spoken: taste))
    XCTAssertNotNil(kept("Hates coffee.", partner: "Tea or coffee?", spoken: taste))
    XCTAssertNil(kept("Loves coffee.", partner: "Tea or coffee?", spoken: taste))
    XCTAssertNil(kept("Hates tea.", partner: "Tea or coffee?", spoken: taste))
    // "and I" starts a clause of its own.
    let walking = "I can't walk far and I use a wheelchair."
    XCTAssertNotNil(kept("[private] Uses a wheelchair.", partner: "How do you get around?",
                         spoken: walking))
    XCTAssertNotNil(kept("[private] Cannot walk far.", partner: "How do you get around?",
                         spoken: walking))
    XCTAssertNil(kept("[private] Does not use a wheelchair.", partner: "How do you get around?",
                      spoken: walking))
  }

  func testWhatIsSaidAboutSomeoneElseIsNotAboutTheUser() {
    let family = "How is your family?"
    XCTAssertNil(kept("[private] Has diabetes.", partner: family, spoken: "My son has diabetes."))
    XCTAssertNil(kept("[private] Has diabetes.", partner: family,
                      spoken: "My son has diabetes and I worry."))
    XCTAssertEqual(kept("[private] Son has diabetes.", partner: family,
                        spoken: "My son has diabetes.")?.text, "Son has diabetes.")
    XCTAssertNil(kept("Is a nurse.", partner: family, spoken: "My wife is a nurse."))
    XCTAssertNotNil(kept("Has a wife who is a nurse.", partner: family,
                         spoken: "My wife is a nurse."))
    let tom = "My older brother Tom lives in Boston."
    XCTAssertNil(kept("Lives in Boston.", partner: family, spoken: tom))
    XCTAssertNotNil(kept("Tom lives in Boston.", partner: family, spoken: tom))
    XCTAssertNotNil(kept("Has a brother named Tom who lives in Boston.", partner: family,
                         spoken: tom))
    let emily = "My daughter Emily visits on Sundays."
    XCTAssertNil(kept("She visits on Sundays.", partner: family, spoken: emily))
    XCTAssertNotNil(kept("Sees Emily on Sundays.", partner: family, spoken: emily))
    // The same for a question about someone of the user's, answered with a yes.
    XCTAssertNil(kept("Has two kids.", partner: "Does your sister have two kids?", spoken: "Yes."))
    XCTAssertNotNil(kept("Has a sister with two kids.",
                         partner: "Does your sister have two kids?", spoken: "Yes."))
    XCTAssertNil(kept("Name is Ann.", partner: "Is your wife's name Ann?", spoken: "Yes."))
    XCTAssertNotNil(kept("Has a wife named Ann.", partner: "Is your wife's name Ann?",
                         spoken: "Yes."))
    XCTAssertNil(kept("Lives in Boston.", partner: "Does your brother Tom still live in Boston?",
                      spoken: "Yes."))
  }

  func testSomeoneMentionedAlongTheWayLeavesTheFactAboutTheUser() {
    XCTAssertNotNil(kept("Has two kids.", partner: "Do you have kids?",
                         spoken: "My wife and I have two kids."))
    XCTAssertNotNil(kept("Is married to Ann.", partner: "Are you married?",
                         spoken: "My wife Ann and I have been married forty years."))
    XCTAssertNotNil(kept("Goes to the lake house with Tom.",
                         partner: "Do you still go to the lake house with your brother Tom?",
                         spoken: "Yes."))
    XCTAssertNotNil(kept("[private] Takes medicine twice a day.",
                         partner: "Do you take your medicine twice a day?", spoken: "Yes."))
    XCTAssertNotNil(kept("Name is Sam.", partner: "What's your name?", spoken: "My name is Sam."))
    XCTAssertNotNil(kept("[private] Legs hurt in the morning.", partner: "What hurts?",
                         spoken: "My legs hurt in the morning."))
  }

  func testAWeekdayRoutineMustHaveBeenSaidAsOne() {
    // C09 again: the model must not turn one Friday into every Friday.
    let dinner = "Do you want to come to dinner with us on Friday?"
    XCTAssertNil(kept("Is busy on Fridays.", partner: dinner, spoken: "No, I'm busy Friday."))
    XCTAssertNil(kept("Is busy every Friday.", partner: dinner, spoken: "No, I'm busy Friday."))
    XCTAssertNil(kept("Is free on Fridays.", partner: "Are you free on Friday?", spoken: "Yes."))
    let cards = "What do you do for fun?"
    XCTAssertNotNil(kept("Plays cards on Fridays.", partner: cards,
                         spoken: "I play cards every Friday."))
    XCTAssertNotNil(kept("Plays cards every Friday.", partner: cards,
                         spoken: "I play cards on Fridays."))
    XCTAssertNotNil(kept("Goes to church every Sunday.",
                         partner: "Do you go to church on Sundays?", spoken: "Yes."))
    XCTAssertNotNil(kept("Emily visits every Sunday.", partner: "What do you do on Sundays?",
                         spoken: "Emily visits me every Sunday."))
  }

  func testAFactThatOpensWithANameIsJudgedByWhatFollows() {
    // "Fred" and "Ted" end like a past verb, "Will" and "May" look like a wish.
    for fact in ["Fred is a brother.", "Ted has two kids.", "Will is a son.",
                 "May lives in Boston.", "Tom is a brother.", "Daughter is a nurse."] {
      XCTAssertTrue(FactParser.isLasting(fact), fact)
    }
    XCTAssertNotNil(kept("Fred is a brother.", partner: "Who is Fred?",
                         spoken: "Fred is my brother."))
    XCTAssertNil(kept("Ted is a brother.", partner: "Who is Fred?", spoken: "Fred is my brother."))
    // What is said about them can still be passing.
    for fact in ["Tom is tired.", "Emily is coming to dinner.", "Fred wants pizza.",
                 "Will visit Emily next week.", "Tom had a cold."] {
      XCTAssertFalse(FactParser.isLasting(fact), fact)
    }
    // An adverb in front is not a name: the fact is still about the user.
    XCTAssertTrue(FactParser.isLasting("Always takes the bus."))
    XCTAssertTrue(FactParser.isLasting("Never goes out at night."))
    // "Has had" is not a name and a verb either.
    XCTAssertNotNil(kept("[private] Has had ALS for two years.", partner: "How long?",
                         spoken: "I've had ALS for two years."))
  }

  func testAWordAfterAnArticleIsNotSomethingHappeningNow() {
    for fact in ["Is a morning person.", "Is a caring grandfather."] {
      XCTAssertTrue(FactParser.isLasting(fact), fact)
    }
    XCTAssertNotNil(kept("Is a morning person.", partner: "Are you up early?",
                         spoken: "Yes, I'm a morning person."))
    XCTAssertFalse(FactParser.isLasting("Is a bit confusing."))
    XCTAssertFalse(FactParser.isLasting("Is still watching TV."))
  }

  func testAShortVerbTheUserSaidSupportsItsThirdPerson() {
    // "use" and "eat" are too short to be stems, so "Uses" and "Eats" found nothing to meet.
    XCTAssertNotNil(kept("[private] Uses a wheelchair.", partner: "How do you get around?",
                         spoken: "I use a wheelchair."))
    XCTAssertNotNil(kept("Eats fish.", partner: "What do you eat?", spoken: "I eat fish."))
    // The verb must still have been said, and so must the rest.
    XCTAssertNil(kept("Owns a wheelchair.", partner: "How do you get around?",
                      spoken: "I use a wheelchair."))
    XCTAssertNil(kept("Uses a walker.", partner: "How do you get around?",
                      spoken: "I use a wheelchair."))
  }

  func testNotKnowingIsNotAFactAboutTheUser() {
    // The unsure tile in every self-test log; it is the reply said most often of all.
    let dinner = "What do you want for dinner?"
    for reply in ["I don't know.", "I do not know.", "I don’t know.", "I'm not sure.",
                  "Not sure."] {
      XCTAssertFalse(FactParser.isWorthMining(partner: dinner, spoken: reply), reply)
    }
    XCTAssertNil(kept("Does not know.", partner: dinner, spoken: "I don't know, I'm tired."))
    XCTAssertNil(kept("Is not sure.", partner: dinner, spoken: "I'm not sure, I'll check later."))
    // Something said along with it is still mined, and what the user knows is a fact.
    XCTAssertTrue(FactParser.isWorthMining(partner: dinner,
                                           spoken: "I don't know, I always have soup."))
    XCTAssertNotNil(kept("Knows sign language.", partner: "Do you sign?",
                         spoken: "I know sign language."))
  }

  func testAWishThatIsDeniedIsStillAWish() {
    // A real tile from the self-test logs.
    XCTAssertNil(kept("Does not want front seats.",
                      partner: "Great. Do you want me to get tickets near the front?",
                      spoken: "No, I don't want front seats."))
    for fact in ["Doesn't want to.", "Does not feel well.", "Does not have a headache."] {
      XCTAssertFalse(FactParser.isLasting(fact), fact)
    }
    for fact in ["Does not like fish anymore.", "Does not have a brother.", "Doesn't drink.",
                 "Does not eat meat.", "Does not need help with stairs."] {
      XCTAssertTrue(FactParser.isLasting(fact), fact)
    }
  }

  func testAFactThatAddressesSomeoneIsNotKept() {
    // Read later, there is nobody for "you" to be.
    XCTAssertEqual(FactParser.parse("Is happy for you.\nLoves your soup."), [])
    XCTAssertNil(kept("Loves your soup.", partner: "Is the soup good?",
                      spoken: "Yes, I love your soup."))
    XCTAssertNotNil(kept("Loves the soup.", partner: "Is the soup good?",
                         spoken: "Yes, I love your soup."))
  }

  func testNothingIsKeptFromEmptyOrUnpunctuatedInput() {
    XCTAssertEqual(FactParser.parse(""), [])
    XCTAssertEqual(FactParser.parse("  \n\n- \n[private]\n"), [])
    XCTAssertFalse(FactParser.isLasting(""))
    XCTAssertFalse(FactParser.isGrounded("", in: "My brother Tom lives in Boston."))
    XCTAssertFalse(FactParser.isGrounded("Has a brother.", in: ""))
    XCTAssertEqual(FactParser.groundingSource(partner: "", spoken: ""), "")
    XCTAssertFalse(FactParser.isWorthMining(partner: "", spoken: ""))
    XCTAssertFalse(FactParser.isWorthMining(partner: "Is Emily your daughter?", spoken: ""))
    // Speech recognition often leaves the marks out.
    XCTAssertNotNil(kept("Has a daughter named Emily.", partner: "is emily your daughter",
                         spoken: "yes"))
    XCTAssertNil(kept("Takes medicine.", partner: "did you take your medicine", spoken: "yes"))
    XCTAssertNil(kept("Has a sister named Ann who is a nurse.",
                      partner: "my sister ann is a nurse did you know", spoken: "yes"))
    // Curly apostrophes and capitals change nothing.
    XCTAssertNil(kept("Likes fish.", partner: "Do you like fish?",
                      spoken: "I DON’T LIKE FISH ANYMORE."))
    XCTAssertNotNil(kept("Doesn’t like fish anymore.", partner: "Do you like fish?",
                         spoken: "I don’t like fish anymore."))
    // A long remark: only its last question can be confirmed.
    let long = String(repeating: "I went to the store and then I came home. ", count: 200)
    XCTAssertNotNil(kept("Has a daughter named Emily.", partner: long + "Is Emily your daughter?",
                         spoken: "Yes."))
    XCTAssertNil(kept("Went to the store.", partner: long + "Is Emily your daughter?",
                      spoken: "Yes."))
  }
}
