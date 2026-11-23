import Foundation

/// Facts about the user, kept in a file on this device. Nothing here is uploaded; whether a
/// fact may appear in a cloud prompt is decided per request from its tier.
@MainActor
final class MemoryStore: ObservableObject {
  @Published private(set) var facts: [MemoryFact] = []

  private let fileURL: URL
  private static let maximumFacts = 200

  init() {
    let directory = FileManager.default.urls(for: .applicationSupportDirectory,
                                             in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    fileURL = directory.appendingPathComponent("memory.json")
    if let data = try? Data(contentsOf: fileURL),
       let saved = try? JSONDecoder().decode([MemoryFact].self, from: data) {
      facts = saved
    }
  }

  // MARK: - Editing

  /// Adds a fact unless an equivalent one is already stored. Returns the stored fact if added.
  @discardableResult
  func add(_ text: String, tier: PrivacyTier) -> MemoryFact? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (4 ... 140).contains(trimmed.count) else { return nil }
    let key = Self.normalized(trimmed)
    guard !facts.contains(where: { Self.normalized($0.text) == key }) else { return nil }
    let fact = MemoryFact(text: trimmed, tier: tier)
    facts.append(fact)
    if facts.count > Self.maximumFacts {
      facts.removeFirst(facts.count - Self.maximumFacts)
    }
    save()
    return fact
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
    for (text, tier) in sample { add(text, tier: tier) }
  }

  // MARK: - Retrieval

  /// The few facts related to what was just said. The rules are in `FactRanker`, where they
  /// are tested; it runs entirely on the device.
  func relevant(to remark: String) -> [MemoryFact] {
    FactRanker.relevant(to: remark, in: facts)
  }

  private static func normalized(_ text: String) -> String {
    text.lowercased().filter { $0.isLetter || $0.isNumber }
  }

  private func save() {
    guard let data = try? JSONEncoder().encode(facts) else { return }
    try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
  }
}
