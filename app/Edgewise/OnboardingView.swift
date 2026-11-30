import SwiftUI

/// Shown the first time the app opens: what it does, what stays on the device, a few facts
/// about the user, and how they will choose replies. Every page has one large button.
struct OnboardingView: View {
  @ObservedObject var model: ConversationViewModel
  let onFinish: () -> Void

  @Environment(\.horizontalSizeClass) private var sizeClass
  @AppStorage(ConversationViewModel.learnKey) private var learns = true
  @State private var page: Int
  @State private var name = ""
  @State private var facts = ""
  /// Starts from the saved choice. Otherwise nodding is the default where the face can be
  /// tracked, and tapping still works with it.
  @State private var usesScanning: Bool

  private let pageCount = 4
  private var compact: Bool { sizeClass == .compact }

  init(model: ConversationViewModel, onFinish: @escaping () -> Void) {
    self.model = model
    self.onFinish = onFinish
    var initial = 0
    #if DEBUG
      // "-snapshot onboarding-2" opens the second page for design review.
      if let name = Snapshot.requested, name.hasPrefix("onboarding-"),
         let number = Int(name.dropFirst("onboarding-".count)) {
        initial = min(max(number - 1, 0), 3)
      }
    #endif
    _page = State(initialValue: initial)
    _usesScanning = State(initialValue: model.access.hasSavedChoice
      ? model.access.isEnabled : FaceSwitch.isSupported)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        ProgressDots(count: pageCount, index: page)
        Spacer()
        if page < pageCount - 1 {
          Button("Skip") { finish() }
            .font(.headline)
            .buttonStyle(.bordered)
            .tint(.secondary)
        }
      }

      Spacer(minLength: 16)

      Group {
        switch page {
        case 0: welcome
        case 1: privacy
        case 2: aboutYou
        default: choosing
        }
      }
      .frame(maxWidth: 760)
      .transition(.opacity)

      Spacer(minLength: 16)

      HStack(spacing: 14) {
        if page > 0 {
          Button {
            withAnimation { page -= 1 }
          } label: {
            Text("Back")
              .font(.title3.weight(.semibold))
              .frame(minWidth: 110, minHeight: 64)
          }
          .buttonStyle(.bordered)
          .tint(Theme.tint(for: nil))
        }
        Button {
          advance()
        } label: {
          Text(page == pageCount - 1 ? "Start talking" : "Continue")
            .font(.title3.weight(.bold))
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.tint(for: nil))
      }
      .frame(maxWidth: 760)
    }
    .padding(compact ? 20 : 40)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.background.ignoresSafeArea())
    .fontDesign(.rounded)
  }

  // MARK: - Pages

  private var welcome: some View {
    VStack(alignment: .leading, spacing: compact ? 20 : 28) {
      HStack(spacing: 18) {
        WaveMark()
          .frame(width: compact ? 72 : 96, height: compact ? 72 : 96)
        VStack(alignment: .leading, spacing: 4) {
          Text("Edgewise")
            .scaledFont(compact ? 34 : 46, weight: .heavy)
          Text("Get a word in.")
            .scaledFont(compact ? 20 : 26, weight: .semibold)
            .foregroundStyle(.secondary)
        }
      }
      Text("If you cannot speak, a conversation moves on before you can type a reply. Edgewise helps you keep up.")
        .scaledFont(compact ? 18 : 22)
        .fixedSize(horizontal: false, vertical: true)
      VStack(alignment: .leading, spacing: 16) {
        StepRow(symbol: "ear.fill", tint: Theme.tint(for: .ask),
                title: "It listens", detail: "to the person you are talking with.")
        StepRow(symbol: "square.grid.2x2.fill", tint: Theme.tint(for: .yes),
                title: "It offers four replies", detail: "that fit what they just said.")
        StepRow(symbol: "speaker.wave.2.fill", tint: Theme.tint(for: .neither),
                title: "You pick one", detail: "and it is spoken aloud for you.")
      }
    }
  }

  private var privacy: some View {
    VStack(alignment: .leading, spacing: compact ? 18 : 26) {
      PageTitle(title: "On this device first",
                subtitle: "The conversation goes to the cloud only when the on-device model cannot draft a reply or when you ask for one of the things below. Each set of replies says where it was written, and you can turn the cloud off.",
                compact: compact)
      VStack(alignment: .leading, spacing: 16) {
        StepRow(symbol: "lock.shield.fill", tint: Theme.tint(for: .yes),
                title: "On this device",
                detail: model.engine.onDeviceAvailable
                  ? "Listening, drafting replies and remembering facts. These need no internet."
                  : "Listening, and everything Edgewise remembers about you.")
        StepRow(symbol: "cloud.fill", tint: Theme.tint(for: .ask),
                title: "In the cloud, only when needed",
                detail: "Used to describe a photo you take, to draft again when you ask for different replies or type a word to build on, and when the on-device model cannot draft. The last few lines of the conversation are sent. Facts kept on this device, and replies drafted from them, are never sent.")
        StepRow(symbol: "list.bullet.rectangle.fill", tint: Theme.tint(for: .neither),
                title: "See for yourself",
                detail: "Memory shows every fact kept about you. Its Activity tab shows where each set of replies was written and has the switch that turns the cloud off.")
      }
      Label(model.engine.onDeviceAvailable
        ? "This device has an on-device model."
        : "This device has no on-device model, so replies will come from the cloud model.",
        systemImage: model.engine.onDeviceAvailable ? "checkmark.seal.fill" : "info.circle.fill")
        .font(.headline)
        .foregroundStyle(model.engine.onDeviceAvailable
          ? Theme.tint(for: .yes) : Theme.tint(for: .ask))
    }
  }

  private var aboutYou: some View {
    VStack(alignment: .leading, spacing: compact ? 14 : 20) {
      PageTitle(title: "A few things about you",
                subtitle: "Replies sound more like you when Edgewise knows a little about you. What you enter stays on this device unless you let it go to the cloud.",
                compact: compact)
      TextField("Your first name", text: $name)
        .font(.title3)
        .textFieldStyle(.roundedBorder)
        .textContentType(.givenName)
      TextField("People, likes, routines. One per line.", text: $facts, axis: .vertical)
        .font(.title3)
        .lineLimit(4 ... 7)
        .textFieldStyle(.roundedBorder)
      if model.engine.onDeviceAvailable {
        Toggle("Learn more from my conversations", isOn: $learns)
          .font(.headline)
      }
      Button {
        model.memory.loadSampleProfile()
        withAnimation { page += 1 }
      } label: {
        Label("Just trying it: use a sample profile", systemImage: "person.crop.circle.badge.questionmark")
          .font(.headline)
          .frame(minHeight: 44)
      }
      .buttonStyle(.bordered)
      .tint(.secondary)
    }
  }

  private var choosing: some View {
    VStack(alignment: .leading, spacing: compact ? 14 : 20) {
      PageTitle(title: "How will you choose replies?",
                subtitle: "You can change this at any time under Access.",
                compact: compact)
      ChoiceCard(selected: usesScanning,
                 symbol: FaceSwitch.isSupported ? "face.smiling" : "hand.point.up.left.fill",
                 title: FaceSwitch.isSupported ? "Nod or tap" : "Scanning",
                 detail: FaceSwitch.isSupported
                   ? "Nod for yes, shake for no, or just tap a reply."
                   : "Replies are highlighted one at a time. Tap anywhere to choose the highlighted one.") {
        usesScanning = true
      }
      ChoiceCard(selected: !usesScanning, symbol: "hand.tap.fill",
                 title: "Tap only",
                 detail: "Tap a reply to say it. Nods and shakes are ignored.") {
        usesScanning = false
      }
      if usesScanning, FaceSwitch.isSupported {
        Text("This uses the front camera. The image stays on this device and is never saved.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  // MARK: - Flow

  private func advance() {
    if page == 2 { saveProfile() }
    if page < pageCount - 1 {
      withAnimation { page += 1 }
    } else {
      finish()
    }
  }

  /// Facts typed here start as device only; the user can open them up in Memory.
  private func saveProfile() {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedName.isEmpty {
      model.memory.add("Name is \(trimmedName).", tier: .deviceOnly, learned: false)
    }
    for line in facts.components(separatedBy: .newlines) {
      model.memory.add(line, tier: .deviceOnly, learned: false)
    }
    name = ""
    facts = ""
  }

  private func finish() {
    if page == 2 { saveProfile() }
    // A saved Scanning choice is kept; turning hands-free on here starts with nodding.
    if usesScanning, !model.access.isEnabled {
      model.access.setMethod(FaceSwitch.isSupported ? .nodShake : .tapScan)
    }
    model.access.setEnabled(usesScanning)
    onFinish()
  }
}

// MARK: - Pieces

/// The app's mark: one line that reads as a W and as a sound wave.
struct WaveMark: View {
  var body: some View {
    GeometryReader { proxy in
      let side = min(proxy.size.width, proxy.size.height)
      ZStack {
        RoundedRectangle(cornerRadius: side * 0.224)
          .fill(LinearGradient(
            colors: [Color(red: 0.40, green: 0.44, blue: 0.96),
                     Color(red: 0.21, green: 0.18, blue: 0.64)],
            startPoint: .topLeading, endPoint: .bottomTrailing
          ))
        Path { path in
          // The same curve as the app icon, in a 1024-unit square.
          let unit = side / 1024
          var x: CGFloat = 238
          var started = false
          while x <= 786 {
            let y = 515 - 185 * cos(2 * .pi * (x - 212) / 300)
            let point = CGPoint(x: x * unit, y: y * unit)
            if started { path.addLine(to: point) } else { path.move(to: point) }
            started = true
            x += 4
          }
        }
        .stroke(.white, style: StrokeStyle(lineWidth: side * 98 / 1024, lineCap: .round,
                                           lineJoin: .round))
      }
      .frame(width: side, height: side)
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityHidden(true)
  }
}

private struct ProgressDots: View {
  let count: Int
  let index: Int

  var body: some View {
    HStack(spacing: 8) {
      ForEach(0 ..< count, id: \.self) { item in
        Capsule()
          .fill(item == index ? Theme.tint(for: nil) : Color(.tertiaryLabel))
          .frame(width: item == index ? 28 : 10, height: 10)
      }
    }
    .animation(.easeOut(duration: 0.2), value: index)
    .accessibilityLabel("Step \(index + 1) of \(count)")
  }
}

private struct PageTitle: View {
  let title: String
  let subtitle: String
  let compact: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .scaledFont(compact ? 28 : 38, weight: .heavy)
        .fixedSize(horizontal: false, vertical: true)
      Text(subtitle)
        .scaledFont(compact ? 17 : 20)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct StepRow: View {
  let symbol: String
  let tint: Color
  let title: String
  let detail: String

  var body: some View {
    HStack(alignment: .top, spacing: 16) {
      Image(systemName: symbol)
        .font(.title2.weight(.semibold))
        .foregroundStyle(tint)
        .frame(width: 52, height: 52)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.title3.weight(.bold))
        Text(detail)
          .font(.body)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

private struct ChoiceCard: View {
  let selected: Bool
  let symbol: String
  let title: String
  let detail: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(alignment: .top, spacing: 16) {
        Image(systemName: symbol)
          .font(.title.weight(.semibold))
          .foregroundStyle(Theme.tint(for: nil))
          .frame(width: 56, height: 56)
        VStack(alignment: .leading, spacing: 4) {
          Text(title)
            .font(.title3.weight(.bold))
            .foregroundStyle(.primary)
          Text(detail)
            .font(.body)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 8)
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
          .font(.title)
          .foregroundStyle(selected ? Theme.tint(for: nil) : Color(.tertiaryLabel))
      }
      .padding(18)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Theme.card, in: RoundedRectangle(cornerRadius: 22))
      .overlay {
        RoundedRectangle(cornerRadius: 22)
          .strokeBorder(selected ? Theme.tint(for: nil) : Color.clear, lineWidth: 3)
      }
      .contentShape(RoundedRectangle(cornerRadius: 22))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
