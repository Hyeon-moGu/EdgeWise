#if DEBUG
  import UIKit

  /// Saves PNGs of the window for design review in debug builds.
  ///
  /// Launching with `-snapshot <name>` shows a canned screen and saves it to the app's
  /// Documents folder, so the layout can be checked on a device without a simulator.
  enum Snapshot {
    static var requested: String? {
      let arguments = ProcessInfo.processInfo.arguments
      guard let index = arguments.firstIndex(of: "-snapshot"), index + 1 < arguments.count
      else { return nil }
      return arguments[index + 1]
    }

    /// `-appearance light` or `-appearance dark` overrides the device setting for the whole
    /// window from launch on; the remote `appearance` command changes it later.
    static var appearance: UIUserInterfaceStyle? = {
      let arguments = ProcessInfo.processInfo.arguments
      guard let index = arguments.firstIndex(of: "-appearance"), index + 1 < arguments.count
      else { return nil }
      return arguments[index + 1] == "light" ? .light : .dark
    }()

    @MainActor
    static func applyAppearance() {
      guard let appearance else { return }
      for window in windows { window.overrideUserInterfaceStyle = appearance }
    }

    @MainActor
    private static var windows: [UIWindow] {
      UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
    }

    /// Saves the screen as snapshot-live.png whenever a Mac posts a Darwin notification:
    /// `xcrun devicectl device notification post --device … --name com.edgewise.hm.capture`.
    static func listenForCaptureRequests() {
      CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(), nil,
        { _, _, _, _, _ in Task { @MainActor in Snapshot.capture(named: "live") } },
        "com.edgewise.hm.capture" as CFString, nil, .deliverImmediately)
    }

    /// Prints the keyboard's frame when it comes up, since captures leave the keyboard out.
    static func logKeyboard() {
      NotificationCenter.default.addObserver(
        forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main
      ) { note in
        let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        print("[Snapshot] keyboard up \(frame.map { "\($0)" } ?? "?")")
      }
    }

    @MainActor
    static var keyWindow: UIWindow? { windows.first(where: \.isKeyWindow) }

    @MainActor
    static func capture(named name: String) {
      guard let window = keyWindow else {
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

  /// Records the window as numbered JPEG frames for screen footage, since a screen recording
  /// started from the device itself needs someone to accept it.
  ///
  /// Frames go to Documents/rec-<name>/00001.jpg and on; times.txt gives each frame's time in
  /// seconds since the start, so a video can be put together at the pace things happened.
  @MainActor
  final class FrameRecorder {
    static private(set) var current: FrameRecorder?

    private let name: String
    private let folder: URL
    private let fps: Double
    private let scale: Double
    private let started: CFTimeInterval
    private let startStamp: String
    private var timer: Timer?
    private var times: [String] = []
    private var drawing: [CFTimeInterval] = []
    private var dropped = 0
    /// Frames drawn but not yet written; a backlog drops frames rather than memory.
    private var waiting = 0
    private let writer = DispatchQueue(label: "FrameRecorder", qos: .utility)

    static func start(named name: String, fps: Double, scale: Double) throws {
      if let current { throw RemoteControl.Failure("already recording \(current.name)") }
      let recorder = try FrameRecorder(name: name, fps: fps, scale: scale)
      current = recorder
      recorder.capture()
      let timer = Timer(timeInterval: 1 / fps, repeats: true) { _ in
        MainActor.assumeIsolated { FrameRecorder.current?.capture() }
      }
      RunLoop.main.add(timer, forMode: .common)
      recorder.timer = timer
      print("[Remote] record \(name) started at \(recorder.startStamp), \(fps) fps, "
        + "scale \(scale)")
    }

    private init(name: String, fps: Double, scale: Double) throws {
      self.name = name
      self.fps = fps
      self.scale = scale
      folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("rec-\(name)")
      try? FileManager.default.removeItem(at: folder)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      started = CACurrentMediaTime()
      // The clock the listener's lines are stamped with, to line up the sound.
      startStamp = PartnerListener.stamp()
    }

    private func capture() {
      guard let window = Snapshot.keyWindow else { return }
      let time = CACurrentMediaTime()
      guard waiting < 4 else {
        dropped += 1
        return
      }
      if let appearance = Snapshot.appearance, window.overrideUserInterfaceStyle != appearance {
        window.overrideUserInterfaceStyle = appearance
      }
      let format = UIGraphicsImageRendererFormat()
      format.scale = window.screen.scale * scale
      format.opaque = true
      let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
      }
      drawing.append(CACurrentMediaTime() - time)
      times.append(String(format: "%05d %.4f", times.count + 1, time - started))
      let url = folder.appendingPathComponent(String(format: "%05d.jpg", times.count))
      waiting += 1
      writer.async {
        try? image.jpegData(compressionQuality: 0.85)?.write(to: url)
        Task { @MainActor in self.waiting -= 1 }
      }
    }

    func stop() async {
      timer?.invalidate()
      timer = nil
      FrameRecorder.current = nil
      let elapsed = CACurrentMediaTime() - started
      await withCheckedContinuation { done in writer.async { done.resume() } }
      let header = "# started \(startStamp), \(fps) fps asked, scale \(scale)\n"
      try? (header + times.joined(separator: "\n") + "\n")
        .write(to: folder.appendingPathComponent("times.txt"), atomically: true,
               encoding: .utf8)
      let average = drawing.isEmpty ? 0 : drawing.reduce(0, +) / Double(drawing.count)
      print(String(format: "[Remote] record %@ stopped, %d frames, %.1f fps over %.1f s, "
          + "draw %.0f ms average, %.0f ms longest, %d dropped", name, times.count,
        Double(times.count) / max(elapsed, 0.001), elapsed, average * 1000,
        (drawing.max() ?? 0) * 1000, dropped))
    }
  }

  /// Lets a Mac do what a tap would, for test runs on a device nobody is holding.
  ///
  /// The Mac copies `command.txt` into the app's Documents folder and posts the Darwin
  /// notification `com.edgewise.hm.command`. Each line is one command, run in order:
  /// `wait <seconds>`, `appearance light|dark`, `capture <name>` (snapshot-<name>.png),
  /// `record start <name> [fps] [scale]` and `record stop` (see `FrameRecorder`), and the
  /// screen's own commands listed at `ConversationView.runRemote(_:)`.
  enum RemoteControl {
    struct Failure: Error, CustomStringConvertible {
      let description: String
      init(_ description: String) { self.description = description }
    }

    /// Runs one command line; set by the conversation screen when it appears.
    @MainActor static var handler: (@MainActor (String) async throws -> Void)?
    /// Opens Memory on its Activity tab the next time it is shown.
    @MainActor static var opensActivity = false
    /// Scrolls Memory to the newest fact the next time it is shown.
    @MainActor static var showsNewestFact = false
    /// Posted to switch an open Memory sheet to its Activity tab.
    static let showActivityTab = Notification.Name("EdgewiseShowActivityTab")
    @MainActor private static var running = false

    static func listen() {
      CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(), nil,
        { _, _, _, _, _ in Task { @MainActor in await RemoteControl.runFile() } },
        "com.edgewise.hm.command" as CFString, nil, .deliverImmediately)
    }

    @MainActor
    private static func runFile() async {
      guard !running else {
        print("[Remote] busy, command file left for later")
        return
      }
      let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("command.txt")
      guard let text = try? String(contentsOf: url, encoding: .utf8) else {
        print("[Remote] failed: no command.txt")
        return
      }
      try? FileManager.default.removeItem(at: url)
      running = true
      defer { running = false }
      let lines = text.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
      for line in lines {
        do {
          try await run(line)
          print("[Remote] done \(line)")
        } catch {
          print("[Remote] failed \(line): \(error)")
        }
      }
    }

    @MainActor
    private static func run(_ line: String) async throws {
      let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
      let argument = parts.count > 1 ? parts[1] : ""
      switch parts[0] {
      case "wait":
        guard let seconds = Double(argument) else { throw Failure("expected seconds") }
        try await Task.sleep(for: .seconds(seconds))
      case "appearance":
        guard argument == "light" || argument == "dark" else {
          throw Failure("expected light or dark")
        }
        Snapshot.appearance = argument == "light" ? .light : .dark
        Snapshot.applyAppearance()
      case "capture":
        guard !argument.isEmpty else { throw Failure("expected a name") }
        // A sheet or tile that just changed finishes its animation first.
        try await Task.sleep(for: .milliseconds(400))
        Snapshot.capture(named: argument)
      case "record":
        let words = argument.split(separator: " ").map(String.init)
        switch words.first {
        case "start":
          guard words.count >= 2 else { throw Failure("expected a name") }
          let fps = words.count > 2 ? Double(words[2]) : 12
          let scale = words.count > 3 ? Double(words[3]) : 1
          guard let fps, (1 ... 30).contains(fps), let scale, (0.25 ... 1).contains(scale)
          else { throw Failure("expected fps from 1 to 30 and scale from 0.25 to 1") }
          try FrameRecorder.start(named: words[1], fps: fps, scale: scale)
        case "stop":
          guard let recorder = FrameRecorder.current else { throw Failure("not recording") }
          await recorder.stop()
        default:
          throw Failure("expected start or stop")
        }
      default:
        guard let handler else { throw Failure("the conversation screen is not up") }
        try await handler(line)
      }
    }
  }
#endif
