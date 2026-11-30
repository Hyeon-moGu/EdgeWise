import FirebaseAppCheck
import FirebaseCore
import SwiftUI

@main
struct EdgewiseApp: App {
  @StateObject private var model = ConversationViewModel()

  init() {
    // App Check is enforced for Firebase AI Logic. Debug builds use the debug provider, whose
    // token (printed on first launch) must be registered in the Firebase console per device.
    // Release builds attest with App Attest.
    #if DEBUG
      AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
      Snapshot.listenForCaptureRequests()
      RemoteControl.listen()
      if Snapshot.requested != nil { Snapshot.logKeyboard() }
      // Scripted conversations skip the introduction.
      let arguments = ProcessInfo.processInfo.arguments
      if arguments.contains("-partnerscript") || arguments.contains("-live") {
        UserDefaults.standard.set(true, forKey: "hasOnboarded")
      }
    #else
      AppCheck.setAppCheckProviderFactory(AppAttestProviderFactory())
    #endif
    FirebaseApp.configure()
  }

  var body: some Scene {
    WindowGroup {
      ConversationView(model: model)
        .tint(Theme.tint(for: nil))
        .task {
          #if DEBUG
            Snapshot.applyAppearance()
            if let name = Snapshot.requested {
              model.loadSnapshot(name)
              // The sheets with a text field wait for the keyboard to finish rising.
              let raisesKeyboard = name == "type" || name == "theirwords"
              try? await Task.sleep(for: .milliseconds(raisesKeyboard ? 2800 : 1200))
              Snapshot.capture(named: name)
              return
            }
            let arguments = ProcessInfo.processInfo.arguments
            // A scripted run must not react to whoever sits in front of the camera, or a
            // nod could make the app speak.
            if arguments.contains("-evaluate") || arguments.contains("-selftest")
              || arguments.contains("-questionback") {
              model.access.setEnabled(false, remembered: false)
            }
            if arguments.contains("-evaluate") {
              await AppConfig.shared.refresh()
              let runs = arguments.firstIndex(of: "-runs")
                .flatMap { $0 + 1 < arguments.count ? Int(arguments[$0 + 1]) : nil } ?? 3
              await EvaluationRun.run(engine: model.engine, runs: runs)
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
              await model.runPartnerScript()
              return
            }
            if arguments.contains("-questionback") {
              await QuestionBackTrial.run(engine: model.engine)
              return
            }
            if arguments.contains("-live") {
              await model.engine.prepare()
              await AppConfig.shared.refresh()
              await model.startLiveTest()
              return
            }
          #endif
          // The on-device model loads first: it needs no network and is the slow part.
          // Instructions from Remote Config apply from the next request on.
          await model.engine.prepare()
          await AppConfig.shared.refresh()
        }
    }
  }
}

private final class AppAttestProviderFactory: NSObject, AppCheckProviderFactory {
  func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
    AppAttestProvider(app: app)
  }
}
