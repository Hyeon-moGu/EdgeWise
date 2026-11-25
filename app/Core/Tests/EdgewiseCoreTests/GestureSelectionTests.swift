import EdgewiseCore
import XCTest

final class GestureSelectionTests: XCTestCase {
  private let replies = ["tile-0", "tile-1", "tile-2", "tile-3"]
  /// The way out under the tiles ("None of these"): opens other choices, says nothing.
  private let wayOut = "ladder-none"

  /// A yes-or-no question on screen: the first tile says yes, the second says no.
  private func yesNoQuestion() -> GestureSelection {
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: replies + [wayOut], replyCount: 4, yes: "tile-0",
                               no: "tile-1", immediate: [wayOut]), at: 0)
    return selection
  }

  /// Any other remark: replies are offered one at a time.
  private func otherRemark() -> GestureSelection {
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: replies + [wayOut], replyCount: 4, immediate: [wayOut]),
                         at: 0)
    return selection
  }

  /// Answers "not yes" and then "not no" to the yes-or-no question.
  private func answerNeither(_ selection: inout GestureSelection) {
    _ = selection.handle(.yes, at: 5)
    _ = selection.handle(.no, at: 5.5)          // not yes
    _ = selection.handle(.no, at: 7)
    _ = selection.handle(.yes, at: 7.5)         // not no
  }

  // MARK: - Replies to something that asks for no answer

  /// A statement was made, or nobody has spoken yet: the replies are there, none on offer.
  private func statement() -> GestureSelection {
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: replies + [wayOut], replyCount: 4, immediate: [wayOut],
                               waitsForNo: true), at: 0)
    return selection
  }

  func testANodAfterAStatementSaysNothing() {
    // Seen on the iPad: the idle app said "Hi, how are you?" after a nod at nobody.
    var selection = statement()
    XCTAssertNil(selection.offered)
    XCTAssertEqual(selection.handle(.yes, at: 5), [])
    XCTAssertNil(selection.pending)
    XCTAssertEqual(selection.tick(at: 8), [])
    XCTAssertEqual(selection.handle(.yes, at: 9), [])
  }

  func testAShakeAfterAStatementStartsTheOffers() {
    var selection = statement()
    XCTAssertEqual(selection.handle(.no, at: 5), [.offered("tile-0")])
    XCTAssertEqual(selection.handle(.no, at: 6), [.offered("tile-1")])
    XCTAssertEqual(selection.handle(.yes, at: 7), [.armed("tile-1")])
    XCTAssertEqual(selection.tick(at: 8.3), [.select("tile-1")])
  }

  // MARK: - The question back, after a yes-or-no answer

  /// After the yes or no was said: only the question back is offered, and a shake passes.
  private func questionBack() -> GestureSelection {
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: ["tile-2", "followup-skip"], replyCount: 1,
                               immediate: ["followup-skip"], skip: "followup-skip"), at: 0)
    return selection
  }

  func testTheQuestionBackIsOfferedAndANodSaysIt() {
    var selection = questionBack()
    XCTAssertEqual(selection.offered, "tile-2")
    XCTAssertEqual(selection.handle(.yes, at: 5), [.armed("tile-2")])
    XCTAssertEqual(selection.tick(at: 6.3), [.select("tile-2")])
  }

  func testAShakePassesOnTheQuestionBack() {
    var selection = questionBack()
    XCTAssertEqual(selection.handle(.no, at: 5), [.select("followup-skip")])
    XCTAssertNil(selection.offered)
  }

  func testAShakeTakesTheQuestionBackBackAndTheNextShakePasses() {
    var selection = questionBack()
    _ = selection.handle(.yes, at: 5)
    XCTAssertEqual(selection.handle(.no, at: 5.5), [.cancelled])
    XCTAssertEqual(selection.tick(at: 8), [])
    XCTAssertEqual(selection.handle(.no, at: 8), [.select("followup-skip")])
  }

  // MARK: - A yes-or-no question

  func testANodSaysTheYesReplyAfterTheCountdown() {
    var selection = yesNoQuestion()
    XCTAssertTrue(selection.answersDirectly)
    XCTAssertNil(selection.offered)
    XCTAssertEqual(selection.handle(.yes, at: 5), [.armed("tile-0")])
    XCTAssertEqual(selection.pending, "tile-0")
    XCTAssertEqual(selection.tick(at: 5.6), [])
    XCTAssertEqual(selection.tick(at: 6.3), [.select("tile-0")])
    XCTAssertNil(selection.pending)
  }

  func testAShakeSaysTheNoReplyAfterTheCountdown() {
    var selection = yesNoQuestion()
    XCTAssertEqual(selection.handle(.no, at: 5), [.armed("tile-1")])
    XCTAssertEqual(selection.tick(at: 6.3), [.select("tile-1")])
  }

  func testAShakeTakesANodBackAndTheQuestionCanStillBeAnswered() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    XCTAssertEqual(selection.handle(.no, at: 5.5), [.cancelled])
    XCTAssertEqual(selection.tick(at: 8), [])
    XCTAssertTrue(selection.answersDirectly)
    // After a moment to settle, a shake is a plain no again.
    XCTAssertEqual(selection.handle(.no, at: 5.8), [])
    XCTAssertEqual(selection.handle(.no, at: 7), [.armed("tile-1")])
  }

  func testAMistakenNoIsCorrectedWithANodAndThenANodIsYes() {
    // The shake was an accident. The nod takes it back, and the next nod must mean yes,
    // not some other reply.
    var selection = yesNoQuestion()
    _ = selection.handle(.no, at: 5)
    XCTAssertEqual(selection.handle(.yes, at: 5.5), [.cancelled])
    XCTAssertTrue(selection.answersDirectly)
    XCTAssertEqual(selection.handle(.yes, at: 7), [.armed("tile-0")])
    XCTAssertEqual(selection.tick(at: 8.2), [.select("tile-0")])
  }

  func testTakingBothBackMeansNeitherAndTheOtherRepliesAreOffered() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    _ = selection.handle(.no, at: 5.5)          // not yes
    _ = selection.handle(.no, at: 7)
    XCTAssertEqual(selection.handle(.yes, at: 7.5), [.cancelled, .offered("tile-2")])  // not no
    XCTAssertFalse(selection.answersDirectly)
    XCTAssertEqual(selection.handle(.no, at: 9), [.offered("tile-3")])
    XCTAssertEqual(selection.handle(.yes, at: 10), [.armed("tile-3")])
    XCTAssertEqual(selection.tick(at: 11.2), [.select("tile-3")])
  }

  func testAfterNeitherYesAndNoAreNotOfferedAgain() {
    // "Not yes and not no" was the answer: a nod must not say either of them now.
    var selection = yesNoQuestion()
    answerNeither(&selection)
    var seen: [String?] = [selection.offered]
    var time = 9.0
    for _ in 0 ..< 5 {
      _ = selection.handle(.no, at: time)
      seen.append(selection.offered)
      time += 1
    }
    XCTAssertEqual(seen, ["tile-2", "tile-3", wayOut, "tile-2", "tile-3", wayOut])
  }

  func testANewQuestionGoesBackToAnsweringDirectly() {
    var selection = yesNoQuestion()
    answerNeither(&selection)
    XCTAssertFalse(selection.answersDirectly)
    // New words in the tiles are new targets.
    selection.setTargets(.init(ids: ["tile-0b", "tile-1b", wayOut], replyCount: 2,
                               yes: "tile-0b", no: "tile-1b", immediate: [wayOut]), at: 20)
    XCTAssertTrue(selection.answersDirectly)
  }

  // MARK: - Any other remark

  func testRepliesAreOfferedOneAtATime() {
    var selection = otherRemark()
    XCTAssertFalse(selection.answersDirectly)
    XCTAssertEqual(selection.offered, "tile-0")
    XCTAssertEqual(selection.handle(.no, at: 5), [.offered("tile-1")])
    XCTAssertEqual(selection.handle(.no, at: 6), [.offered("tile-2")])
    XCTAssertEqual(selection.handle(.yes, at: 7), [.armed("tile-2")])
    XCTAssertEqual(selection.tick(at: 8.2), [.select("tile-2")])
  }

  func testAfterTheWayOutTheFirstIsOfferedAgain() {
    var selection = otherRemark()
    var seen: [String?] = [selection.offered]
    var time = 5.0
    for _ in 0 ..< 5 {
      _ = selection.handle(.no, at: time)
      seen.append(selection.offered)
      time += 1
    }
    XCTAssertEqual(seen, ["tile-0", "tile-1", "tile-2", "tile-3", wayOut, "tile-0"])
  }

  func testNothingMovesByItself() {
    // The user takes as long as they need to read: the offer waits for a signal.
    var selection = otherRemark()
    for time in stride(from: 0.0, through: 120, by: 0.5) {
      XCTAssertEqual(selection.tick(at: time), [])
    }
    XCTAssertEqual(selection.offered, "tile-0")
  }

  func testAShakeTakesANodBackAndTheSameReplyStaysOffered() {
    var selection = otherRemark()
    _ = selection.handle(.yes, at: 5)
    XCTAssertEqual(selection.handle(.no, at: 5.5), [.cancelled])
    XCTAssertEqual(selection.offered, "tile-0")
    XCTAssertEqual(selection.tick(at: 30), [])
    XCTAssertEqual(selection.offered, "tile-0")
    // The next shake moves on as usual.
    XCTAssertEqual(selection.handle(.no, at: 31), [.offered("tile-1")])
  }

  func testTheWayOutIsChosenAtOnce() {
    // Opening other choices says nothing aloud, so there is no countdown to sit through.
    var selection = otherRemark()
    for time in [5.0, 6, 7, 8] { _ = selection.handle(.no, at: time) }
    XCTAssertEqual(selection.offered, wayOut)
    XCTAssertEqual(selection.handle(.yes, at: 9), [.select(wayOut)])
    XCTAssertNil(selection.pending)
    // A second bob of the same nod does not choose again.
    XCTAssertEqual(selection.handle(.yes, at: 9.3), [])
    XCTAssertEqual(selection.tick(at: 12), [])
  }

  func testANodNeverSaysTheNoReply() {
    // The model left the yes slot unusable, so the question cannot be answered directly. The
    // no reply is still there, and a nod ("yes, say this") must never say it.
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: ["tile-1", "tile-2", "tile-3", wayOut], replyCount: 3,
                               yes: "tile-0", no: "tile-1", immediate: [wayOut]), at: 0)
    XCTAssertFalse(selection.answersDirectly)
    var seen: [String?] = [selection.offered]
    var time = 5.0
    for _ in 0 ..< 4 {
      _ = selection.handle(.no, at: time)
      seen.append(selection.offered)
      time += 1
    }
    XCTAssertEqual(seen, ["tile-2", "tile-3", wayOut, "tile-2", "tile-3"])
  }

  func testAYesOrNoQuestionOffersNothingOneAtATime() {
    var selection = yesNoQuestion()
    XCTAssertNil(selection.offered)
    XCTAssertEqual(selection.tick(at: 10), [])
    XCTAssertNil(selection.offered)
  }

  func testWithOnlyOneOfYesAndNoRepliesAreOfferedOneAtATime() {
    // The model left the "no" slot unusable: a shake has nothing to say.
    var selection = GestureSelection()
    selection.setTargets(.init(ids: ["tile-0", "tile-2"], replyCount: 2, yes: "tile-0",
                               no: "tile-1"), at: 0)
    XCTAssertFalse(selection.answersDirectly)
    XCTAssertEqual(selection.offered, "tile-0")
  }

  // MARK: - A list of other choices

  func testInAListOfChoicesOnlyWhatSpeaksWaits() {
    // After "None of these": other replies, a request for a yes-or-no question, saved
    // phrases, Help, and back. Asking for a question and Help are said aloud.
    let list = ["menu-different", "menu-yesno", "menu-phrases", "menu-help", wayOut]
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: list, replyCount: 4,
                               immediate: ["menu-different", "menu-phrases", wayOut]), at: 0)
    XCTAssertEqual(selection.offered, "menu-different")
    XCTAssertEqual(selection.handle(.no, at: 5), [.offered("menu-yesno")])
    XCTAssertEqual(selection.handle(.yes, at: 6), [.armed("menu-yesno")])
    XCTAssertEqual(selection.tick(at: 7.2), [.select("menu-yesno")])

    var other = GestureSelection(confirmDelay: 1.2)
    other.setTargets(.init(ids: list, replyCount: 4,
                           immediate: ["menu-different", "menu-phrases", wayOut]), at: 0)
    XCTAssertEqual(other.handle(.yes, at: 5), [.select("menu-different")])
  }

  // MARK: - Nothing to answer

  func testWithNoRepliesOnScreenANodDoesNothing() {
    // The user has just spoken. A nod made out of habit must do nothing.
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: [wayOut], replyCount: 0, immediate: [wayOut]), at: 0)
    XCTAssertNil(selection.offered)
    XCTAssertEqual(selection.handle(.yes, at: 5), [])
    XCTAssertEqual(selection.handle(.yes, at: 6), [])
    XCTAssertEqual(selection.tick(at: 9), [])
    XCTAssertNil(selection.pending)
  }

  func testWithNoRepliesAShakeOffersTheWayOut() {
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: [wayOut], replyCount: 0, immediate: [wayOut]), at: 0)
    XCTAssertEqual(selection.handle(.no, at: 5), [.offered(wayOut)])
    XCTAssertEqual(selection.handle(.yes, at: 6), [.select(wayOut)])
  }

  // MARK: - Safety

  func testSignalsAreIgnoredRightAfterTheRepliesAppear() {
    // A nod made while listening must not answer a question that has only just appeared.
    var selection = GestureSelection()
    selection.setTargets(.init(ids: replies, replyCount: 4, yes: "tile-0", no: "tile-1"), at: 10)
    XCTAssertEqual(selection.handle(.yes, at: 10.3), [])
    XCTAssertEqual(selection.handle(.yes, at: 10.7), [.armed("tile-0")])
  }

  func testNewWordsInTheTilesDropAnAnswerThatWasWaiting() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    selection.setTargets(.init(ids: ["tile-0b", "tile-1b"], replyCount: 2, yes: "tile-0b",
                               no: "tile-1b"), at: 5.4)
    XCTAssertNil(selection.pending)
    XCTAssertEqual(selection.tick(at: 9), [])
  }

  func testAnAnswerThatCouldNotBeGivenOnTimeIsDropped() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    // Frames stopped; the next one arrives 40 seconds later.
    XCTAssertEqual(selection.tick(at: 45), [.cancelled])
    XCTAssertNil(selection.pending)
    // That was not the user taking the yes back: the question is still answered directly.
    XCTAssertTrue(selection.answersDirectly)
  }

  func testSuspendingDropsAnAnswerThatWasWaitingAndResumingSettlesFirst() {
    var selection = yesNoQuestion()
    _ = selection.handle(.yes, at: 5)
    selection.suspend()
    XCTAssertNil(selection.pending)
    XCTAssertEqual(selection.tick(at: 9), [])
    selection.resume(at: 20)
    XCTAssertEqual(selection.handle(.yes, at: 20.2), [])
    XCTAssertEqual(selection.handle(.yes, at: 21), [.armed("tile-0")])
  }

  func testNothingOnScreenMeansNothingHappens() {
    var selection = GestureSelection()
    XCTAssertEqual(selection.handle(.yes, at: 5), [])
    XCTAssertEqual(selection.handle(.no, at: 6), [])
  }

  // MARK: - Blinks

  func testOneBlinkIsYesAndTwoAreNo() {
    var selection = yesNoQuestion()
    XCTAssertEqual(selection.handle(.blink, at: 5), [.armed("tile-0")])
    XCTAssertEqual(selection.tick(at: 6.3), [.select("tile-0")])

    var second = yesNoQuestion()
    _ = second.handle(.blink, at: 5)
    XCTAssertEqual(second.handle(.blink, at: 5.8), [.armed("tile-1")])
    XCTAssertEqual(second.tick(at: 6.3), [])
    XCTAssertEqual(second.tick(at: 7.1), [.select("tile-1")])
  }

  func testThreeBlinksMeanNeitherAndMoveOn() {
    var selection = yesNoQuestion()
    _ = selection.handle(.blink, at: 5)
    _ = selection.handle(.blink, at: 5.8)
    XCTAssertEqual(selection.handle(.blink, at: 6.6), [.cancelled, .offered("tile-2")])
    // From here one blink says the offered reply and two show the next.
    XCTAssertEqual(selection.handle(.blink, at: 8), [.armed("tile-2")])
    XCTAssertEqual(selection.handle(.blink, at: 8.7), [.cancelled, .offered("tile-3")])
  }

  func testWithNoRepliesABlinkOffersTheWayOut() {
    // Blinks have no separate "no", so the first blink only shows what is on offer.
    var selection = GestureSelection(confirmDelay: 1.2)
    selection.setTargets(.init(ids: [wayOut], replyCount: 0, immediate: [wayOut]), at: 0)
    XCTAssertEqual(selection.handle(.blink, at: 5), [.offered(wayOut)])
    XCTAssertNil(selection.pending)
  }
}
