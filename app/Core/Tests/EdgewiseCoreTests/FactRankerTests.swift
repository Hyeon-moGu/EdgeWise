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

  func testAQuestionAboutMedicineFindsTheDosingFact() {
    // The drug's name shares no word with "medicine"; the topic has to connect them.
    let facts = picked("How are you feeling this afternoon? Did you take your medicine?")
    XCTAssertTrue(facts.contains(riluzole.text))
    XCTAssertTrue(facts.contains(tired.text))
    XCTAssertFalse(facts.contains(mariners.text))
  }

  func testADrinkQuestionFindsTheDrinkPreferenceOnly() {
    XCTAssertEqual(picked("Tea or coffee?"), [tea.text])
  }

  func testSmallTalkBringsNothing() {
    // Measured before the rewrite: embedding distance alone put the medication fact here.
    XCTAssertEqual(picked("How was your day?"), [])
    XCTAssertEqual(picked("Can you pass me the remote?"), [])
  }

  func testAQuestionAboutWorkFindsTheBackgroundFact() {
    XCTAssertEqual(picked("What did you teach before you retired?"), [teacher.text])
  }

  func testAtMostTwoFactsComeFromTopicAlone() {
    // "wheelchair" is a health word; three health facts share the topic but no word.
    let facts = FactRanker.relevant(to: "The insurance company denied the wheelchair again.",
                                    in: profile)
    XCTAssertLessThanOrEqual(facts.count, 2)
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
}
