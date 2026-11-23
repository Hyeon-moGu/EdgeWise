import Foundation

/// Phrases the user wants one tap away. They are spoken as stored, with no model involved, so
/// they work with no network, no on-device model, and can never be refused or reworded.
@MainActor
final class PhraseStore: ObservableObject {
  @Published private(set) var phrases: [String] = []

  private let fileURL: URL

  static let defaults = [
    "Yes.",
    "No.",
    "Thank you.",
    "Please give me a moment.",
    "Can you say that again?",
    "I'm okay.",
    "I'm tired.",
    "I'm in pain.",
    "I'm thirsty.",
    "I need the bathroom.",
    "Not right now.",
    "I love you.",
  ]

  /// Spoken by the Help button.
  static let helpPhrase = "I need help. Please come here."

  init() {
    let directory = FileManager.default.urls(for: .applicationSupportDirectory,
                                             in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    fileURL = directory.appendingPathComponent("phrases.json")
    if let data = try? Data(contentsOf: fileURL),
       let saved = try? JSONDecoder().decode([String].self, from: data) {
      phrases = saved
    } else {
      phrases = Self.defaults
    }
  }

  func contains(_ text: String) -> Bool {
    let key = Self.key(text)
    return phrases.contains { Self.key($0) == key }
  }

  /// Adds the phrase to the front, where the newest saves are quickest to reach.
  func add(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !contains(trimmed) else { return }
    phrases.insert(trimmed, at: 0)
    save()
  }

  func remove(_ text: String) {
    let key = Self.key(text)
    phrases.removeAll { Self.key($0) == key }
    save()
  }

  func remove(at offsets: IndexSet) {
    for index in offsets.sorted(by: >) { phrases.remove(at: index) }
    save()
  }

  private static func key(_ text: String) -> String {
    text.lowercased().filter { $0.isLetter || $0.isNumber }
  }

  private func save() {
    guard let data = try? JSONEncoder().encode(phrases) else { return }
    try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
  }
}
