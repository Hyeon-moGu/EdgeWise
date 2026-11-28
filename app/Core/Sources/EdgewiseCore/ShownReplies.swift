import Foundation

/// The replies on screen for the remark being answered, and which of them a new draft avoids.
///
/// Only a draft the user asked for ("More") avoids what was shown. A redraft because the
/// other person kept talking may offer the same good reply again.
public struct ShownReplies: Equatable, Sendable {
  /// How many earlier replies are remembered while the user keeps asking for more.
  public static let limit = 12

  public private(set) var texts: [String] = []
  /// Whether any of `texts` was drafted with a device-only fact in view, so a request that
  /// may reach the cloud must not name them.
  public private(set) var drawOnPrivateFacts = false

  public init() {}

  /// What the next draft must not repeat.
  public func toAvoid(askedForMore: Bool) -> [String] {
    askedForMore ? texts : []
  }

  /// Notes the replies now on screen, added to what was shown when the user asked for more.
  public mutating func record(_ replies: [String], askedForMore: Bool,
                              drawOnPrivateFacts: Bool = false) {
    texts = askedForMore ? Array((texts + replies).suffix(Self.limit)) : replies
    self.drawOnPrivateFacts = drawOnPrivateFacts || askedForMore && self.drawOnPrivateFacts
  }

  /// Forgets the replies, when the exchange is over or a new remark has arrived.
  public mutating func reset() {
    texts = []
    drawOnPrivateFacts = false
  }
}
