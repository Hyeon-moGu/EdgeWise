import FirebaseAppCheck
import FirebaseCore
import SwiftUI

@main
struct EdgewiseApp: App {
  @StateObject private var model = ConversationViewModel()

  init() {
    // App Check is enforced for Firebase AI Logic. Debug builds use the debug provider; its
    // token (printed to the console on first launch) must be registered in the Firebase
    // console for each simulator or device.
    #if DEBUG
      AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
    #endif
    // Reads GoogleService-Info.plist from the app bundle.
    FirebaseApp.configure()
  }

  var body: some Scene {
    WindowGroup {
      ConversationView(model: model)
        .tint(Theme.tint(for: nil))
        .task {
          #if DEBUG
            if let name = Snapshot.requested {
              model.loadSnapshot(name)
              try? await Task.sleep(for: .milliseconds(1200))
              Snapshot.capture(named: name)
              return
            }
            if ProcessInfo.processInfo.arguments.contains("-selftest") {
              await AppConfig.shared.refresh()
              await model.runSelfTest()
              return
            }
          #endif
          // Start the conversation session first: on-device it needs no network, and it is
          // the slow part. If Remote Config then brings different instructions, start over.
          await model.engine.prepare()
          let before = AppConfig.shared.replyInstructions
          await AppConfig.shared.refresh()
          if AppConfig.shared.replyInstructions != before {
            await model.engine.resetConversation()
          }
        }
    }
  }
}
