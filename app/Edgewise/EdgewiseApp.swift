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
      // The scripted conversation starts straight away, without the introduction.
      if ProcessInfo.processInfo.arguments.contains("-partnerscript") {
        UserDefaults.standard.set(true, forKey: "hasOnboarded")
      }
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
            if ProcessInfo.processInfo.arguments.contains("-partnerscript") {
              await model.engine.prepare()
              await AppConfig.shared.refresh()
              let arguments = ProcessInfo.processInfo.arguments
              await model.runPartnerScript(blinks: arguments.contains("-blinks"),
                                           gaze: arguments.contains("-gaze"),
                                           point: arguments.contains("-point"))
              return
            }
          #endif
          // Load the on-device model first: it needs no network, and it is the slow part.
          // Instructions from Remote Config apply from the next request on.
          await model.engine.prepare()
          await AppConfig.shared.refresh()
        }
    }
  }
}
