import Foundation

/// Where a remembered fact is allowed to go.
public enum PrivacyTier: String, Codable, Sendable {
  /// Only ever placed in prompts that run on this device.
  case deviceOnly
  /// May be included when a request falls back to the cloud model.
  case shareable
}

public struct MemoryFact: Identifiable, Codable, Equatable, Sendable {
  public var id = UUID()
  public var text: String
  public var tier: PrivacyTier
  public var createdAt = Date()

  public init(text: String, tier: PrivacyTier) {
    self.text = text
    self.tier = tier
  }
}

public struct Turn: Identifiable, Equatable, Sendable {
  public enum Speaker: Sendable {
    /// Something the other person said.
    case partner
    /// Something the user said through the app.
    case user
    /// A one-sentence description of a photo the user took to talk about.
    case scene
  }

  public let id = UUID()
  public let speaker: Speaker
  public let text: String

  public init(speaker: Speaker, text: String) {
    self.speaker = speaker
    self.text = text
  }
}

// MARK: - What each tile is for

/// What a tile's reply does in the conversation. Shown as a small label and a colour, so the
/// user can find the kind of reply they want without reading all four.
public enum SlotRole: String, Sendable {
  case yes, no
  case first, second
  case answer
  case react, feel
  case ask
  case unsure, neither, next, comment
  /// A reply the user gave before to a remark like this one, shown without asking a model.
  case usual
  /// A reply built on a word or two the user typed (see `HintExpansion`).
  case hinted

  public var title: String {
    switch self {
    case .usual: "LAST TIME"
    case .hinted: "YOUR IDEA"
    case .yes: "YES"
    case .no: "NO"
    case .first: "FIRST ONE"
    case .second: "SECOND ONE"
    case .answer: "ANSWER"
    case .react: "REPLY"
    case .feel: "HOW I FEEL"
    case .ask: "ASK"
    case .unsure: "NOT SURE"
    case .neither: "SOMETHING ELSE"
    case .next: "WHAT NEXT"
    case .comment: "COMMENT"
    }
  }

  public var symbol: String {
    switch self {
    case .usual: "clock.arrow.circlepath"
    case .hinted: "lightbulb.fill"
    case .yes: "hand.thumbsup.fill"
    case .no: "hand.thumbsdown.fill"
    case .first: "1.circle.fill"
    case .second: "2.circle.fill"
    case .answer: "text.bubble.fill"
    case .react: "heart.fill"
    case .feel: "face.smiling"
    case .ask: "questionmark.bubble.fill"
    case .unsure: "ellipsis.bubble.fill"
    case .neither: "arrow.triangle.branch"
    case .next: "arrow.right.circle.fill"
    case .comment: "text.bubble.fill"
    }
  }
}

/// The kind of thing the other person just said. A fixed yes / no / ask / other split forced
/// odd replies onto open questions and news (a "No" tile for "I got the job!"), so the four
/// slots change what they hold with the kind of remark. The third slot is always a question
/// back and the fourth is always the way out, so those positions can still be learned.
public enum RemarkKind: String, Sendable {
  case yesNo, choice, open, statement, scene

  /// The role of each of the four slots, top-left to bottom-right.
  public var roles: [SlotRole] {
    switch self {
    case .yesNo: [.yes, .no, .ask, .unsure]
    case .choice: [.first, .second, .ask, .neither]
    case .open: [.answer, .answer, .ask, .unsure]
    case .statement: [.react, .feel, .ask, .next]
    case .scene: [.comment, .comment, .ask, .neither]
    }
  }

  /// What the model is asked to put in each numbered line. The numbering is the same every
  /// turn; only the meanings change. Measured on the on-device model: changing the labels
  /// from turn to turn broke its formatting, changing only the meanings did not.
  public var slotMeanings: String {
    switch self {
    case .yesNo:
      "1 says yes, 2 says no, 3 asks a new question about it, 4 is unsure or says later."
    case .choice:
      "1 picks the first option, 2 picks the second option, 3 asks a new question about it, 4 wants something else."
    case .open:
      "1 and 2 are two different short answers, 3 asks a new question back, 4 does not know."
    case .statement:
      "1 reacts to what they said, 2 says how the user feels about it, 3 asks a question about it, 4 proposes a next step."
    case .scene:
      "1 and 2 are two different comments on what the user sees, 3 asks a question about it, 4 asks for something else."
    }
  }

  /// Decides the kind from the wording alone. Rules rather than a model call: it is instant,
  /// it never fails, and the small on-device model was unreliable at branching by itself.
  public static func classify(_ remark: String) -> RemarkKind {
    let sentences = split(remark.lowercased())
    // The last question in the remark is what needs answering ("Emily called. Do you want …?").
    guard let question = sentences.last(where: isQuestion) else { return .statement }

    let words = question.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
    let padded = " " + words.joined(separator: " ") + " "
    if padded.contains(" or "), !padded.contains(" or not "), !padded.contains(" or something ") {
      return .choice
    }
    if padded.hasPrefix(" how about ") || padded.hasPrefix(" what about ") { return .yesNo }
    if let first = words.first, openers.contains(first) { return .open }
    return .yesNo
  }

  /// The part of a remark a reply has to answer: its last question, or its last sentence
  /// when it asks nothing ("Emily called. Do you want to come?" -> "Do you want to come?").
  ///
  /// Quoted in the line that ends every request. Measured on the on-device model: after a
  /// question the user left unanswered (tea or coffee), the next one ("Should I open the
  /// window a little?") got "Yes, I need more tea." The small model attends most to the
  /// last line, so naming the remark there keeps the replies on it.
  public static func focus(of remark: String) -> String {
    let sentences = split(remark, keepingCase: true)
    let chosen = sentences.last(where: { isQuestion($0.lowercased()) }) ?? sentences.last
      ?? remark.trimmingCharacters(in: .whitespacesAndNewlines)
    // A very long sentence keeps its end, where the question usually is.
    let words = chosen.split(separator: " ")
    return words.count > 30 ? words.suffix(30).joined(separator: " ") : chosen
  }

  /// Splits into sentences, keeping the question mark so "How are you? Did you eat?" gives
  /// two questions rather than one.
  private static func split(_ text: String, keepingCase: Bool = false) -> [String] {
    var sentences: [String] = []
    var current = ""
    for character in text {
      if ".!?\n".contains(character) {
        if character == "?" || (keepingCase && character != "\n") { current.append(character) }
        let trimmed = current.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, trimmed != "?", trimmed.count > 1 || !".!".contains(trimmed) {
          sentences.append(trimmed)
        }
        current = ""
      } else {
        current.append(character)
      }
    }
    let rest = current.trimmingCharacters(in: .whitespaces)
    if !rest.isEmpty { sentences.append(rest) }
    return sentences
  }

  private static func isQuestion(_ sentence: String) -> Bool {
    if sentence.contains("?") { return true }
    // Speech recognition sometimes leaves the question mark out.
    guard let first = sentence.split(separator: " ").first.map(String.init) else { return false }
    return openers.contains(first) || auxiliaries.contains(first)
  }

  private static let openers: Set<String> = [
    "what", "what's", "how", "how's", "why", "where", "where's", "when", "who", "who's",
    "which", "whose",
  ]

  private static let auxiliaries: Set<String> = [
    "do", "does", "did", "is", "are", "was", "were", "can", "could", "will", "would",
    "should", "shall", "have", "has", "had", "may", "might", "am", "isn't", "aren't",
    "don't", "doesn't", "didn't", "won't", "wouldn't", "can't", "couldn't",
  ]
}

/// The kinds the user can ask four more of, from the More screen.
public enum Direction: String, CaseIterable, Identifiable, Sendable {
  case yes, no, askBack, somethingElse

  public var id: String { rawValue }

  public var symbol: String { role.symbol }

  /// The role given to the four replies that come back.
  public var role: SlotRole {
    switch self {
    case .yes: .yes
    case .no: .no
    case .askBack: .ask
    case .somethingElse: .neither
    }
  }

  /// How the kind is described to the model.
  public var kind: String {
    switch self {
    case .yes: "replies that agree or say yes"
    case .no: "replies that decline or say no"
    case .askBack: "questions to ask the other person"
    case .somethingElse: "replies that change the subject"
    }
  }
}

/// One reply tile.
public struct Reply: Identifiable, Equatable, Sendable {
  public let id = UUID()
  public let text: String
  /// Nil for replies with no particular role: starters, photo replies, saved phrases.
  public let role: SlotRole?
  /// The slot (0 to 3) this reply belongs in, so a missing line leaves its own slot empty
  /// instead of shifting the others. Nil means "in order".
  public let slot: Int?

  public init(text: String, role: SlotRole? = nil, slot: Int? = nil) {
    self.text = text
    self.role = role
    self.slot = slot
  }

  public static func == (lhs: Reply, rhs: Reply) -> Bool {
    lhs.text == rhs.text && lhs.role == rhs.role && lhs.slot == rhs.slot
  }
}
