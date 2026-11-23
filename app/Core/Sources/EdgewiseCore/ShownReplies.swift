import Foundation

/// The replies on screen for the remark being answered, and which of them a new draft must
/// steer clear of.
///
/// Drafting starts while the other person is still talking, so several drafts can be made for
/// one remark. Only a draft the user asked for ("More") should avoid what was already shown.
/// A redraft made because the other person kept talking is free to offer the same good reply
/// again: treating it like a request for more told the model the user wanted something
/// different and threw the best reply away.
public struct ShownReplies: Equatable, Sendable {
  /// How many earlier replies are remembered while the user keeps asking for more.
  public static let limit = 12

  public private(set) var texts: [String] = []

  public init() {}

  /// What the next draft must not repeat: everything shown, but only when the user asked for
  /// more.
  public func toAvoid(askedForMore: Bool) -> [String] {
    askedForMore ? texts : []
  }

  /// Notes the replies that are now on screen. A set the user asked for adds to what was
  /// shown; any other draft replaces it.
  public mutating func record(_ replies: [String], askedForMore: Bool) {
    texts = askedForMore ? Array((texts + replies).suffix(Self.limit)) : replies
  }

  /// The exchange is over, or a new remark has arrived.
  public mutating func reset() {
    texts = []
  }
}
