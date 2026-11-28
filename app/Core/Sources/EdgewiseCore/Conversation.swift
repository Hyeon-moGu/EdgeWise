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
  /// Whether this line may carry something kept on the device: a reply drafted with a
  /// device-only fact in view, or the user's own words. Such a line never reaches the cloud.
  public let staysOnDevice: Bool

  public init(speaker: Speaker, text: String, staysOnDevice: Bool = false) {
    self.speaker = speaker
    self.text = text
    self.staysOnDevice = staysOnDevice
  }
}

extension Turn {
  /// Whether a picked tile becomes a line that stays on the device: a reply recalled from the
  /// user's own history, one drafted with a device-only fact in view, or the question back
  /// written from an answer that stays on the device.
  ///
  /// - Parameters:
  ///   - draftedWithPrivateFacts: the tiles on screen may draw on a device-only fact.
  ///   - followUp: the question back on offer, if any.
  ///   - last: the conversation's last line, the answer a question back follows.
  public static func staysOnDevice(picking reply: Reply, draftedWithPrivateFacts: Bool,
                                   followUp: Reply?, after last: Turn?) -> Bool {
    if reply.role == .usual || draftedWithPrivateFacts { return true }
    return followUp?.text == reply.text && last?.staysOnDevice == true
  }
}

// MARK: - What each tile is for

/// What a tile's reply does, shown as a label and a colour so the user can find the kind of
/// reply they want without reading all four.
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
  /// The slot (0 to 3), so a missing line leaves its own slot empty; nil means in order.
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
