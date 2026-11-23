import Foundation

/// Turns the text a model wrote into facts worth remembering, and rejects the ones it made up.
public enum FactParser {
  public struct FoundFact: Equatable, Sendable {
    public let text: String
    public let sensitive: Bool

    public init(text: String, sensitive: Bool) {
      self.text = text
      self.sensitive = sensitive
    }
  }

  /// One fact per line; "[private]" in front marks a sensitive one; "none" means nothing.
  public static func parse(_ text: String) -> [FoundFact] {
    var facts: [FoundFact] = []
    for line in text.components(separatedBy: .newlines) {
      var body = line.trimmingCharacters(in: .whitespaces)
      body = String(body.drop { $0 == "-" || $0 == "•" || $0 == "*" || $0 == " " })
      guard !body.isEmpty, body.lowercased() != "none", body.lowercased() != "none." else {
        continue
      }
      // "[private] Takes riluzole." The model sometimes invents other tags; drop those.
      var sensitive = false
      if body.hasPrefix("["), let close = body.firstIndex(of: "]") {
        sensitive = body[..<close].lowercased().contains("private")
        body = String(body[body.index(after: close)...])
      }
      body = body.trimmingCharacters(in: .whitespaces)
      guard body.count >= 6, !ReplyParser.looksLikeRefusal(body) else { continue }
      facts.append(FoundFact(text: body, sensitive: sensitive))
    }
    return Array(facts.prefix(2))
  }

  /// True when most of the fact's content words occur in the source text. A small model
  /// sometimes invents a fact ("has diabetes") that nobody said; this keeps those out.
  public static func isGrounded(_ fact: String, in source: String) -> Bool {
    let factStems = stems(fact).subtracting(ignored)
    guard !factStems.isEmpty else { return false }
    let overlap = factStems.intersection(stems(source)).count
    return Double(overlap) / Double(factStems.count) >= 0.6
  }

  // MARK: - What a fact may be drawn from

  /// The words a fact may be drawn from: always the user's own reply, and the other person's
  /// words only when the reply plainly agrees with them. "Do you still like the lake house?"
  /// answered with "No" must not be remembered as "likes the lake house", even though every
  /// word of that fact was said.
  public static func groundingSource(partner: String, spoken: String) -> String {
    affirms(spoken) ? partner + " " + spoken : spoken
  }

  /// False when nothing in the exchange could support a fact ("No.", "Hm."), so no model
  /// needs to be asked.
  public static func isWorthMining(partner: String, spoken: String) -> Bool {
    !stems(groundingSource(partner: partner, spoken: spoken)).subtracting(ignored).isEmpty
  }

  /// True when the reply opens by agreeing and does not take it back ("Yes, but not any
  /// more"). When in doubt it is false: missing a fact costs little, storing a false one
  /// puts words in the user's mouth later.
  ///
  /// "Yes" and its kin agree wherever they open the reply. Other words agree only when they
  /// are the whole first clause: "Right." agrees, "Right now I'm tired" does not.
  public static func affirms(_ reply: String) -> Bool {
    let lowered = reply.lowercased().replacingOccurrences(of: "’", with: "'")
    func words(_ text: String) -> [String] {
      text.components(separatedBy: CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: "'")).inverted)
        .filter { !$0.isEmpty }
    }
    let all = words(lowered)
    guard let first = all.first else { return false }
    let clause = words(lowered.components(separatedBy: CharacterSet(charactersIn: ",.!?;:"))
      .first { !words($0).isEmpty } ?? "").joined(separator: " ")
    guard plainYes.contains(first) || agreeingClauses.contains(clause) else { return false }
    return !all.contains { takingBack.contains($0) || $0.hasSuffix("n't") }
  }

  /// Agree wherever they open the reply.
  private static let plainYes: Set<String> = ["yes", "yeah", "yep", "yup"]

  /// Agree only when they are the whole first clause.
  private static let agreeingClauses: Set<String> = [
    "sure", "absolutely", "definitely", "exactly", "correct", "right", "always", "indeed",
    "of course", "i do", "i am", "i did", "i have", "we do", "we did", "that's right",
    "that's true",
  ]

  private static let takingBack: Set<String> = [
    "no", "not", "never", "but", "except", "anymore", "used", "hardly", "rarely",
  ]

  private static let ignored: Set<String> = [
    "name", "named", "likes", "enjoy", "every", "their", "there",
  ]

  private static func stems(_ text: String) -> Set<String> {
    Set(text.lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { $0.count >= 4 }
      .map { String($0.prefix(5)) })
  }
}
