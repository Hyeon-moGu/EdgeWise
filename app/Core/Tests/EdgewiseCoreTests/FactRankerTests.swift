import EdgewiseCore
import XCTest

final class FactRankerTests: XCTestCase {
  private let teacher = MemoryFact(text: "Name is Sam, a retired high school history teacher.", tier: .shareable)
  private let emily = MemoryFact(text: "Has a daughter named Emily who visits on Sundays.", tier: .shareable)
  private let mariners = MemoryFact(text: "Loves the Seattle Mariners and watches every game.", tier: .shareable)
  private let tea = MemoryFact(text: "Prefers tea over coffee.", tier: .shareable)
  private let als = MemoryFact(text: "Was diagnosed with ALS two years ago.", tier: .deviceOnly)
  private let riluzole = MemoryFact(text: "Takes riluzole twice a day.", tier: .deviceOnly)
  private let tired = MemoryFact(text: "Gets tired in the late afternoon.", tier: .deviceOnly)

  private var profile: [MemoryFact] { [teacher, emily, mariners, tea, als, riluzole, tired] }

  private func picked(_ remark: String) -> [String] {
    FactRanker.relevant(to: remark, in: profile).map(\.text)
  }

  func testNamesInTheRemarkBringTheirFacts() {
    let facts = picked("Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?")
    XCTAssertTrue(facts.contains(emily.text))
    XCTAssertTrue(facts.contains(mariners.text))
    XCTAssertFalse(facts.contains(riluzole.text))
    XCTAssertFalse(facts.contains(als.text))
  }

  func testAnOpenQuestionAboutHealthFindsTheHealthFacts() {
    // The drug's name shares no word with "feeling"; the topic has to connect them.
    let facts = picked("How are you feeling this afternoon?")
    XCTAssertTrue(facts.contains(tired.text) || facts.contains(riluzole.text))
    XCTAssertTrue(facts.contains(riluzole.text) || facts.contains(als.text))
    XCTAssertFalse(facts.contains(mariners.text))
    XCTAssertFalse(facts.contains(tea.text))
  }

  func testAStatementGetsOnlyWhatItNames() {
    // "nurse" and "hospital" are health words, like "tired" in the tiredness fact; the model
    // would answer the news with the fact.
    XCTAssertEqual(picked("The nurse is running late."), [])
    XCTAssertEqual(picked("I'm angry that the hospital lost your records."), [])
    XCTAssertEqual(picked("The insurance company denied the wheelchair again."), [])
    XCTAssertEqual(picked("Emily called."), [emily.text])
    XCTAssertEqual(picked("I'm so tired today."), [tired.text])
  }

  func testAYesOrNoQuestionAndAChoiceGetOnlyWhatTheyName() {
    // A fact on the same topic does not change a yes or a no; it would only keep the request
    // on the device and turn up in the other tiles.
    XCTAssertEqual(picked("Did you take your medicine?"), [])
    XCTAssertEqual(picked("Are you in pain?"), [])
    XCTAssertEqual(picked("Are you thirsty?"), [])
    XCTAssertEqual(picked("Did you take your riluzole?"), [riluzole.text])
    XCTAssertEqual(picked("Do you want tea, coffee, or water?"), [tea.text])
    XCTAssertEqual(picked("Shall I treat you to lunch?"), [])
    XCTAssertEqual(picked("Is Emily coming on Sunday?"), [emily.text])
  }

  func testADrinkQuestionFindsTheDrinkPreferenceOnly() {
    XCTAssertEqual(picked("Tea or coffee?"), [tea.text])
  }

  func testAFactStaysOutOfWhatItIsNotAbout() {
    XCTAssertEqual(picked("What do you want for dinner?"), [])
    XCTAssertEqual(picked("Do you want soup or a sandwich for lunch?"), [])
    XCTAssertEqual(picked("Can you tell me what you ate today?"), [])
    XCTAssertEqual(picked("What kind of music do you want on?"), [])
    XCTAssertEqual(picked("Should I call Emily now or after dinner?"), [emily.text])
    // Where it is the subject, it still comes.
    XCTAssertEqual(picked("What would you like to drink?"), [tea.text])
    XCTAssertEqual(picked("What do you drink in the morning?"), [tea.text])
    XCTAssertEqual(picked("Is there a game on tonight?"), [mariners.text])
  }

  func testShortTopicWordsMatchWholeWordsAndTheirEndings() {
    let facts = [
      MemoryFact(text: "Likes a big breakfast.", tier: .shareable),
      MemoryFact(text: "Plays in a jazz band.", tier: .shareable),
      MemoryFact(text: "Has two grandchildren.", tier: .shareable),
    ]
    func found(_ remark: String) -> [String] {
      FactRanker.relevant(to: remark, in: facts).map(\.text)
    }
    XCTAssertEqual(found("When are we eating?"), ["Likes a big breakfast."])
    XCTAssertEqual(found("Where are the kids?"), ["Has two grandchildren."])
    XCTAssertEqual(found("What song shall I put on?"), ["Plays in a jazz band."])
    // "ill" is not in "will", "show" not in "shower".
    XCTAssertEqual(found("When will they be back?"), [])
    XCTAssertEqual(picked("What time is your shower?"), [])
  }

  func testSmallTalkBringsNothing() {
    XCTAssertEqual(picked("How was your day?"), [])
    XCTAssertEqual(picked("Can you pass me the remote?"), [])
  }

  func testAQuestionAboutWorkFindsTheBackgroundFact() {
    XCTAssertEqual(picked("What did you teach before you retired?"), [teacher.text])
  }

  func testAtMostTwoFactsComeFromTopicAlone() {
    // "doctor" is a health word; three health facts share the topic but no word.
    let facts = FactRanker.relevant(to: "What did the doctor say?", in: profile)
    XCTAssertEqual(facts.count, 2)
    XCTAssertTrue(facts.allSatisfy { $0.tier == .deviceOnly })
  }

  func testWordMatchesComeBeforeTopicMatches() {
    let scores = FactRanker.scores(for: "How are you feeling this afternoon?", in: profile)
    XCTAssertEqual(scores.first?.fact.text, tired.text)
    XCTAssertEqual(scores.first?.strength, 2)
  }

  func testEmptyRemarkBringsNothing() {
    XCTAssertEqual(picked("   "), [])
  }

  // MARK: - Words that must not connect a remark to a fact

  func testWordsAboutTimeAndFramingBringNothing() {
    // Each remark shares a word with a fact: "years" the diagnosis, "love" the Mariners and
    // "late" the tiredness fact.
    XCTAssertEqual(picked("Happy new year!"), [])
    XCTAssertEqual(picked("I love you."), [])
    XCTAssertEqual(picked("Sorry I'm late."), [])
    XCTAssertEqual(picked("It was two years ago."), [])
  }

  func testFeelLikeIsNotHealthTalk() {
    XCTAssertEqual(picked("Do you feel like going out?"), [])
    XCTAssertEqual(picked("I feel like pizza tonight."), [])
    XCTAssertEqual(picked("What do you feel like doing tonight?"), [])
  }

  func testFeelAboutTheGameBringsOnlyTheMarinersFact() {
    XCTAssertEqual(picked("How do you feel about the game?"), [mariners.text])
  }

  // MARK: - Words that must still connect

  func testWatchAndGameStillBringTheMarinersFact() {
    XCTAssertEqual(picked("What would you like to watch tonight?"), [mariners.text])
    XCTAssertEqual(picked("Do you want to play a game?"), [mariners.text])
    let facts = picked(
      "Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?")
    XCTAssertTrue(facts.contains(mariners.text))
    XCTAssertTrue(facts.contains(emily.text))
  }

  func testSchoolStillBringsTheTeacherFact() {
    XCTAssertEqual(picked("How was school today?"), [teacher.text])
  }

  func testFeelingStillBringsOnlyHealthFacts() {
    for remark in ["How are you feeling?", "How do you feel today?",
                   "How do you feel? Like, honestly?"] {
      let facts = FactRanker.relevant(to: remark, in: profile)
      XCTAssertFalse(facts.isEmpty, remark)
      XCTAssertLessThanOrEqual(facts.count, 2, remark)
      XCTAssertTrue(facts.allSatisfy { $0.tier == .deviceOnly }, remark)
    }
  }

  func testNewsBeforeAnOpenQuestionBringsNoFactsOfItsTopic() {
    let facts = picked(
      "The nurse said they might take the tube out tomorrow. How do you feel about that?")
    XCTAssertFalse(facts.contains(tired.text))
    XCTAssertFalse(facts.contains(riluzole.text))
    XCTAssertFalse(facts.contains(als.text))
  }

  func testTheAskingSentenceStillBringsItsFacts() {
    XCTAssertEqual(Set(picked("How are you feeling this afternoon?")),
                   [tired.text, riluzole.text, als.text])
    XCTAssertEqual(
      Set(picked("Emily called. Should she come Saturday morning or Sunday afternoon?")),
      [emily.text, tired.text])
  }

  func testAgeAndBackStillBringTheirFacts() {
    let age = MemoryFact(text: "Is 72 years old.", tier: .shareable)
    let back = MemoryFact(text: "Has pain in the lower back.", tier: .deviceOnly)
    XCTAssertEqual(FactRanker.relevant(to: "How old are you?", in: profile + [age]).map(\.text),
                   [age.text])
    XCTAssertTrue(FactRanker.relevant(to: "How's your back today?", in: profile + [back])
      .contains(back))
  }

  // MARK: - A profile and remarks no rule was written against

  private let other: [MemoryFact] = [
    "Has a daughter named Rachel who lives in Denver.", "Worked as an electrician for thirty years.",
    "Takes metoprolol every morning.", "Is allergic to penicillin.", "Roots for the Chicago Cubs.",
    "Has a golden retriever named Biscuit.", "Prefers oatmeal with brown sugar.", "Plays the guitar.",
    "Grew up in Ohio on a farm.", "Wears hearing aids.", "Does not eat pork.", "Wife is named Carol.",
  ].map { MemoryFact(text: $0, tier: .shareable) }

  private func found(_ remark: String) -> [String] {
    FactRanker.relevant(to: remark, in: other).map(\.text)
  }

  func testAWordIsFoundInItsOtherForms() {
    XCTAssertEqual(found("Where did you grow up?"), ["Grew up in Ohio on a farm."])
    XCTAssertEqual(found("Can you hear me okay?"), ["Wears hearing aids."])
    XCTAssertEqual(found("Are you allergic to anything?"), ["Is allergic to penicillin."])
    XCTAssertEqual(found("Any allergies I should know about?"), ["Is allergic to penicillin."])
    XCTAssertEqual(found("What kind of work were you in?"), ["Worked as an electrician for thirty years."])
    XCTAssertEqual(found("Is there anything you don't eat?"), ["Does not eat pork."])
    XCTAssertEqual(found("Do you play any instruments?"), ["Plays the guitar."])
  }

  func testWordsThatOnlyStartAlikeAreNotTheSameWord() {
    // "heart" starts like "hearing" and "election" like "electrician", both in the profile.
    XCTAssertEqual(found("Did you take your heart pill?"), [])
    XCTAssertEqual(found("Did you see the news about the election?"), [])
    XCTAssertFalse(FactRanker.sameWord("pain", "paint"))
    XCTAssertFalse(FactRanker.sameWord("contact", "contract"))
    XCTAssertFalse(FactRanker.sameWord("interest", "internet"))
    XCTAssertTrue(FactRanker.sameWord("teach", "teacher"))
    XCTAssertTrue(FactRanker.sameWord("garden", "gardening"))
    XCTAssertTrue(FactRanker.sameWord("retired", "retirement"))
    XCTAssertTrue(FactRanker.sameWord("dance", "dancer"))
  }

  func testNothingIsSentWithRemarksAboutSomethingElse() {
    for remark in [
      "It's raining again.", "I'll be back in ten minutes.", "The parking here is terrible.",
      "Nice weather today.", "I brought you a blanket.", "Is the light too bright?",
      "Can you move your fingers for me?", "Shall I close the door?", "What time is it?",
      "Do you want the TV on?", "How was your night?", "Sorry I'm late.",
      "Let me fix your pillow.", "Your room has a nice view.", "Are you comfortable?",
    ] {
      XCTAssertEqual(found(remark), [], remark)
    }
  }
}
