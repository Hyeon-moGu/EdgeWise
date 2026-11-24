#if DEBUG
  import UIKit

  /// Design-review helper for debug builds: launching with `-snapshot <name>` shows a canned
  /// screen and saves a PNG of the window to the app's Documents folder, so the layout can be
  /// checked on a real device without a simulator.
  enum Snapshot {
    static var requested: String? {
      let arguments = ProcessInfo.processInfo.arguments
      guard let index = arguments.firstIndex(of: "-snapshot"), index + 1 < arguments.count
      else { return nil }
      return arguments[index + 1]
    }

    /// `-appearance light` or `-appearance dark` overrides the device setting for the capture.
    static var appearance: UIUserInterfaceStyle? {
      let arguments = ProcessInfo.processInfo.arguments
      guard let index = arguments.firstIndex(of: "-appearance"), index + 1 < arguments.count
      else { return nil }
      return arguments[index + 1] == "light" ? .light : .dark
    }

    /// Saves the live screen as snapshot-live.png whenever the Mac posts a Darwin
    /// notification, so a live test can be looked at from the Mac without touching the iPad:
    /// `xcrun devicectl device notification post --device … --name com.edgewise.hm.capture`.
    static func listenForCaptureRequests() {
      CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(), nil,
        { _, _, _, _, _ in Task { @MainActor in Snapshot.capture(named: "live") } },
        "com.edgewise.hm.capture" as CFString, nil, .deliverImmediately)
    }

    @MainActor
    static func capture(named name: String) {
      guard let window = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .flatMap(\.windows)
        .first(where: \.isKeyWindow) else {
        print("[Snapshot] no window to capture")
        return
      }
      if let appearance {
        window.overrideUserInterfaceStyle = appearance
        window.layoutIfNeeded()
      }
      let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
      let image = renderer.image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      }
      let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("snapshot-\(name).png")
      do {
        try image.pngData()?.write(to: url)
        print("[Snapshot] saved snapshot-\(name).png \(Int(window.bounds.width))x\(Int(window.bounds.height))")
      } catch {
        print("[Snapshot] could not save: \(error.localizedDescription)")
      }
    }
  }
#endif
