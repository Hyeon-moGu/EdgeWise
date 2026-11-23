import Foundation

/// What the user has said in reply to what, kept on this device. It is never put in a prompt
/// or sent anywhere: a remembered reply is shown directly as a tile.
@MainActor
final class ChoiceStore: ObservableObject {
  @Published private(set) var choices: [PastChoice] = []

  private let fileURL: URL

  init() {
    let directory = FileManager.default.urls(for: .applicationSupportDirectory,
                                             in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    fileURL = directory.appendingPathComponent("choices.json")
    if let data = try? Data(contentsOf: fileURL),
       let saved = try? JSONDecoder().decode([PastChoice].self, from: data) {
      choices = saved
    }
  }

  /// Newest first, for the Memory screen.
  var recent: [PastChoice] {
    choices.sorted { $0.lastUsed > $1.lastUsed }
  }

  func recall(for remark: String) -> PastChoice? {
    ChoiceRecall.recall(for: remark, in: choices)
  }

  func record(remark: String, reply: String, slot: Int?) {
    choices = ChoiceRecall.recording(choices, remark: remark, reply: reply, slot: slot)
    save()
  }

  func remove(_ choice: PastChoice) {
    choices.removeAll { $0.id == choice.id }
    save()
  }

  func clear() {
    choices = []
    save()
  }

  private func save() {
    guard let data = try? JSONEncoder().encode(choices) else { return }
    try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
  }
}
