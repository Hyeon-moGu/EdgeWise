import EdgewiseCore
import XCTest

final class MemoryHygieneTests: XCTestCase {
  private func relation(_ new: String, _ old: String) -> MemoryHygiene.Relation {
    MemoryHygiene.relation(of: new, to: old)
  }

  // MARK: - Relations

  func testTheSameFactInOtherWordsIsTheSame() {
    XCTAssertEqual(relation("Has a brother, Tom.", "Has a brother named Tom."), .same)
    XCTAssertEqual(relation("The user has a brother called Tom.", "Has a brother named Tom."),
                   .same)
    XCTAssertEqual(relation("Loves fish.", "Likes fish."), .same)
    XCTAssertEqual(relation("Prefers tea over coffee.", "Prefers tea over coffee."), .same)
  }

  func testAFactWithLessInItIsCovered() {
    XCTAssertEqual(relation("Has a brother.", "Has a brother named Tom."), .covered)
    XCTAssertEqual(relation("Loves the Mariners.",
                            "Loves the Seattle Mariners and watches every game."), .covered)
  }

  func testAFactWithMoreInItExtends() {
    XCTAssertEqual(relation("Has a brother named Tom who lives in Boston.",
                            "Has a brother named Tom."), .extends)
  }

  func testOppositeFactsContradict() {
    XCTAssertEqual(relation("Does not like fish anymore.", "Likes fish."), .contradicts)
    XCTAssertEqual(relation("Hates fish.", "Likes fish."), .contradicts)
    XCTAssertEqual(relation("Prefers coffee over tea.", "Prefers tea over coffee."),
                   .contradicts)
    XCTAssertEqual(relation("Does not have a brother.", "Has a brother named Tom."),
                   .contradicts)
  }

  func testDifferentPeopleAndDifferentAmountsAreUnrelated() {
    XCTAssertEqual(relation("Has a brother named Tim.", "Has a brother named Tom."), .unrelated)
    XCTAssertEqual(relation("Takes riluzole three times a day.", "Takes riluzole twice a day."),
                   .unrelated)
  }

  func testAComparisonNeverCoversASimplerFact() {
    XCTAssertEqual(relation("Likes coffee.", "Prefers tea over coffee."), .unrelated)
    XCTAssertEqual(relation("Likes tea.", "Prefers tea over coffee."), .unrelated)
    // Not liking green tea says nothing about tea in general.
    XCTAssertEqual(relation("Does not like green tea.", "Likes tea."), .unrelated)
  }

  func testWordsThatOnlyStartAlikeAreDifferentThings() {
    // A fact about one must not be dropped as already said, or replaced, because of the
    // other.
    for (new, old) in [("Has a granddaughter.", "Has a grandson."),
                       ("Has a friend named Michelle.", "Has a friend named Michael."),
                       ("Has a daughter named Emilia.", "Has a daughter named Emily."),
                       ("Loves Maria.", "Loves the Mariners."),
                       ("Likes cookies.", "Likes cooking."),
                       ("Lives in Portugal.", "Lives in Portland."),
                       ("Is single.", "Likes singing."),
                       ("Does not like painting.", "Has pain in the legs.")] {
      XCTAssertEqual(relation(new, old), .unrelated, new)
    }
    // A plural or a possessive is still the same word.
    XCTAssertEqual(relation("Has two brothers.", "Has two brother."), .same)
    XCTAssertEqual(relation("Visits Emily on Sundays.", "Visits Emily on Sunday."), .same)
    XCTAssertEqual(relation("Emily's dog is Max.", "Emily dog Max."), .same)
    XCTAssertEqual(relation("Doesn’t like fish.", "Likes fish."), .contradicts)
    XCTAssertEqual(relation("Can't eat nuts.", "Cannot eat nuts."), .same)
  }

  func testAFactWithNoContentWordsIsUnrelatedToEverything() {
    XCTAssertEqual(relation("....", "Likes fish."), .unrelated)
    XCTAssertEqual(relation("Likes it.", "Likes fish."), .unrelated)
    XCTAssertEqual(relation("Likes fish.", "Does not."), .unrelated)
  }

  // MARK: - Adding

  private func fact(_ text: String, _ tier: PrivacyTier = .deviceOnly) -> MemoryFact {
    MemoryFact(text: text, tier: tier)
  }

  func testAFactAlreadyStoredIsNotAddedAgain() {
    let tom = fact("Has a brother named Tom.")
    for learnedIDs: Set<UUID> in [[], [tom.id]] {
      for text in ["Has a brother, Tom.", "Has a brother."] {
        let outcome = MemoryHygiene.adding(text, tier: .deviceOnly, learned: true, to: [tom],
                                           learnedIDs: learnedIDs)
        XCTAssertEqual(outcome, .init(facts: [tom], stored: nil), text)
      }
    }
  }

  func testTheSameSentenceIsNotAddedTwiceEvenWithoutContentWords() {
    let vague = fact("Likes it.")
    for text in ["Likes it.", "likes it", "  Likes it!  "] {
      let outcome = MemoryHygiene.adding(text, tier: .deviceOnly, learned: false, to: [vague],
                                         learnedIDs: [])
      XCTAssertEqual(outcome, .init(facts: [vague], stored: nil), text)
    }
    let other = MemoryHygiene.adding("Likes that.", tier: .deviceOnly, learned: false,
                                     to: [vague], learnedIDs: [])
    XCTAssertEqual(other.facts.map(\.text), ["Likes it.", "Likes that."])
  }

  func testADifferentNameOrAComparisonIsAddedAlongside() {
    let tom = fact("Has a brother named Tom.")
    let tea = fact("Prefers tea over coffee.", .shareable)
    let tim = MemoryHygiene.adding("Has a brother named Tim.", tier: .deviceOnly, learned: true,
                                   to: [tom, tea], learnedIDs: [tom.id])
    XCTAssertEqual(tim.facts.map(\.text),
                   [tom.text, tea.text, "Has a brother named Tim."])
    let coffee = MemoryHygiene.adding("Likes coffee.", tier: .deviceOnly, learned: true,
                                      to: [tom, tea], learnedIDs: [])
    XCTAssertEqual(coffee.facts.map(\.text), [tom.text, tea.text, "Likes coffee."])
  }

  func testANewerLearnedFactReplacesALearnedOneItContradicts() {
    let fish = fact("Likes fish.")
    let tea = fact("Prefers tea over coffee.")
    let other = fact("Has a brother named Tom.")
    let learnedIDs: Set<UUID> = [fish.id, tea.id, other.id]

    let noFish = MemoryHygiene.adding("Does not like fish anymore.", tier: .deviceOnly,
                                      learned: true, to: [fish, other], learnedIDs: learnedIDs)
    XCTAssertEqual(noFish.stored?.text, "Does not like fish anymore.")
    XCTAssertEqual(noFish.facts.map(\.text), [other.text, "Does not like fish anymore."])

    let coffee = MemoryHygiene.adding("Prefers coffee over tea.", tier: .deviceOnly,
                                      learned: true, to: [tea, other], learnedIDs: learnedIDs)
    XCTAssertEqual(coffee.facts.map(\.text), [other.text, "Prefers coffee over tea."])
  }

  func testALearnedFactNeverOverridesATypedOne() {
    let fish = fact("Likes fish.")
    let tea = fact("Prefers tea over coffee.", .shareable)
    for (new, old) in [("Does not like fish anymore.", fish), ("Prefers coffee over tea.", tea)] {
      let outcome = MemoryHygiene.adding(new, tier: .deviceOnly, learned: true, to: [old],
                                         learnedIDs: [])
      XCTAssertEqual(outcome, .init(facts: [old], stored: nil), new)
    }
  }

  func testATypedFactReplacesALearnedOneButNotATypedOne() {
    let fish = fact("Likes fish.")
    let replacing = MemoryHygiene.adding("Does not like fish anymore.", tier: .deviceOnly,
                                         learned: false, to: [fish], learnedIDs: [fish.id])
    XCTAssertEqual(replacing.facts.map(\.text), ["Does not like fish anymore."])
    // Both were typed: the user decides which one goes.
    let keeping = MemoryHygiene.adding("Does not like fish anymore.", tier: .deviceOnly,
                                       learned: false, to: [fish], learnedIDs: [])
    XCTAssertEqual(keeping.facts.map(\.text), ["Likes fish.", "Does not like fish anymore."])
  }

  func testAFactThatExtendsReplacesOnlyALearnedDeviceOnlyOne() {
    let new = "Has a brother named Tom who lives in Boston."
    let learnedPrivate = fact("Has a brother named Tom.")
    let replaced = MemoryHygiene.adding(new, tier: .deviceOnly, learned: true,
                                        to: [learnedPrivate], learnedIDs: [learnedPrivate.id])
    XCTAssertEqual(replaced.facts.map(\.text), [new])

    let learnedShared = fact("Has a brother named Tom.", .shareable)
    let shared = MemoryHygiene.adding(new, tier: .deviceOnly, learned: true,
                                      to: [learnedShared], learnedIDs: [learnedShared.id])
    XCTAssertEqual(shared.facts.map(\.text), [learnedShared.text, new])

    let typed = fact("Has a brother named Tom.")
    let kept = MemoryHygiene.adding(new, tier: .deviceOnly, learned: true, to: [typed],
                                    learnedIDs: [])
    XCTAssertEqual(kept.facts.map(\.text), [typed.text, new])
  }

  func testAFullStoreDropsTheOldestLearnedFactAndKeepsTypedOnes() {
    let name = fact("Name is Sam.")
    let first = fact("Has a brother named Tom.")
    let second = fact("Loves the Mariners.")
    let outcome = MemoryHygiene.adding("Takes riluzole twice a day.", tier: .deviceOnly,
                                       learned: true, to: [name, first, second],
                                       learnedIDs: [first.id, second.id], limit: 3)
    XCTAssertEqual(outcome.facts.map(\.text),
                   ["Name is Sam.", "Loves the Mariners.", "Takes riluzole twice a day."])
    XCTAssertEqual(outcome.stored?.text, "Takes riluzole twice a day.")
  }

  func testAFullStoreOfTypedFactsTakesNoLearnedOne() {
    let typed = [fact("Name is Sam."), fact("Has a brother named Tom."),
                 fact("Loves the Mariners.")]
    let learned = MemoryHygiene.adding("Takes riluzole twice a day.", tier: .deviceOnly,
                                       learned: true, to: typed, learnedIDs: [], limit: 3)
    XCTAssertEqual(learned, .init(facts: typed, stored: nil))
    // Something the user types still goes in, in place of the oldest.
    let added = MemoryHygiene.adding("Takes riluzole twice a day.", tier: .deviceOnly,
                                     learned: false, to: typed, learnedIDs: [], limit: 3)
    XCTAssertEqual(added.facts.map(\.text),
                   ["Has a brother named Tom.", "Loves the Mariners.",
                    "Takes riluzole twice a day."])
  }

  func testATypedFactAboutSomeoneWithASimilarNameIsStored() {
    let michael = fact("Has a friend named Michael.")
    let grandson = fact("Has a grandson.")
    for (text, learnedIDs) in [("Has a friend named Michelle.", Set<UUID>()),
                               ("Has a granddaughter.", [michael.id, grandson.id])] {
      let outcome = MemoryHygiene.adding(text, tier: .deviceOnly, learned: false,
                                         to: [michael, grandson], learnedIDs: learnedIDs)
      XCTAssertEqual(outcome.facts.map(\.text), [michael.text, grandson.text, text], text)
    }
  }

  func testTheSampleProfileIsStoredWhole() {
    let sample = ["Name is Sam, a retired high school history teacher.",
                  "Has a daughter named Emily who visits on Sundays.",
                  "Loves the Seattle Mariners and watches every game.",
                  "Prefers tea over coffee.", "Was diagnosed with ALS two years ago.",
                  "Takes riluzole twice a day.", "Gets tired in the late afternoon."]
    var facts: [MemoryFact] = []
    for text in sample {
      facts = MemoryHygiene.adding(text, tier: .deviceOnly, learned: false, to: facts,
                                   learnedIDs: []).facts
    }
    XCTAssertEqual(facts.map(\.text), sample)
  }

  func testAFullStoreNeverLoopsOrGrows() {
    let typed = [fact("Name is Sam."), fact("Loves the Mariners.")]
    for learned in [true, false] {
      let outcome = MemoryHygiene.adding("Takes riluzole twice a day.", tier: .deviceOnly,
                                         learned: learned, to: typed, learnedIDs: [], limit: 0)
      XCTAssertEqual(outcome, .init(facts: typed, stored: nil))
    }
    // Several over the limit: learned facts go first, oldest first, and no typed one.
    let old = [fact("Has a brother named Tom."), fact("Name is Sam."), fact("Likes fish."),
               fact("Has two cats.")]
    let outcome = MemoryHygiene.adding("Takes riluzole twice a day.", tier: .deviceOnly,
                                       learned: true, to: old,
                                       learnedIDs: [old[0].id, old[2].id, old[3].id], limit: 3)
    XCTAssertEqual(outcome.facts.map(\.text),
                   ["Name is Sam.", "Has two cats.", "Takes riluzole twice a day."])
  }

  func testTheLengthOfAFactIsLimited() {
    for text in ["Hi.", "   ", String(repeating: "a", count: 141)] {
      let outcome = MemoryHygiene.adding(text, tier: .deviceOnly, learned: false, to: [],
                                         learnedIDs: [])
      XCTAssertEqual(outcome, .init(facts: [], stored: nil), text)
    }
    let padded = MemoryHygiene.adding("  Likes tea.\n", tier: .shareable, learned: false,
                                      to: [], learnedIDs: [])
    XCTAssertEqual(padded.stored?.text, "Likes tea.")
    XCTAssertEqual(padded.stored?.tier, .shareable)
    XCTAssertEqual(padded.facts.map(\.text), ["Likes tea."])
    let longest = "Has a " + String(repeating: "b", count: 134)
    XCTAssertEqual(longest.count, 140)
    XCTAssertNotNil(MemoryHygiene.adding(longest, tier: .deviceOnly, learned: false, to: [],
                                         learnedIDs: []).stored)
    XCTAssertNotNil(MemoryHygiene.adding("Tea.", tier: .deviceOnly, learned: false, to: [],
                                         learnedIDs: []).stored)
  }
}
