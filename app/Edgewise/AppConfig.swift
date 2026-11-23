import FirebaseRemoteConfig
import Foundation

/// Values that can be changed from the Firebase console without shipping an app update:
/// which cloud model to call, the drafting instructions, and how long a pause ends a turn.
/// The in-code defaults are used until a fetch succeeds, and whenever the device is offline.
final class AppConfig: @unchecked Sendable {
  static let shared = AppConfig()

  private enum Key {
    static let cloudModelName = "cloud_model_name"
    static let replyInstructions = "reply_instructions"
    static let endOfTurnPauseMs = "end_of_turn_pause_ms"
  }

  private let lock = NSLock()
  private var _cloudModelName = "gemini-3.5-flash-lite"
  private var _replyInstructions: String?
  private var _endOfTurnPauseMs = 900

  var cloudModelName: String { lock.withLock { _cloudModelName } }
  /// Nil means "use the instructions built into the app".
  var replyInstructions: String? { lock.withLock { _replyInstructions } }
  var endOfTurnPause: Duration { .milliseconds(lock.withLock { _endOfTurnPauseMs }) }

  func refresh() async {
    let remote = RemoteConfig.remoteConfig()
    let settings = RemoteConfigSettings()
    #if DEBUG
      settings.minimumFetchInterval = 0
    #else
      settings.minimumFetchInterval = 3600
    #endif
    remote.configSettings = settings
    do {
      _ = try await remote.fetchAndActivate()
    } catch {
      print("[AppConfig] fetch failed, keeping current values: \(error.localizedDescription)")
    }

    let model = remote.configValue(forKey: Key.cloudModelName).stringValue
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let instructions = remote.configValue(forKey: Key.replyInstructions).stringValue
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let pause = remote.configValue(forKey: Key.endOfTurnPauseMs).numberValue.intValue

    lock.withLock {
      if !model.isEmpty { _cloudModelName = model }
      _replyInstructions = instructions.isEmpty ? nil : instructions
      if (300 ... 3000).contains(pause) { _endOfTurnPauseMs = pause }
    }
    print("[AppConfig] cloud model: \(cloudModelName), end-of-turn pause: \(endOfTurnPause), custom instructions: \(replyInstructions != nil)")
  }
}
