import Foundation

/// Decides how a new fact sits with the facts already stored, so memory does not keep two
/// versions of one fact or two facts that contradict each other.
///
/// What the user typed is never removed or overridden by a fact the app learned by itself.
public enum MemoryHygiene {
  public enum Relation: Equatable, Sendable {
    /// The same content words: "Has a brother, Tom." and "Has a brother named Tom."
    case same
    /// Says nothing the old fact does not.
    case covered
    /// Says everything the old fact does and more.
    case extends
    /// Cannot both be true: "Does not like fish anymore." against "Likes fish."
    case contradicts
    case unrelated
  }

  /// How a new fact relates to an old one, by their content words. Different names are
  /// different people, and a comparison never covers or extends a simpler fact.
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
  /// - Nothing is added when a stored fact already says it.
  /// - A learned fact the new one contradicts is replaced, and so is a learned device-only
  ///   fact it extends; a shareable one is kept so it does not silently become device-only.
  /// - When the store is full the oldest learned fact is dropped; if every fact was typed, a
  ///   typed one replaces the oldest and a learned one is not stored.
  ///
  /// - Parameter learnedIDs: The stored facts the app learned; every other one was typed.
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
      // Only plurals and possessives are folded: cutting more would join different things,
      // such as "grandson" and "granddaughter".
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

  /// Words that make a fact a comparison, whose word order matters ("tea over coffee").
  private static let comparatives: Set<String> = ["over", "than", "instead", "rather"]

  /// Words that do not change what a fact says about the user, liking words among them.
  private static let fillers: Set<String> = [
    "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "for", "with", "who", "that",
    "which", "is", "are", "was", "has", "have", "had", "named", "name", "called", "very",
    "really", "also", "his", "her", "their", "my", "user", "does", "do", "likes", "like",
    "loves", "love", "enjoys", "enjoy", "prefers", "prefer", "it", "s",
  ]
}
