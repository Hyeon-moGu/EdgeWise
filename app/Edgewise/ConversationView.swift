import SwiftUI

/// The whole conversation on one screen, built for eye gaze with Dwell Control: few targets,
/// all large, nothing scrolls. What the four reply tiles hold follows the kind of remark being
/// answered; the third is always a question back and the fourth is always the way out, so the
/// user can learn where to look instead of reading every tile.
struct ConversationView: View {
  @ObservedObject var model: ConversationViewModel
  @Environment(\.horizontalSizeClass) private var sizeClass

  @State private var sheet: Sheet?
  @State private var showCamera = false
  @State private var showPhotoNotice = false
  /// True while the tiles offer "more of one kind" instead of replies.
  @State private var choosingMore = false
  /// The page of saved phrases on screen, or nil when the board is closed.
  @State private var phrasePage: Int?
  @AppStorage("acknowledgedPhotoCloud") private var acknowledgedPhotoCloud = false
  /// False until the introduction has been finished once; Access can set it back.
  @AppStorage("hasOnboarded") private var hasOnboarded = false
  @State private var showOnboarding = false
  /// The user's "Use the cloud model" switch, set in Memory > Activity.
  @AppStorage(ReplyEngine.cloudKey) private var cloudAllowed = true
  @State private var confirmingStartOver = false

  private enum Sheet: String, Identifiable {
    case memory, access, typeToSpeak, partnerWords
    var id: String { rawValue }
  }

  /// iPhone-width layout: same controls, action rail moves to the bottom.
  private var compact: Bool { sizeClass == .compact }

  // The body is built in three layers (layout, scanning, presentations). As one chain of
  // modifiers it was more than the Swift type checker would resolve.
  var body: some View {
    presented
  }

  private var layout: some View {
    Group {
      if compact {
        VStack(spacing: 12) {
          topBar
          conversationCard
          tiles
          actionBar
        }
      } else {
        HStack(spacing: 20) {
          VStack(spacing: 16) {
            topBar
            conversationCard
            tiles
          }
          actionRail
        }
      }
    }
    .padding(compact ? 14 : 24)
    .background(Theme.background.ignoresSafeArea())
    .fontDesign(.rounded)
    .animation(.snappy(duration: 0.22), value: model.replies)
    .animation(.snappy(duration: 0.22), value: model.isThinking)
    .animation(.snappy(duration: 0.22), value: choosingMore)
    .animation(.snappy(duration: 0.22), value: phrasePage)
  }

  /// True while a sheet, the camera or the introduction covers the conversation.
  private var isCovered: Bool {
    sheet != nil || showCamera || showPhotoNotice || showOnboarding || confirmingStartOver
  }

  /// Scanning: keep the list of selectable things current, run the one that is chosen, and
  /// stop moving the highlight while something covers the screen.
  private var scanned: some View {
    layout
      .onChange(of: model.replies) { choosingMore = false }
      .onAppear(perform: prepare)
      .onChange(of: scanKey) { _, _ in syncScanTargets() }
      .onChange(of: isCovered) { _, covered in model.access.setPaused(covered) }
      .onReceive(model.access.selections) { id in
        scanTargets.first { $0.id == id }?.run()
      }
      .overlay { tapSwitch }
  }

  /// With "Tap anywhere", the whole screen is one switch: where the touch lands does not
  /// matter, only when.
  @ViewBuilder
  private var tapSwitch: some View {
    if model.access.tapSelects {
      Color.clear
        .contentShape(Rectangle())
        .onTapGesture { model.access.select() }
        .ignoresSafeArea()
        .accessibilityLabel("Select the highlighted item")
    }
  }

  private var presented: some View {
    scanned
      .onChange(of: hasOnboarded) { _, done in
        if !done { showOnboarding = true }
      }
      .fullScreenCover(isPresented: $showOnboarding) {
        OnboardingView(model: model) {
          hasOnboarded = true
          showOnboarding = false
        }
      }
      .sheet(item: $sheet) { sheet in sheetContent(sheet) }
      .fullScreenCover(isPresented: $showCamera) {
        CameraPicker { image in model.lookAt(image) }
          .ignoresSafeArea()
      }
      .alert("Photos use the cloud", isPresented: $showPhotoNotice) {
        Button("Continue") {
          acknowledgedPhotoCloud = true
          showCamera = true
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("The on-device model cannot see images, so the photo is sent to Google's Gemini model to be described, together with the last few lines of the conversation. Nothing from your memory is sent with it, and the photo is not saved.")
      }
      .alert("Start a new conversation?", isPresented: $confirmingStartOver) {
        Button("Start over", role: .destructive) { model.startOver() }
        Button("Keep going", role: .cancel) {}
      } message: {
        Text("The conversation so far is cleared. What Edgewise remembers about you is kept.")
      }
  }

  @ViewBuilder
  private func sheetContent(_ sheet: Sheet) -> some View {
    switch sheet {
    case .memory:
      MemoryView(store: model.memory, phrases: model.phrases, style: model.style,
                 choices: model.choices, activity: model.activity,
                 onDeviceAvailable: model.engine.onDeviceAvailable,
                 onForgetStyle: { model.forgetStyle() },
                 onForgetChoices: { model.forgetChoices() },
                 onCloudSettingChanged: { Task { await model.engine.prepare() } })
    case .access:
      AccessView(access: model.access, faceSwitch: model.access.faceSwitch,
                 speaker: model.speaker)
    case .typeToSpeak:
      TypeToSpeakView(suggestions: model.replies.map(\.text),
                      onSpeak: { text in model.speakTyped(text) },
                      onExpand: { text in model.expand(text) })
    case .partnerWords:
      PartnerWordsView { text in model.partnerSaid(text) }
    }
  }

  private func prepare() {
    #if DEBUG
      if let name = Snapshot.requested {
        // Design-review screens show the app as it is in use, not the introduction.
        if name == "phrases" { phrasePage = 0 }
        if name == "more" { choosingMore = true }
        if name == "memory" || name == "activity" { sheet = .memory }
        if name == "access" { sheet = .access }
        if name.hasPrefix("onboarding-") { showOnboarding = true }
      } else if !hasOnboarded {
        showOnboarding = true
      }
    #else
      if !hasOnboarded { showOnboarding = true }
    #endif
    syncScanTargets()
    // A communication aid must not go dark mid-conversation: with gaze or a face gesture
    // nobody touches the screen, so the system would dim and lock it.
    UIApplication.shared.isIdleTimerDisabled = true
  }

  // MARK: - Top bar

  private var topBar: some View {
    HStack(spacing: 12) {
      Text("Edgewise")
        .font(.title3.weight(.heavy))
      RoutePill(source: model.source, seconds: model.seconds,
                withheldFacts: model.withheldFacts,
                onDeviceAvailable: model.engine.onDeviceAvailable,
                cloudAllowed: cloudAllowed,
                refreshing: model.isThinking && model.keepsTilesWhileThinking,
                compact: compact)
      if model.access.isEnabled, !compact {
        StatusChip(text: faceNotice ?? accessHint,
                   symbol: faceNotice == nil ? "dot.viewfinder" : "exclamationmark.triangle.fill",
                   tint: faceNotice == nil ? Theme.scan : .orange)
      }
      Spacer(minLength: 8)
      Button {
        sheet = .access
      } label: {
        if compact {
          Image(systemName: "accessibility")
            .frame(minWidth: 28, minHeight: 28)
        } else {
          Label("Access", systemImage: "accessibility")
            .frame(minHeight: 28)
        }
      }
      .font(.subheadline.weight(.semibold))
      .buttonStyle(.bordered)
      .tint(Theme.tint(for: nil))
      .accessibilityLabel("Access settings")
      .modifier(ScanFocus(focused: model.access.focusID == "bar-access", radius: 18))
      Button {
        sheet = .memory
      } label: {
        if compact {
          Image(systemName: "brain")
            .frame(minWidth: 28, minHeight: 28)
        } else {
          Label("Memory", systemImage: "brain")
            .frame(minHeight: 28)
        }
      }
      .font(.subheadline.weight(.semibold))
      .buttonStyle(.bordered)
      .tint(Theme.tint(for: nil))
      .accessibilityLabel("Memory")
      Button {
        // With gaze this small button is easy to trigger by accident, and it throws the
        // conversation away: ask first when there is something to lose.
        if model.turns.isEmpty { model.startOver() } else { confirmingStartOver = true }
      } label: {
        if compact {
          Image(systemName: "arrow.counterclockwise")
            .frame(minWidth: 28, minHeight: 28)
        } else {
          Label("New conversation", systemImage: "arrow.counterclockwise")
            .frame(minHeight: 28)
        }
      }
      .font(.subheadline.weight(.semibold))
      .buttonStyle(.bordered)
      .tint(Theme.tint(for: nil))
      .accessibilityLabel("New conversation")
    }
  }

  // MARK: - Conversation

  private var isLive: Bool { model.liveText != nil }

  private var contextTitle: String {
    if isLive { return "They're saying" }
    switch model.lastContext?.speaker {
    case .partner: return "They said"
    case .scene: return "Looking at"
    default: return model.listener.state == .listening ? "Listening" : "Ready"
    }
  }

  private var contextSymbol: String {
    if isLive { return "waveform" }
    switch model.lastContext?.speaker {
    case .partner: return "person.wave.2.fill"
    case .scene: return "camera.fill"
    default: return model.listener.state == .listening ? "ear.fill" : "bubble.left.and.bubble.right.fill"
    }
  }

  private var contextText: String {
    model.liveText ?? model.lastContext?.text
      ?? "Pick a starter, or tap Listen and let them talk."
  }

  private var listenerMessage: String? {
    switch model.listener.state {
    case let .preparing(message), let .failed(message): return message
    case .off, .listening: return nil
    }
  }

  private var conversationCard: some View {
    VStack(alignment: .leading, spacing: compact ? 8 : 12) {
      HStack(spacing: 8) {
        Label(contextTitle, systemImage: contextSymbol)
          .font(.subheadline.weight(.bold))
          .foregroundStyle(isLive ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
          .symbolEffect(.variableColor.iterative, isActive: isLive)
        Spacer(minLength: 8)
        // For the partner or a caregiver; not part of the gaze flow.
        Button {
          sheet = .partnerWords
        } label: {
          Label(compact ? "Type" : "Enter their words", systemImage: "keyboard")
            .font(.footnote.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(.secondary)
      }

      Text(contextText)
        .font(.system(size: compact ? 22 : 32, weight: .semibold))
        .foregroundStyle(isLive || model.lastContext == nil
          ? HierarchicalShapeStyle.secondary : .primary)
        .lineLimit(3)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)

      if let spoken = model.lastSpokenText {
        HStack(spacing: 10) {
          Image(systemName: "speaker.wave.2.fill")
            .symbolEffect(.variableColor.iterative, isActive: model.speaker.isSpeaking)
          Text(spoken)
            .lineLimit(2)
          Button {
            model.saveLastSpoken()
          } label: {
            Image(systemName: model.lastSpokenIsSaved ? "star.fill" : "star")
              .frame(minWidth: 36, minHeight: 32)
          }
          .buttonStyle(.plain)
          .disabled(model.lastSpokenIsSaved)
          .accessibilityLabel(model.lastSpokenIsSaved ? "Saved to phrases" : "Save to phrases")
        }
        .font(.system(size: compact ? 17 : 22, weight: .semibold))
        .foregroundStyle(Theme.tint(for: nil))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.tint(for: nil).opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
      }

      if model.preparedEarly || model.justLearned != nil || listenerMessage != nil
        || model.notice != nil || model.hint != nil {
        HStack(spacing: 8) {
          if let hint = model.hint {
            HintChip(hint: hint) { model.clearHint() }
          }
          if model.preparedEarly, !model.replies.isEmpty {
            StatusChip(text: "Ready before they finished", symbol: "bolt.fill", tint: .orange)
          }
          if let learned = model.justLearned {
            StatusChip(text: "Remembered: \(learned)", symbol: "brain", tint: .secondary)
              .transition(.opacity)
          }
          if let message = listenerMessage {
            StatusChip(text: message, symbol: "ear", tint: .secondary)
          }
          if let notice = model.notice {
            StatusChip(text: notice, symbol: "exclamationmark.triangle.fill", tint: .orange)
          }
        }
      }
    }
    .padding(compact ? 14 : 20)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.card, in: RoundedRectangle(cornerRadius: 24))
  }

  // MARK: - Reply tiles

  private static let moreOrder: [Direction] = [.yes, .no, .askBack, .somethingElse]

  private enum Slot {
    case reply(Reply)
    case more(Direction)
    case thinking(SlotRole?)
    case empty
  }

  /// Four slots, top-left to bottom-right. Replies that name a slot go there; the role of
  /// each slot depends on what the other person said (see `RemarkKind`).
  private var slots: [Slot] {
    if choosingMore {
      return Self.moreOrder.map { .more($0) }
    }
    let replies = model.replies
    let thinking = model.isThinking && !model.keepsTilesWhileThinking
    let placed = replies.contains { $0.slot != nil }
    return (0 ..< 4).map { index in
      let reply = placed ? replies.first { $0.slot == index }
        : (index < replies.count ? replies[index] : nil)
      if let reply { return .reply(reply) }
      // Tiles fill in one by one as the model writes them; the rest show progress.
      if thinking {
        return .thinking(index < model.pendingRoles.count ? model.pendingRoles[index] : nil)
      }
      return .empty
    }
  }

  /// Nothing to offer yet: the user has just spoken and the other person has not answered.
  private var waitingForThem: Bool {
    model.replies.isEmpty && !model.isThinking && !choosingMore
  }

  @ViewBuilder
  private var tiles: some View {
    if let page = phrasePage {
      phraseBoard(page: page)
    } else if waitingForThem {
      // One quiet panel instead of four empty tiles, so there is nothing to mis-select.
      TileSurface(tint: .secondary, strength: 0.05)
        .overlay { idleMessage }
        .frame(maxHeight: .infinity)
    } else {
      let current = slots
      let gap: CGFloat = compact ? 10 : 16
      Grid(horizontalSpacing: gap, verticalSpacing: gap) {
        ForEach(0 ..< 2, id: \.self) { row in
          GridRow {
            ForEach(0 ..< 2, id: \.self) { column in
              tile(for: current[row * 2 + column], index: row * 2 + column)
            }
          }
        }
      }
      .frame(maxHeight: .infinity)
    }
  }

  @ViewBuilder
  private func tile(for slot: Slot, index: Int) -> some View {
    let id = tileID(index, slot)
    let focused = model.access.focusID == id
    let pending = model.access.pendingID == id
    switch slot {
    case let .reply(reply):
      ReplyTile(reply: reply, compact: compact, signal: signalName(for: reply)) {
        model.choose(reply)
      }
      .modifier(ScanFocus(focused: focused, pending: pending, radius: Theme.tileRadius))
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    case let .more(intent):
      MoreTile(intent: intent, compact: compact) {
        choosingMore = false
        model.steer(intent)
      }
      .modifier(ScanFocus(focused: focused, pending: pending, radius: Theme.tileRadius))
    case let .thinking(role):
      TileSurface(tint: Theme.tint(for: role), strength: 0.06)
        .overlay { ProgressView().controlSize(.large).tint(Theme.tint(for: role)) }
        .overlay(alignment: .topLeading) {
          if let role {
            RoleBadge(role: role, compact: compact)
              .opacity(0.45)
              .padding(compact ? 10 : 18)
          }
        }
    case .empty:
      TileSurface(tint: .secondary, strength: 0.04)
    }
  }

  private struct PhraseLayout {
    let items: [String]
    let needsPaging: Bool
    let pages: Int
    let current: Int
  }

  /// Six phrases to a page; when there are more, the last slot turns the page instead.
  private func phraseLayout(page: Int) -> PhraseLayout {
    let all = model.phrases.phrases
    let needsPaging = all.count > 6
    let perPage = needsPaging ? 5 : 6
    let pages = max(1, Int((Double(all.count) / Double(perPage)).rounded(.up)))
    let current = min(page, pages - 1)
    return PhraseLayout(items: Array(all.dropFirst(current * perPage).prefix(perPage)),
                        needsPaging: needsPaging, pages: pages, current: current)
  }

  /// Saved phrases: spoken as stored, no model involved. Nothing needs scrolling.
  private func phraseBoard(page: Int) -> some View {
    let layout = phraseLayout(page: page)
    let gap: CGFloat = compact ? 10 : 16
    let columns = compact ? 2 : 3
    let rows = compact ? 3 : 2
    return Grid(horizontalSpacing: gap, verticalSpacing: gap) {
      ForEach(0 ..< rows, id: \.self) { row in
        GridRow {
          ForEach(0 ..< columns, id: \.self) { column in
            let index = row * columns + column
            if index < layout.items.count {
              ReplyTile(reply: Reply(text: layout.items[index]), compact: compact,
                        phrase: true) {
                phrasePage = nil
                model.speakPhrase(layout.items[index])
              }
              .modifier(ScanFocus(
                focused: model.access.focusID == phraseID(index, layout.items[index]),
                pending: model.access.pendingID == phraseID(index, layout.items[index]),
                radius: Theme.tileRadius
              ))
            } else if layout.needsPaging, index == rows * columns - 1 {
              PageTile(page: layout.current + 1, of: layout.pages, compact: compact) {
                phrasePage = (layout.current + 1) % layout.pages
              }
              .modifier(ScanFocus(focused: model.access.focusID == "phrase-page",
                                  pending: model.access.pendingID == "phrase-page",
                                  radius: Theme.tileRadius))
            } else {
              TileSurface(tint: .secondary, strength: 0.04)
            }
          }
        }
      }
    }
    .frame(maxHeight: .infinity)
  }

  // MARK: - Scanning

  private struct ScanTarget {
    let id: String
    let run: () -> Void
  }

  /// Everything that can be selected right now, in the order the highlight visits it:
  /// the tiles first, because replies are what is wanted most, then the action buttons.
  private var scanTargets: [ScanTarget] {
    var targets: [ScanTarget] = []
    if let page = phrasePage {
      let layout = phraseLayout(page: page)
      for (index, phrase) in layout.items.enumerated() {
        targets.append(ScanTarget(id: phraseID(index, phrase)) {
          phrasePage = nil
          model.speakPhrase(phrase)
        })
      }
      if layout.needsPaging {
        targets.append(ScanTarget(id: "phrase-page") {
          phrasePage = (layout.current + 1) % layout.pages
        })
      }
    } else if !waitingForThem {
      for (index, slot) in slots.enumerated() {
        switch slot {
        case let .reply(reply):
          targets.append(ScanTarget(id: tileID(index, slot)) { model.choose(reply) })
        case let .more(direction):
          targets.append(ScanTarget(id: tileID(index, slot)) {
            choosingMore = false
            model.steer(direction)
          })
        case .thinking, .empty:
          break
        }
      }
    }
    // Scanning never leads somewhere it cannot lead back from. Type and Look open a keyboard
    // and the camera, which cannot be operated by scanning, so they are left out.
    var rail = actionButtons.filter { $0.enabled && !Self.leavesScanning.contains($0.key) }
    if model.access.method.usesFace {
      // Going through the buttons one signal at a time, Help must not be the last of them.
      rail = rail.filter { $0.key == "help" } + rail.filter { $0.key != "help" }
    }
    for action in rail {
      targets.append(ScanTarget(id: "rail-\(action.key)", run: action.run))
    }
    // With "Tap anywhere" the whole screen is the switch, so the Access button cannot be
    // touched directly and has to be in the scan (last) for scanning to be turned off. With
    // nods or blinks a helper can simply touch it, so it stays out.
    if model.access.method == .tapScan {
      targets.append(ScanTarget(id: "bar-access") { sheet = .access })
    }
    return targets
  }

  /// The tiles that say yes and no, when the other person asked a yes-or-no question. With
  /// both on screen a nod or a shake answers the question straight away.
  private var directAnswers: (yes: String?, no: String?) {
    guard phrasePage == nil, !choosingMore, !waitingForThem else { return (nil, nil) }
    var yes: String?
    var no: String?
    for (index, slot) in slots.enumerated() {
      guard case let .reply(reply) = slot else { continue }
      if reply.role == .yes, yes == nil { yes = tileID(index, slot) }
      if reply.role == .no, no == nil { no = tileID(index, slot) }
    }
    return (yes, no)
  }

  /// Changes whenever what can be chosen, or which tiles mean yes and no, changes.
  private var scanKey: [String] {
    let direct = directAnswers
    return scanTargets.map(\.id) + ["yes=\(direct.yes ?? "")", "no=\(direct.no ?? "")"]
  }

  private func syncScanTargets() {
    let direct = directAnswers
    let ids = scanTargets.map(\.id)
    // Replies and phrases come first in the list; the rest are buttons.
    let replyCount = ids.filter { $0.hasPrefix("tile-") || $0.hasPrefix("phrase-") }.count
    model.access.setTargets(ids, replyCount: replyCount, yes: direct.yes, no: direct.no)
  }

  /// The id of what a slot holds. It carries the words, so when a tile's words change it is
  /// a different item: a highlight or a countdown that pointed at the old words finds
  /// nothing to act on, and nothing the user did not see can be said.
  private func tileID(_ index: Int, _ slot: Slot) -> String {
    switch slot {
    case let .reply(reply): "tile-\(index)|\(reply.text)"
    case let .more(direction): "tile-\(index)|more-\(direction.rawValue)"
    case .thinking, .empty: "tile-\(index)"
    }
  }

  private func phraseID(_ index: Int, _ phrase: String) -> String {
    "phrase-\(index)|\(phrase)"
  }

  /// Why the face cannot be read right now, if it cannot.
  private var faceNotice: String? {
    if model.access.needsFace { return "Face not in view" }
    if model.access.faceTooSteep { return "Bring the screen in front of your face" }
    return nil
  }

  /// One line saying what the two signals do right now.
  private var accessHint: String {
    let method = model.access.method
    guard method.usesFace else { return "Scanning · \(method.title)" }
    if model.access.pendingID != nil {
      return method == .nodShake ? "About to say it · Shake takes it back"
        : "About to say it · Blink again to change"
    }
    return model.access.answersDirectly
      ? "\(method.yesName): yes · \(method.noName): no"
      : "\(method.yesName): say it · \(method.noName): next"
  }

  /// "Nod" on the YES tile and "Shake" on the NO tile while they answer directly.
  private func signalName(for reply: Reply) -> String? {
    guard model.access.isEnabled, model.access.method.usesFace, model.access.answersDirectly
    else { return nil }
    switch reply.role {
    case .yes: return model.access.method.yesName
    case .no: return model.access.method.noName
    default: return nil
    }
  }

  /// Rail buttons that open a screen scanning cannot operate.
  private static let leavesScanning: Set<String> = ["type", "look"]

  private var idleMessage: some View {
    VStack(spacing: 10) {
      Image(systemName: model.listener.state == .listening ? "waveform" : "ear")
        .font(.system(size: compact ? 30 : 44, weight: .semibold))
        .symbolEffect(.variableColor.iterative, isActive: model.listener.state == .listening)
      Text(model.listener.state == .listening
        ? "Listening for their reply"
        : "Tap Listen to hear their reply")
        .font(.system(size: compact ? 18 : 24, weight: .semibold))
    }
    .foregroundStyle(.secondary)
    .multilineTextAlignment(.center)
    .padding()
  }

  // MARK: - Actions

  private var listening: Bool { model.listener.isOn }

  private func look() {
    if acknowledgedPhotoCloud { showCamera = true } else { showPhotoNotice = true }
  }

  private var actionButtons: [RailAction] {
    [
      RailAction(key: "listen", title: listening ? "Listening" : "Listen",
                 symbol: listening ? "waveform" : "ear",
                 tint: listening ? Theme.alert : Theme.tint(for: nil),
                 prominent: listening, animated: model.listener.state == .listening,
                 enabled: true) {
        Task { await model.toggleListening() }
      },
      // Photos can only be described in the cloud, so Look is off when the cloud is.
      RailAction(key: "look", title: "Look", symbol: "camera", tint: Theme.tint(for: nil),
                 prominent: false, animated: false,
                 enabled: !model.isThinking && cloudAllowed) { look() },
      RailAction(key: "type", title: "Type", symbol: "keyboard", tint: Theme.tint(for: nil),
                 prominent: false, animated: false, enabled: true) { sheet = .typeToSpeak },
      RailAction(key: "more", title: choosingMore ? "Back" : "More",
                 symbol: choosingMore ? "arrow.uturn.backward" : "square.grid.2x2",
                 tint: Theme.tint(for: nil), prominent: choosingMore, animated: false,
                 enabled: (model.canAskForMore || choosingMore) && phrasePage == nil) {
        choosingMore.toggle()
      },
      RailAction(key: "phrases", title: phrasePage == nil ? "Phrases" : "Back",
                 symbol: phrasePage == nil ? "star" : "arrow.uturn.backward",
                 tint: Theme.tint(for: nil), prominent: phrasePage != nil, animated: false,
                 enabled: true) {
        choosingMore = false
        phrasePage = phrasePage == nil ? 0 : nil
      },
      RailAction(key: "help", title: "Help", symbol: "bell.fill", tint: Theme.alert,
                 prominent: false, animated: false, enabled: true) { model.callForHelp() },
    ]
  }

  /// iPad: a column of large buttons along the right edge.
  private var actionRail: some View {
    let actions = actionButtons
    return VStack(spacing: 14) {
      ForEach(actions.dropLast()) { action in
        RailButton(action: action, compact: false,
                   focused: model.access.focusID == "rail-\(action.key)",
                   pending: model.access.pendingID == "rail-\(action.key)")
      }
      Spacer(minLength: 0)
      // Help sits apart at the bottom so it is easy to find and hard to hit by accident.
      if let help = actions.last {
        RailButton(action: help, compact: false,
                   focused: model.access.focusID == "rail-\(help.key)",
                   pending: model.access.pendingID == "rail-\(help.key)")
      }
    }
    .frame(width: 136)
  }

  /// iPhone: the same buttons in a row along the bottom.
  private var actionBar: some View {
    HStack(spacing: 8) {
      ForEach(actionButtons) { action in
        RailButton(action: action, compact: true,
                   focused: model.access.focusID == "rail-\(action.key)",
                   pending: model.access.pendingID == "rail-\(action.key)")
      }
    }
  }
}

// MARK: - Theme

enum Theme {
  static let background = Color(.systemGroupedBackground)
  static let card = Color(.secondarySystemGroupedBackground)
  static let tileRadius: CGFloat = 30
  /// The Help button and the listening indicator.
  static let alert = Color(red: 0.86, green: 0.18, blue: 0.24)
  /// The scanning highlight: a colour no tile uses, so it reads as "the cursor".
  static let scan = Color(red: 0.98, green: 0.62, blue: 0.04)

  /// One colour per role, used for the tile's tint and badge everywhere. Each has a darker
  /// value for light backgrounds and a lighter one for dark, so labels stay readable in both.
  /// Questions are always blue and the way out is always purple; the first two slots take
  /// their colour from what they mean for this kind of remark.
  static func tint(for role: SlotRole?) -> Color {
    Color(uiColor: UIColor { traits in
      let dark = traits.userInterfaceStyle == .dark
      func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r, green: g, blue: b, alpha: 1)
      }
      switch role {
      case .yes: return dark ? rgb(0.33, 0.84, 0.58) : rgb(0.06, 0.52, 0.32)
      case .no: return dark ? rgb(1.00, 0.47, 0.52) : rgb(0.80, 0.20, 0.27)
      case .first, .react: return dark ? rgb(0.30, 0.82, 0.80) : rgb(0.04, 0.50, 0.52)
      case .second, .feel: return dark ? rgb(1.00, 0.66, 0.35) : rgb(0.78, 0.40, 0.06)
      case .ask: return dark ? rgb(0.42, 0.70, 1.00) : rgb(0.09, 0.40, 0.86)
      case .unsure, .neither, .next: return dark ? rgb(0.77, 0.60, 1.00) : rgb(0.50, 0.29, 0.82)
      case .usual: return dark ? rgb(1.00, 0.56, 0.76) : rgb(0.76, 0.20, 0.48)
      case .answer, .comment, .hinted, nil:
        return dark ? rgb(0.64, 0.68, 1.00) : rgb(0.29, 0.32, 0.79)
      }
    })
  }
}

// MARK: - Tiles

private struct TileSurface: View {
  let tint: Color
  var strength: Double = 0.16

  var body: some View {
    RoundedRectangle(cornerRadius: Theme.tileRadius)
      .fill(tint.opacity(strength))
      .overlay {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(tint.opacity(strength * 3.4), lineWidth: 2)
      }
  }
}

private struct RoleBadge: View {
  let role: SlotRole
  let compact: Bool

  var body: some View {
    Label(role.title, systemImage: role.symbol)
      .font(.system(size: compact ? 11 : 15, weight: .heavy))
      .foregroundStyle(Theme.tint(for: role))
  }
}

private struct ReplyTile: View {
  let reply: Reply
  let compact: Bool
  /// Saved phrases sit six to a page, so their text is set a little smaller.
  var phrase = false
  /// The signal that says this tile ("Nod", "Shake"), shown while it answers directly.
  var signal: String?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(reply.text)
        .font(.system(size: compact ? (phrase ? 18 : 22) : (phrase ? 30 : 36),
                      weight: .semibold))
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.45)
        .foregroundStyle(.primary)
        .padding(.horizontal, compact ? 12 : 28)
        .padding(.top, reply.role == nil ? (compact ? 12 : 24) : (compact ? 30 : 48))
        .padding(.bottom, compact ? 12 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { TileSurface(tint: Theme.tint(for: reply.role)) }
        .overlay(alignment: .topLeading) {
          if let role = reply.role {
            RoleBadge(role: role, compact: compact)
              .padding(compact ? 10 : 18)
          }
        }
        .overlay(alignment: .topTrailing) {
          if let signal {
            Text(signal)
              .font(.system(size: compact ? 11 : 15, weight: .heavy))
              .foregroundStyle(.white)
              .padding(.horizontal, compact ? 8 : 12)
              .padding(.vertical, compact ? 3 : 5)
              .background(Theme.tint(for: reply.role), in: Capsule())
              .padding(compact ? 8 : 14)
          }
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.tileRadius))
    }
    .buttonStyle(TileButtonStyle())
    .accessibilityLabel(reply.text)
    .accessibilityHint("Speaks this reply aloud")
  }
}

/// Turns the page of the phrase board.
private struct PageTile: View {
  let page: Int
  let of: Int
  let compact: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: compact ? 6 : 12) {
        Image(systemName: "arrow.right.circle.fill")
          .font(.system(size: compact ? 28 : 44, weight: .semibold))
        Text("More phrases")
          .font(.system(size: compact ? 16 : 24, weight: .semibold))
        Text("Page \(page) of \(of)")
          .font(.system(size: compact ? 12 : 15, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .foregroundStyle(Theme.tint(for: nil))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(Theme.tint(for: nil).opacity(0.6),
                        style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
      }
      .contentShape(RoundedRectangle(cornerRadius: Theme.tileRadius))
    }
    .buttonStyle(TileButtonStyle())
    .accessibilityLabel("More phrases, page \(page) of \(of)")
  }
}

/// Offered after "More": asks for four replies of one kind.
private struct MoreTile: View {
  let intent: Direction
  let compact: Bool
  let action: () -> Void

  private var title: String {
    switch intent {
    case .yes: "More ways to say yes"
    case .no: "More ways to say no"
    case .askBack: "More questions to ask"
    case .somethingElse: "A fresh set of replies"
    }
  }

  private var symbol: String {
    intent == .somethingElse ? "arrow.triangle.2.circlepath" : intent.symbol
  }

  private var tint: Color { Theme.tint(for: intent.role) }

  var body: some View {
    Button(action: action) {
      VStack(spacing: compact ? 8 : 14) {
        Image(systemName: symbol)
          .font(.system(size: compact ? 28 : 46, weight: .semibold))
        Text(title)
          .font(.system(size: compact ? 18 : 28, weight: .semibold))
          .multilineTextAlignment(.center)
          .minimumScaleFactor(0.6)
      }
      .foregroundStyle(tint)
      .padding()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(tint.opacity(0.6), style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
          .background(tint.opacity(0.06),
                      in: RoundedRectangle(cornerRadius: Theme.tileRadius))
      }
      .contentShape(RoundedRectangle(cornerRadius: Theme.tileRadius))
    }
    .buttonStyle(TileButtonStyle())
  }
}

private struct TileButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
      .brightness(configuration.isPressed ? -0.04 : 0)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

/// The scanning highlight: a thick ring around the item that a select signal would pick.
struct ScanFocus: ViewModifier {
  let focused: Bool
  /// True while this item is about to be chosen: a ring closes around it, and it is chosen
  /// when the ring is complete unless the signal is taken back.
  var pending = false
  let radius: CGFloat

  func body(content: Content) -> some View {
    content
      .overlay {
        RoundedRectangle(cornerRadius: radius)
          .strokeBorder(Theme.scan, lineWidth: focused && !pending ? 7 : 0)
      }
      .overlay {
        if pending { CountdownRing(radius: radius) }
      }
      .scaleEffect(focused || pending ? 1.02 : 1)
      .animation(.easeOut(duration: 0.15), value: focused)
      .animation(.easeOut(duration: 0.15), value: pending)
  }
}

/// A border that draws itself once round the item in the time a signal can be taken back.
private struct CountdownRing: View {
  let radius: CGFloat
  @State private var progress: CGFloat = 0

  var body: some View {
    RoundedRectangle(cornerRadius: radius)
      .inset(by: 5)
      .trim(from: 0, to: progress)
      .stroke(Theme.scan, style: StrokeStyle(lineWidth: 10, lineCap: .round))
      .onAppear {
        withAnimation(.linear(duration: ScanAccess.countdown)) { progress = 1 }
      }
      .accessibilityHidden(true)
  }
}

// MARK: - Action rail

private struct RailAction: Identifiable {
  /// Stays the same when the title changes ("Listen" / "Listening").
  let key: String
  let title: String
  let symbol: String
  let tint: Color
  let prominent: Bool
  let animated: Bool
  let enabled: Bool
  let run: () -> Void

  var id: String { key }
}

private struct RailButton: View {
  let action: RailAction
  let compact: Bool
  var focused = false
  var pending = false

  var body: some View {
    Button(action: action.run) {
      VStack(spacing: compact ? 4 : 8) {
        Image(systemName: action.symbol)
          .font(.system(size: compact ? 20 : 30, weight: .semibold))
          .symbolEffect(.variableColor.iterative, isActive: action.animated)
        Text(action.title)
          .font(.system(size: compact ? 12 : 17, weight: .bold))
          .lineLimit(1)
          .minimumScaleFactor(0.7)
      }
      .foregroundStyle(action.prominent ? Color.white : action.tint)
      .frame(maxWidth: .infinity, minHeight: compact ? 58 : 104)
      .background(action.prominent ? action.tint : action.tint.opacity(0.16),
                  in: RoundedRectangle(cornerRadius: compact ? 16 : 24))
      .contentShape(RoundedRectangle(cornerRadius: compact ? 16 : 24))
    }
    .buttonStyle(TileButtonStyle())
    .disabled(!action.enabled)
    .opacity(action.enabled ? 1 : 0.4)
    .modifier(ScanFocus(focused: focused, pending: pending, radius: compact ? 16 : 24))
    .accessibilityLabel(action.title)
  }
}

// MARK: - Status

private struct StatusChip: View {
  let text: String
  let symbol: String
  let tint: Color

  var body: some View {
    Label(text, systemImage: symbol)
      .font(.footnote.weight(.semibold))
      .lineLimit(1)
      .foregroundStyle(tint)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(tint.opacity(0.12), in: Capsule())
  }
}

/// Shows the words the tiles were built on. Tapping it drops the hint and brings back the
/// usual replies.
private struct HintChip: View {
  let hint: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: "lightbulb.fill")
        Text("Your words: \(hint)")
          .lineLimit(1)
        Image(systemName: "xmark.circle.fill")
          .opacity(0.6)
      }
      .font(.footnote.weight(.semibold))
      .foregroundStyle(Theme.tint(for: .hinted))
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .frame(minHeight: 32)
      .background(Theme.tint(for: .hinted).opacity(0.12), in: Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Replies built on your words: \(hint)")
    .accessibilityHint("Goes back to the usual replies")
  }
}

/// Says where the tiles on screen were drafted, and what stayed on the device.
private struct RoutePill: View {
  let source: ReplySource?
  let seconds: Double?
  let withheldFacts: Int
  let onDeviceAvailable: Bool
  /// False when the user has turned the cloud model off.
  let cloudAllowed: Bool
  let refreshing: Bool
  let compact: Bool

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: symbol)
      Text(title)
      if withheldFacts > 0, !compact {
        Text("· \(withheldFacts) private \(withheldFacts == 1 ? "fact" : "facts") stayed here")
          .foregroundStyle(.secondary)
      }
      if !cloudAllowed, source != nil, !compact {
        Text("· cloud off")
          .foregroundStyle(.secondary)
      }
      if refreshing {
        ProgressView().controlSize(.mini)
      }
    }
    .font(.footnote.weight(.semibold))
    .lineLimit(1)
    .foregroundStyle(color)
    .padding(.horizontal, 12)
    .padding(.vertical, 7)
    .background(color.opacity(0.12), in: Capsule())
    .accessibilityElement(children: .combine)
  }

  private var title: String {
    let time = seconds.map { String(format: " · %.1f s", $0) } ?? ""
    switch source {
    case .onDevice: return "On this device" + time
    case .cloud: return "Cloud" + time
    case nil:
      if onDeviceAvailable { return cloudAllowed ? "On-device ready" : "On-device only" }
      return cloudAllowed ? "Cloud mode" : "Cloud is off"
    }
  }

  private var symbol: String {
    switch source {
    case .onDevice: return "lock.shield.fill"
    case .cloud: return "cloud.fill"
    case nil: return onDeviceAvailable ? "lock.shield" : "cloud"
    }
  }

  private var color: Color {
    switch source {
    case .onDevice: return Theme.tint(for: .yes)
    case .cloud: return Theme.tint(for: .ask)
    case nil: return onDeviceAvailable ? Theme.tint(for: .yes) : Theme.tint(for: .ask)
    }
  }
}

// MARK: - Sheets

/// Two ways to say something of your own. Speak says what was typed exactly as written, with
/// no model involved, so nothing can refuse it. Write it for me takes a word or two and has
/// the model draft four full sentences around them, for when typing the whole sentence would
/// take too long.
struct TypeToSpeakView: View {
  /// Replies currently on screen, offered as a starting point to edit.
  var suggestions: [String] = []
  let onSpeak: (String) -> Void
  /// Called with the typed words when the user wants sentences drafted from them.
  var onExpand: ((String) -> Void)?
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool

  private var isEmpty: Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 20) {
        TextField("A whole sentence, or just a word or two", text: $text, axis: .vertical)
          .font(.title)
          .lineLimit(2 ... 5)
          .textFieldStyle(.roundedBorder)
          .focused($focused)
        Button {
          onSpeak(text)
          dismiss()
        } label: {
          Label("Speak", systemImage: "speaker.wave.2.fill")
            .font(.title2.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.tint(for: nil))
        .disabled(isEmpty)
        if let onExpand {
          Button {
            onExpand(text)
            dismiss()
          } label: {
            Label("Write it for me", systemImage: "lightbulb.fill")
              .font(.title2.weight(.semibold))
              .frame(maxWidth: .infinity, minHeight: 64)
          }
          .buttonStyle(.bordered)
          .tint(Theme.tint(for: .hinted))
          .disabled(isEmpty)
          Text("Speak says exactly what you typed. Write it for me turns a word or two, like “morning”, into four full sentences to pick from.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if !suggestions.isEmpty {
          VStack(alignment: .leading, spacing: 10) {
            Text("Or start from a suggestion and change it")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.secondary)
            ForEach(suggestions, id: \.self) { suggestion in
              Button {
                text = suggestion
                focused = true
              } label: {
                Text(suggestion)
                  .font(.title3)
                  .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
              }
              .buttonStyle(.bordered)
            }
          }
        }
        Spacer()
      }
      .padding(24)
      .navigationTitle("Say it your way")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
      .onAppear { focused = true }
    }
  }
}

/// For the other person or a caregiver to type what was said, when listening is not an option.
struct PartnerWordsView: View {
  let onSubmit: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    NavigationStack {
      VStack(spacing: 20) {
        TextField("What did the other person say?", text: $text, axis: .vertical)
          .font(.title2)
          .lineLimit(2 ... 4)
          .textFieldStyle(.roundedBorder)
          .focused($focused)
          .submitLabel(.send)
        Button {
          onSubmit(text)
          dismiss()
        } label: {
          Label("Suggest replies", systemImage: "sparkles")
            .font(.title3.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 60)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.tint(for: nil))
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Spacer()
      }
      .padding(24)
      .navigationTitle("Their words")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
      .onAppear { focused = true }
    }
    .presentationDetents([.medium])
  }
}

/// The system camera (or the photo library where there is no camera, such as the simulator).
struct CameraPicker: UIViewControllerRepresentable {
  let onImage: (UIImage) -> Void
  @Environment(\.dismiss) private var dismiss

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera)
      ? .camera : .photoLibrary
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_: UIImagePickerController, context _: Context) {}

  func makeCoordinator() -> Coordinator {
    Coordinator(onImage: onImage, dismiss: { dismiss() })
  }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate,
    UINavigationControllerDelegate {
    private let onImage: (UIImage) -> Void
    private let dismiss: () -> Void

    init(onImage: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
      self.onImage = onImage
      self.dismiss = dismiss
    }

    func imagePickerController(_: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
      if let image = info[.originalImage] as? UIImage { onImage(image) }
      dismiss()
    }

    func imagePickerControllerDidCancel(_: UIImagePickerController) {
      dismiss()
    }
  }
}
