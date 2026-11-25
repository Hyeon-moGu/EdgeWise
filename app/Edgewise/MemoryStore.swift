import Foundation

/// Facts about the user, kept in a file on this device. Nothing here is uploaded; whether a
/// fact may appear in a cloud prompt is decided per request from its tier.
@MainActor
final class MemoryStore: ObservableObject {
  @Published private(set) var facts: [MemoryFact] = []

  /// The facts the app learned from conversations; every other fact was typed by the user.
  /// Only learned facts give way to newer ones or are dropped when the store is full (see
  /// `MemoryHygiene`). Kept in a file of its own; without it every fact counts as typed.
  private var learned: Set<UUID> = []

  private let fileURL: URL
  private let learnedURL: URL
  private static let maximumFacts = 200

  init() {
    let directory = LocalFiles.directory
    fileURL = directory.appendingPathComponent("memory.json")
    learnedURL = directory.appendingPathComponent("memory-learned.json")
    if let data = try? Data(contentsOf: fileURL),
       let saved = try? JSONDecoder().decode([MemoryFact].self, from: data) {
      facts = saved
    }
    if let data = try? Data(contentsOf: learnedURL),
       let saved = try? JSONDecoder().decode([UUID].self, from: data) {
      learned = Set(saved)
    }
  }

  // MARK: - Editing

  /// Adds a fact unless a stored one already says it or it would displace something the user
  /// typed. The rules are in `MemoryHygiene`.
  ///
  /// - Parameter isLearned: False for a fact the user typed; such a fact is never removed to
  ///   make room for a learned one.
  /// - Returns: The stored fact, or nil if nothing was added.
  @discardableResult
  func add(_ text: String, tier: PrivacyTier, learned isLearned: Bool = true) -> MemoryFact? {
    let outcome = MemoryHygiene.adding(text, tier: tier, learned: isLearned, to: facts,
                                       learnedIDs: learned, limit: Self.maximumFacts)
    guard let stored = outcome.stored else { return nil }
    facts = outcome.facts
    if isLearned { learned.insert(stored.id) }
    save()
    return stored
  }

  func remove(_ fact: MemoryFact) {
    facts.removeAll { $0.id == fact.id }
    save()
  }

  func remove(at offsets: IndexSet) {
    for index in offsets.sorted(by: >) { facts.remove(at: index) }
    save()
  }

  func toggleTier(of fact: MemoryFact) {
    guard let index = facts.firstIndex(where: { $0.id == fact.id }) else { return }
    facts[index].tier = facts[index].tier == .deviceOnly ? .shareable : .deviceOnly
    save()
  }

  func loadSampleProfile() {
    let sample: [(String, PrivacyTier)] = [
      ("Name is Sam, a retired high school history teacher.", .shareable),
      ("Has a daughter named Emily who visits on Sundays.", .shareable),
      ("Loves the Seattle Mariners and watches every game.", .shareable),
      ("Prefers tea over coffee.", .shareable),
      ("Was diagnosed with ALS two years ago.", .deviceOnly),
      ("Takes riluzole twice a day.", .deviceOnly),
      ("Gets tired in the late afternoon.", .deviceOnly),
    ]
    for (text, tier) in sample { add(text, tier: tier, learned: false) }
  }

  // MARK: - Retrieval

  /// True for a fact the app learned from a conversation, false for one the user typed.
  func isLearned(_ fact: MemoryFact) -> Bool {
    learned.contains(fact.id)
  }

  /// Returns the few facts related to what was just said, ranked on the device by
  /// `FactRanker`.
  func relevant(to remark: String) -> [MemoryFact] {
    FactRanker.relevant(to: remark, in: facts)
  }

  private func save() {
    learned.formIntersection(facts.map(\.id))
    guard let data = try? JSONEncoder().encode(facts),
          let learnedData = try? JSONEncoder().encode(Array(learned)) else { return }
    try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    try? learnedData.write(to: learnedURL, options: [.atomic, .completeFileProtection])
  }
}
