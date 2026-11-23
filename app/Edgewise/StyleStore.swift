import Foundation

/// Sentences the user typed themselves, kept on this device so replies can be drafted in
/// their way of talking. Replies picked from suggestions are not kept here: they are the
/// model's wording, not the user's.
@MainActor
final class StyleStore: ObservableObject {
  @Published private(set) var samples: [String] = []

  private let fileURL: URL
  private static let maximumSamples = 40

  init() {
    let directory = FileManager.default.urls(for: .applicationSupportDirectory,
                                             in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    fileURL = directory.appendingPathComponent("style.json")
    if let data = try? Data(contentsOf: fileURL),
       let saved = try? JSONDecoder().decode([String].self, from: data) {
      samples = saved
    }
  }

  /// A description of habits only (length, contractions, politeness); safe for either model.
  var summary: String? { StyleProfile.describe(samples) }

  /// A few of the user's own sentences; only ever given to the on-device model.
  var examples: [String] { StyleProfile.examples(from: samples) }

  func add(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    samples.append(trimmed)
    if samples.count > Self.maximumSamples {
      samples.removeFirst(samples.count - Self.maximumSamples)
    }
    save()
  }

  func clear() {
    samples = []
    save()
  }

  private func save() {
    guard let data = try? JSONEncoder().encode(samples) else { return }
    try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
  }
}
