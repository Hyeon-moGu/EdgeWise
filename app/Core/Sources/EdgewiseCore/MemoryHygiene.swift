import Foundation

/// Decides how a new fact sits with the facts already stored, so memory does not keep two
/// versions of one fact ("Has a brother named Tom." and "Has a brother, Tom.") or two facts
/// that contradict each other ("Likes fish." and "Does not like fish anymore.").
///
/// What the user typed in Memory or onboarding is never removed or overridden by a fact the
/// app learned by itself. Only learned facts give way to newer ones, or are dropped when the
/// store is full.
public enum MemoryHygiene {
  public enum Relation: Equatable, Sendable {
    /// The same content words: "Has a brother, Tom." and "Has a brother named Tom."
    case same
    /// Says nothing the old fact does not: "Has a brother." against "Has a brother named
    /// Tom."
    case covered
    /// Says everything the old fact does and more: "Has a brother named Tom who lives in
    /// Boston." against "Has a brother named Tom."
    case extends
    /// Cannot both be true: "Does not like fish anymore." against "Likes fish.", "Prefers
    /// coffee over tea." against "Prefers tea over coffee."
    case contradicts
    case unrelated
  }

  /// How a new fact relates to an old one, by their content words.
  ///
  /// Different names are different people ("Has a brother named Tim." is unrelated to "Has a
  /// brother named Tom."), and a comparison never covers or extends a simpler fact: "Likes
  /// coffee." is not said by "Prefers tea over coffee.".
  public static func relation(of new: String, to old: String) -> Relation {
    let new = Key(new)
    let old = Key(old)
    let newSet = Set(new.stems)
    let oldSet = Set(old.stems)
    guard !newSet.isEmpty, !oldSet.isEmpty else { return .unrelated }
    if newSet == oldSet {
      if new.negated != old.negated { return .contradicts }
      if new.comparative, old.comparative, new.stems != old.stems { return .contradicts }
      return .same
    }
    if new.comparative || old.comparative { return .unrelated }
    if newSet.isSubset(of: oldSet) { return new.negated == old.negated ? .covered : .contradicts }
    if oldSet.isSubset(of: newSet), new.negated == old.negated { return .extends }
    return .unrelated
  }

  public struct Outcome: Equatable, Sendable {
    /// Every fact after the addition, oldest first.
    public let facts: [MemoryFact]
    /// The fact that was added, or nil when nothing changed.
    public let stored: MemoryFact?

    public init(facts: [MemoryFact], stored: MemoryFact?) {
      self.facts = facts
      self.stored = stored
    }
  }

  /// The facts after adding one, or the same facts and nil when it should not be stored.
  ///
  /// - Nothing is added when a stored fact already says it (`same` or `covered`), or is
  ///   the same sentence word for word.
  /// - A learned fact never displaces a typed one: when it contradicts something the user
  ///   typed, it is not stored. When the user types "Name is Sam." in onboarding and the
  ///   store later fills with learned facts, "Name is Sam." stays.
  /// - A learned fact that the new one contradicts is replaced; a learned device-only fact
  ///   that the new one extends is replaced. A shareable fact is kept, so a fact the user
  ///   allowed to the cloud does not silently become one that stays on the device.
  /// - When the store is full the oldest learned fact is dropped. If every fact was typed, a
  ///   learned one is not stored, and a typed one takes the place of the oldest.
  ///
  /// - Parameters:
  ///   - learned: true for a fact the app picked out of a conversation, false for one the
  ///     user typed.
  ///   - learnedIDs: the stored facts the app learned by itself; every other one was typed.
  public static func adding(_ text: String, tier: PrivacyTier, learned: Bool,
                            to facts: [MemoryFact], learnedIDs: Set<UUID>,
                            limit: Int = 200) -> Outcome {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let unchanged = Outcome(facts: facts, stored: nil)
    guard (4 ... 140).contains(trimmed.count) else { return unchanged }
    let relations = facts.map { relation(of: trimmed, to: $0.text) }
    let spelled = FactParser.words(trimmed)
    for (fact, relation) in zip(facts, relations) {
      if relation == .same || relation == .covered { return unchanged }
      // "Likes it." has no content word to compare, but twice is still once too many.
      if FactParser.words(fact.text) == spelled { return unchanged }
      if relation == .contradicts, learned, !learnedIDs.contains(fact.id) { return unchanged }
    }
    var result = zip(facts, relations).filter { fact, relation in
      guard learnedIDs.contains(fact.id) else { return true }
      if relation == .contradicts { return false }
      return !(relation == .extends && fact.tier == .deviceOnly)
    }.map { $0.0 }
    let stored = MemoryFact(text: trimmed, tier: tier)
    result.append(stored)
    while result.count > limit {
      if let index = result.firstIndex(where: { learnedIDs.contains($0.id) && $0 != stored }) {
        result.remove(at: index)
      } else if !learned, let index = result.firstIndex(where: { $0.id != stored.id }) {
        result.remove(at: index)
      } else {
        return unchanged
      }
    }
    return Outcome(facts: result, stored: stored)
  }

  // MARK: - Words

  /// The content words of a fact in order, and whether it is negative or a comparison.
  private struct Key {
    let stems: [String]
    let negated: Bool
    let comparative: Bool

    init(_ text: String) {
      let words = FactParser.words(text)
      func isNegation(_ word: String) -> Bool {
        word.hasSuffix("n't") || MemoryHygiene.negations.contains(word)
      }
      negated = words.contains(where: isNegation)
      comparative = words.contains(where: MemoryHygiene.comparatives.contains)
      // "brother" and "brothers" meet, "Emily's" and "Emily" meet. Nothing else is cut:
      // "Michael" and "Michelle", "grandson" and "granddaughter", "cooking" and "cookies"
      // are different things, and a fact the user typed about one must not be dropped as
      // already said, or a learned one replaced, because of the other.
      stems = words
        .filter { !isNegation($0) && !MemoryHygiene.comparatives.contains($0) }
        .filter { !MemoryHygiene.fillers.contains($0) }
        .map(FactParser.singular)
        .filter { !MemoryHygiene.fillers.contains($0) }
    }
  }

  private static let negations: Set<String> = [
    "no", "not", "never", "cannot", "without", "anymore", "longer", "stopped", "quit",
    "hates", "hate", "dislikes", "dislike",
  ]

  /// "Prefers tea over coffee." and "Prefers coffee over tea." share every word; only their
  /// order tells them apart.
  private static let comparatives: Set<String> = ["over", "than", "instead", "rather"]

  /// Words that do not change what a fact says about the user. Liking words are here too:
  /// "Loves fish." says the same as "Likes fish.".
  private static let fillers: Set<String> = [
    "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "for", "with", "who", "that",
    "which", "is", "are", "was", "has", "have", "had", "named", "name", "called", "very",
    "really", "also", "his", "her", "their", "my", "user", "does", "do", "likes", "like",
    "loves", "love", "enjoys", "enjoy", "prefers", "prefer", "it", "s",
  ]
}
