import EdgewiseCore
import XCTest

final class StyleProfileTests: XCTestCase {
  func testTooFewSentencesSayNothing() {
    XCTAssertNil(StyleProfile.describe(["Yeah.", "Nope.", "Okay then."]))
  }

  func testCasualShortSpeaker() throws {
    let description = try XCTUnwrap(StyleProfile.describe([
      "Yeah, sounds good.", "Nope, not today.", "I'm fine.", "Okay, let's go!", "Don't worry.",
      "Yeah, I'd like that.",
    ]))
    XCTAssertTrue(description.contains("very short"))
    XCTAssertTrue(description.contains("uses contractions"))
    XCTAssertTrue(description.contains("casual words"))
    XCTAssertFalse(description.contains("please or thanks"))
  }

  func testFormalPoliteSpeaker() throws {
    let description = try XCTUnwrap(StyleProfile.describe([
      "Could you please bring me a glass of water when you have a moment?",
      "Thank you very much for coming to see me this afternoon.",
      "I would like to watch the game with you this evening, please.",
      "I do not think that I will be able to join you on Friday.",
      "Please let me know what the doctor said about the results.",
    ]))
    XCTAssertTrue(description.contains("fuller sentences"))
    XCTAssertTrue(description.contains("rarely uses contractions"))
    XCTAssertTrue(description.contains("please or thanks"))
    XCTAssertFalse(description.contains("casual words"))
  }

  func testDescriptionNeverQuotesTheUsersWords() throws {
    let samples = ["Emily is my daughter.", "I take riluzole.", "Tom lives in Tacoma.",
                   "The Mariners won.", "I'm tired today."]
    let description = try XCTUnwrap(StyleProfile.describe(samples))
    for word in ["Emily", "riluzole", "Tom", "Tacoma", "Mariners"] {
      XCTAssertFalse(description.contains(word), word)
    }
  }

  func testExamplesAreRecentShortAndDistinct() {
    let samples = ["First one.", "Yeah, okay.", "yeah, okay.", "Hi", "Sounds good to me.",
                   "This sentence is far too long to be useful as an example of how I usually talk to people."]
    XCTAssertEqual(StyleProfile.examples(from: samples), ["Sounds good to me.", "yeah, okay.", "First one."])
  }
}
