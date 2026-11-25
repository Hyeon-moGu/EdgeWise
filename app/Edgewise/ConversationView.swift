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
  /// True while the choices behind "None of these" fill the tiles (nod and shake only).
  @State private var handsFreeMenu = false
  @AppStorage("acknowledgedPhotoCloud") private var acknowledgedPhotoCloud = false
  /// False until the introduction has been finished once; Access can set it back.
  @AppStorage("hasOnboarded") private var hasOnboarded = false
  @State private var showOnboarding = false
  /// The user's "Use the cloud model" switch, set in Memory > Activity.
  @AppStorage(ReplyEngine.cloudKey) private var cloudAllowed = true
  @State private var confirmingStartOver = false
  /// True for a few seconds after Listen is turned on mid-conversation.
  @State private var announcingListening = false
  @State private var listeningNoticeTask: Task<Void, Never>?
  /// Off by default: seconds and "Ready before they finished" are for demonstrations, set
  /// in Memory > Activity.
  @AppStorage("showRouteDetails") private var showRouteDetails = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ScaledMetric(relativeTo: .title) private var scaledCardHeight: CGFloat = 248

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
          if usesLadder { ladderBar }
          actionBar
        }
      } else {
        HStack(spacing: 20) {
          VStack(spacing: 16) {
            topBar
            conversationCard
            tiles
            if usesLadder { ladderBar }
          }
          actionRail
        }
      }
    }
    .padding(compact ? 14 : 24)
    .background(Theme.background.ignoresSafeArea())
    .fontDesign(.rounded)
    // Text follows the user's size setting up to the point where four tiles still fit.
    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    .animation(.snappy(duration: 0.22), value: model.replies)
    .animation(.snappy(duration: 0.22), value: model.isThinking)
    .animation(.snappy(duration: 0.22), value: choosingMore)
    .animation(.snappy(duration: 0.22), value: phrasePage)
    .animation(.snappy(duration: 0.22), value: handsFreeMenu)
  }

  /// Nods and shakes go through what is in the middle of the screen one item at a time,
  /// with a bar under the tiles as the way out, and never through the buttons at the side.
  private var usesLadder: Bool {
    model.access.isEnabled && model.access.method.usesFace
  }

  /// True while a sheet, the camera or the introduction covers the conversation.
  private var isCovered: Bool {
    sheet != nil || showCamera || showPhotoNotice || showOnboarding || confirmingStartOver
  }

  /// Scanning: keep the list of selectable things current, run the one that is chosen, and
  /// stop moving the highlight while something covers the screen.
  private var scanned: some View {
    layout
      .onChange(of: model.replies) {
        choosingMore = false
        handsFreeMenu = false
        #if DEBUG
          // The design capture of the list puts its replies on screen after it opens.
          if Snapshot.requested == "menu" { handsFreeMenu = true }
        #endif
      }
      .onChange(of: usesLadder) { _, on in
        if !on { handsFreeMenu = false }
      }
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
                      writesInCloud: differentGoesToCloud,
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
        if name == "menu" { handsFreeMenu = true }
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
                withheldFacts: model.withheldFacts, reason: model.routeReason,
                onDeviceAvailable: model.engine.onDeviceAvailable,
                cloudAllowed: cloudAllowed,
                refreshing: model.isThinking && model.keepsTilesWhileThinking,
                showsTiming: showRouteDetails, compact: compact)
      if model.access.isEnabled, !compact {
        StatusChip(text: faceNotice ?? signalFeedback ?? accessHint,
                   symbol: faceNotice != nil ? "exclamationmark.triangle.fill"
                     : signalFeedback != nil ? feedbackSymbol : "dot.viewfinder",
                   tint: faceNotice != nil ? .orange
                     : signalFeedback != nil ? feedbackTint : Theme.scan)
          .animation(.easeOut(duration: 0.12), value: model.access.feedback)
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
      .tint(.primary)
      .accessibilityLabel("Access settings")
      .modifier(ScanFocus(focused: model.access.focusID == "bar-access", radius: 18))
      Button {
        sheet = .memory
      } label: {
        if compact {
          Image(systemName: "person.text.rectangle")
            .frame(minWidth: 28, minHeight: 28)
        } else {
          Label("Memory", systemImage: "person.text.rectangle")
            .frame(minHeight: 28)
        }
      }
      .font(.subheadline.weight(.semibold))
      .buttonStyle(.bordered)
      .tint(.primary)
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
      .tint(.primary)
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
    if let text = model.liveText ?? model.lastContext?.text { return text }
    return model.listener.state == .listening ? Self.listeningNotice
      : "Pick a starter, or tap Listen and let them talk."
  }

  private var listenerMessage: String? {
    switch model.listener.state {
    case let .preparing(message), let .failed(message): return message
    case .off, .listening: return nil
    }
  }

  /// The card keeps one height whatever it holds, so the tiles below it never move: people
  /// reach for a tile by where it was, and a grid that shifted with every status line broke
  /// that (its top edge sat at four different heights across the design captures).
  private var cardHeight: CGFloat? {
    compact ? nil : min(scaledCardHeight, 340)
  }

  /// True while the sentence the user just said is the latest thing in the conversation.
  private var showsMessageWindow: Bool {
    model.lastSpokenText != nil && !isLive
  }

  private var conversationCard: some View {
    VStack(alignment: .leading, spacing: compact ? 8 : 10) {
      HStack(spacing: 8) {
        Label(contextTitle, systemImage: contextSymbol)
          .font(.subheadline.weight(.bold))
          .foregroundStyle(isLive ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
          .symbolEffect(.variableColor.iterative, isActive: isLive && !reduceMotion)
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

      if let spoken = model.lastSpokenText, showsMessageWindow {
        // What the other person said steps back; what the user said is the largest thing on
        // the card, for a partner who missed it or could not hear the voice.
        Text(contextText)
          .scaledFont(compact ? 16 : 20, weight: .semibold)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        messageWindow(spoken)
      } else {
        Text(contextText)
          .scaledFont(compact ? 22 : 32, weight: .semibold)
          .foregroundStyle(isLive || model.lastContext == nil
            ? HierarchicalShapeStyle.secondary : .primary)
          .lineLimit(compact ? 3 : 2)
          .minimumScaleFactor(0.6)
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      // Only with a fixed height: without one (iPhone, Split View) a spacer would make the
      // card take half the screen.
      if cardHeight != nil { Spacer(minLength: 0) }
      statusRow
    }
    .padding(compact ? 14 : 20)
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: cardHeight, alignment: .top)
    .background(Theme.card, in: RoundedRectangle(cornerRadius: 24))
    // Anything too large for the card is cut at its edge rather than drawn over the tiles.
    .clipShape(RoundedRectangle(cornerRadius: 24))
    .onChange(of: model.listener.state == .listening) { _, on in
      announceListening(on)
    }
  }

  /// The sentence the user just said, large, labelled for the partner. The sentence itself
  /// is plain text: with gaze and Dwell, reading a large button would press it. Saying it
  /// again and keeping it as a phrase are two small buttons beside it.
  private func messageWindow(_ spoken: String) -> some View {
    HStack(alignment: .center, spacing: 12) {
      Text("I said")
        .scaledFont(compact ? 13 : 16, weight: .bold)
        .foregroundStyle(.secondary)
        .fixedSize()
      Text(spoken)
        .scaledFont(compact ? 22 : 32, weight: .semibold)
        .foregroundStyle(.primary)
        .lineLimit(2)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("I said: \(spoken)")
      Button {
        model.sayAgain()
      } label: {
        Image(systemName: "speaker.wave.2.fill")
          .scaledFont(compact ? 18 : 22, weight: .semibold)
          .symbolEffect(.variableColor.iterative,
                        isActive: model.speaker.isSpeaking && !reduceMotion)
          .frame(minWidth: 44, minHeight: 44)
      }
      .buttonStyle(.plain)
      .foregroundStyle(Theme.tint(for: nil))
      .accessibilityLabel("Say it again")
      Button {
        model.saveLastSpoken()
      } label: {
        Image(systemName: model.lastSpokenIsSaved ? "star.fill" : "star")
          .scaledFont(compact ? 18 : 22, weight: .semibold)
          .frame(minWidth: 44, minHeight: 44)
      }
      .buttonStyle(.plain)
      .foregroundStyle(Theme.tint(for: nil))
      .disabled(model.lastSpokenIsSaved)
      .accessibilityLabel(model.lastSpokenIsSaved ? "Saved to phrases" : "Save to phrases")
    }
  }

  /// One line of status under the conversation. It keeps its height when empty, so nothing
  /// below it moves when a status comes or goes.
  private var statusRow: some View {
    HStack(spacing: 8) {
      if let hint = model.hint {
        HintChip(hint: hint) { model.clearHint() }
      }
      if showRouteDetails, model.preparedEarly, !model.replies.isEmpty {
        StatusChip(text: "Ready before they finished", symbol: "bolt.fill", tint: .orange)
      }
      if announcingListening, model.lastContext != nil {
        StatusChip(text: Self.listeningNotice, symbol: "ear", tint: .secondary)
      }
      if let learned = model.justLearned {
        StatusChip(text: "Remembered: \(learned)", symbol: "person.text.rectangle",
                   tint: .secondary)
          .transition(.opacity)
      }
      if let message = listenerMessage {
        StatusChip(text: message, symbol: "ear", tint: .secondary)
      }
      if let notice = model.notice {
        StatusChip(text: notice, symbol: "exclamationmark.triangle.fill", tint: .orange)
      }
    }
    .frame(minHeight: 32, alignment: .leading)
  }

  /// Said to the other person when Listen starts: they are being transcribed. It does not
  /// promise that the words stay on the iPad, because a cloud request carries recent lines.
  private static let listeningNotice = "Listening. What you say appears here as text."

  /// Shows the listening notice for a few seconds after Listen is turned on.
  private func announceListening(_ on: Bool) {
    listeningNoticeTask?.cancel()
    announcingListening = on
    guard on else { return }
    listeningNoticeTask = Task {
      try? await Task.sleep(for: .seconds(6))
      if !Task.isCancelled { announcingListening = false }
    }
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
    if showsFollowUp, let followUp = model.followUp {
      // After the yes or no was said, the question back stays where it was drafted.
      let place = followUp.slot ?? 2
      return (0 ..< 4).map { $0 == place ? .reply(followUp) : .empty }
    }
    let replies = model.replies
    let thinking = model.isThinking && !model.keepsTilesWhileThinking
    let placed = replies.contains { $0.slot != nil }
    // With nods and shakes a yes-or-no question is answered straight away, so the question
    // back and "Not sure" in the lower tiles could never be chosen: they are left out, and
    // only yes and no are shown. "I'm not sure." is behind "None of these"; a question to
    // ask back is offered after the answer when that is turned on (Access). A sentence of
    // the user's own from last time stays.
    let onlyYesAndNo = usesLadder && Array(model.pendingRoles.prefix(2)) == [.yes, .no]
    return (0 ..< 4).map { index in
      let reply = placed ? replies.first { $0.slot == index }
        : (index < replies.count ? replies[index] : nil)
      if onlyYesAndNo, index >= 2, reply?.role != .usual { return .empty }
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
    model.replies.isEmpty && !model.isThinking && !choosingMore && !showsFollowUp
  }

  /// The question back is offered after a yes-or-no answer (see `model.followUp`).
  private var showsFollowUp: Bool {
    usesLadder && model.followUp != nil && model.replies.isEmpty && !model.isThinking
      && !choosingMore && !handsFreeMenu && phrasePage == nil
  }

  private static let followUpSkipID = "followup-skip"

  @ViewBuilder
  private var tiles: some View {
    if handsFreeMenu {
      menuBoard
    } else if let page = phrasePage {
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
      ReplyTile(reply: reply, compact: compact, signal: signalName(for: reply, id: id),
                reservesBadge: usesLadder) {
        model.choose(reply)
      }
      .modifier(ScanFocus(focused: focused, pending: pending, radius: Theme.tileRadius))
      .opacity(dimmed(id) ? Self.dimmedOpacity : 1)
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    case let .more(intent):
      MoreTile(intent: intent, compact: compact, signal: offerSignal(for: id),
               goesToCloud: intent == .somethingElse && differentGoesToCloud) {
        choosingMore = false
        model.steer(intent)
      }
      .modifier(ScanFocus(focused: focused, pending: pending, radius: Theme.tileRadius))
      .opacity(dimmed(id) ? Self.dimmedOpacity : 1)
    case let .thinking(role):
      RoleSurface(role: role, strength: 0.06)
        .overlay { ProgressView().controlSize(.large) }
        .overlay(alignment: .topLeading) {
          if let role, RoleBadge.shows(role) {
            RoleBadge(role: role, compact: compact)
              .opacity(0.45)
              .padding(compact ? 10 : 18)
          }
        }
        .opacity(0.7)
    case .empty:
      PlainSurface().opacity(0.5)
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
              let id = phraseID(index, layout.items[index])
              ReplyTile(reply: Reply(text: layout.items[index]), compact: compact,
                        phrase: true, signal: offerSignal(for: id),
                        reservesBadge: usesLadder) {
                phrasePage = nil
                model.speakPhrase(layout.items[index])
              }
              .modifier(ScanFocus(
                focused: model.access.focusID == id,
                pending: model.access.pendingID == id,
                radius: Theme.tileRadius
              ))
              .opacity(dimmed(id) ? Self.dimmedOpacity : 1)
            } else if layout.needsPaging, index == rows * columns - 1 {
              PageTile(page: layout.current + 1, of: layout.pages, compact: compact) {
                phrasePage = (layout.current + 1) % layout.pages
              }
              .modifier(ScanFocus(focused: model.access.focusID == "phrase-page",
                                  pending: model.access.pendingID == "phrase-page",
                                  radius: Theme.tileRadius))
              .opacity(dimmed("phrase-page") ? Self.dimmedOpacity : 1)
            } else {
              TileSurface(tint: .secondary, strength: 0.04)
            }
          }
        }
      }
    }
    .frame(maxHeight: .infinity)
  }

  // MARK: - Other choices (hands-free)

  /// What "None of these" opens, for someone answering with nods and shakes when none of the
  /// replies fits. Asking for a yes-or-no question is what ICU nurses are taught to do with a
  /// patient whose answers are nods: turn the question into ones a nod can answer.
  private enum MenuItem: String {
    case unsure, different, yesNo, phrases, help

    static let askForYesNo = "Please ask me a yes-or-no question."
    static let notSure = "I'm not sure."

    var id: String { "menu-\(rawValue)" }

    var title: String {
      switch self {
      case .unsure: "“\(Self.notSure)”"
      case .different: "Different replies"
      case .yesNo: "“\(Self.askForYesNo)”"
      case .phrases: "My phrases"
      case .help: "Help"
      }
    }

    var symbol: String {
      switch self {
      case .unsure: "questionmark.circle.fill"
      case .different: "arrow.triangle.2.circlepath"
      case .yesNo: "questionmark.bubble.fill"
      case .phrases: "star.fill"
      case .help: "bell.fill"
      }
    }

    /// Only Help is coloured, so red always means Help.
    var tint: Color {
      self == .help ? Theme.alert : .primary
    }

    /// False for the ones that only change the screen.
    var speaks: Bool { self == .unsure || self == .yesNo || self == .help }
  }

  /// The four items behind "None of these". What is said aloud comes first: after a
  /// yes-or-no question that is "I'm not sure.", which a nod and a shake cannot say (they
  /// answer yes and no, and the not-sure tile is left out); otherwise it asks for a question
  /// that can be answered that way. "Different replies" is second, so two nods in a row do
  /// not send the conversation to the cloud.
  private var menuItems: [MenuItem] {
    [yesOrNoAsked ? .unsure : .yesNo, .different, .phrases, .help]
  }

  /// True when the replies on screen answer a yes-or-no question.
  private var yesOrNoAsked: Bool {
    model.lastPartnerText != nil && Array(model.pendingRoles.prefix(2)) == [.yes, .no]
      && !model.replies.isEmpty
  }

  /// True when "Different replies" asks Gemini first, so the button can say so: choosing it
  /// is the user's consent to send the conversation.
  private var differentGoesToCloud: Bool {
    cloudAllowed && model.engine.onDeviceAvailable
  }

  private func menuEnabled(_ item: MenuItem) -> Bool {
    item == .different ? model.canAskForMore : true
  }

  private func runMenu(_ item: MenuItem) {
    handsFreeMenu = false
    switch item {
    case .unsure: model.choose(Reply(text: MenuItem.notSure, role: .unsure, slot: 3))
    case .different: model.regenerate()
    case .yesNo: model.speakPhrase(MenuItem.askForYesNo)
    case .phrases: phrasePage = 0
    case .help: model.callForHelp()
    }
  }

  private var menuBoard: some View {
    let gap: CGFloat = compact ? 10 : 16
    let items = menuItems
    return Grid(horizontalSpacing: gap, verticalSpacing: gap) {
      ForEach(0 ..< 2, id: \.self) { row in
        GridRow {
          ForEach(0 ..< 2, id: \.self) { column in
            let item = items[row * 2 + column]
            let enabled = menuEnabled(item)
            let toCloud = item == .different && differentGoesToCloud
            OptionTile(title: toCloud ? "Different replies · cloud" : item.title,
                       symbol: toCloud ? "cloud" : item.symbol, tint: item.tint,
                       compact: compact, signal: offerSignal(for: item.id)) {
              runMenu(item)
            }
            .disabled(!enabled)
            .modifier(ScanFocus(focused: model.access.focusID == item.id,
                                pending: model.access.pendingID == item.id,
                                radius: Theme.tileRadius))
            .opacity(!enabled ? 0.3 : dimmed(item.id) ? Self.dimmedOpacity : 1)
          }
        }
      }
    }
    .frame(maxHeight: .infinity)
  }

  // MARK: - The way out (hands-free)

  private static let ladderBarID = "ladder-none"

  private var ladderBarGoesBack: Bool { handsFreeMenu || phrasePage != nil }

  private var ladderBarTitle: String {
    if ladderBarGoesBack { return "Back to replies" }
    return waitingForThem ? "Other choices" : "None of these"
  }

  private func ladderBarAction() {
    if ladderBarGoesBack {
      handsFreeMenu = false
      phrasePage = nil
    } else {
      choosingMore = false
      handsFreeMenu = true
    }
  }

  /// Under the tiles, always in the same place: after the last reply, the way out.
  private var ladderBar: some View {
    let id = Self.ladderBarID
    let radius: CGFloat = compact ? 16 : 20
    return Button(action: ladderBarAction) {
      HStack(spacing: 10) {
        Image(systemName: ladderBarGoesBack ? "arrow.uturn.backward" : "ellipsis.circle")
        Text(ladderBarTitle)
        Spacer(minLength: 8)
        if let signal = offerSignal(for: id) {
          SignalBadge(text: signal, tint: Theme.tint(for: nil), compact: compact)
        }
      }
      .scaledFont(compact ? 17 : 22, weight: .semibold)
      .foregroundStyle(.primary)
      .padding(.horizontal, compact ? 14 : 22)
      .frame(maxWidth: .infinity, minHeight: compact ? 48 : 64)
      .background(Theme.card, in: RoundedRectangle(cornerRadius: radius))
      .overlay {
        RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.outline, lineWidth: 1.5)
      }
      .contentShape(RoundedRectangle(cornerRadius: radius))
    }
    .buttonStyle(TileButtonStyle())
    .modifier(ScanFocus(focused: model.access.focusID == id,
                        pending: model.access.pendingID == id, radius: radius))
    .opacity(dimmed(id) ? Self.dimmedOpacity : 1)
    .accessibilityLabel(ladderBarTitle)
  }

  // MARK: - Scanning

  private struct ScanTarget {
    let id: String
    /// False for items that only change the screen. With nods and shakes they are chosen at
    /// once: nothing is said aloud, so there is nothing to take back.
    var speaks = true
    /// Whether it is shown as about to be chosen first, with the moment to take it back.
    /// Nil: only what is said aloud.
    var confirms: Bool?
    let run: () -> Void

    var isImmediate: Bool { !(confirms ?? speaks) }
  }

  /// Everything that can be selected right now, in the order it is visited or offered: what
  /// is in the middle of the screen first, because replies are what is wanted most.
  private var scanTargets: [ScanTarget] {
    var targets: [ScanTarget] = []
    if handsFreeMenu {
      for item in menuItems where menuEnabled(item) {
        // Asking Gemini sends the conversation off the device, so it gets the moment to
        // take it back like anything said aloud. On the iPad two stray nods opened this
        // list and chose it (2026-11-25).
        let toCloud = item == .different && differentGoesToCloud
        targets.append(ScanTarget(id: item.id, speaks: item.speaks,
                                  confirms: item.speaks || toCloud) { runMenu(item) })
      }
    } else if let page = phrasePage {
      let layout = phraseLayout(page: page)
      for (index, phrase) in layout.items.enumerated() {
        targets.append(ScanTarget(id: phraseID(index, phrase)) {
          phrasePage = nil
          model.speakPhrase(phrase)
        })
      }
      if layout.needsPaging {
        targets.append(ScanTarget(id: "phrase-page", speaks: false) {
          phrasePage = (layout.current + 1) % layout.pages
        })
      }
    } else if !waitingForThem {
      for (index, slot) in slots.enumerated() {
        switch slot {
        case let .reply(reply):
          targets.append(ScanTarget(id: tileID(index, slot)) { model.choose(reply) })
        case let .more(direction):
          targets.append(ScanTarget(id: tileID(index, slot), speaks: false) {
            choosingMore = false
            model.steer(direction)
          })
        case .thinking, .empty:
          break
        }
      }
    }
    if showsFollowUp {
      // Only the question back: a nod says it, a shake passes on it.
      targets.append(ScanTarget(id: Self.followUpSkipID, speaks: false) {
        model.dismissFollowUp()
      })
      return targets
    }
    if usesLadder {
      // Nods and shakes: the tiles one at a time, then the way out, then the tiles again.
      // The buttons at the side are left out. Tried on a device, going past six of them to
      // get back to the replies made every choice long, and a helper can touch them.
      targets.append(ScanTarget(id: Self.ladderBarID, speaks: false, run: ladderBarAction))
      return targets
    }
    // Scanning never leads somewhere it cannot lead back from. Type and Look open a keyboard
    // and the camera, which cannot be operated by scanning, so they are left out.
    let rail = actionButtons.filter { $0.enabled && !Self.leavesScanning.contains($0.key) }
    for action in rail {
      targets.append(ScanTarget(id: "rail-\(action.key)", run: action.run))
    }
    // With "Tap anywhere" the whole screen is the switch, so the Access button cannot be
    // touched directly and has to be in the scan (last) for scanning to be turned off.
    if model.access.method == .tapScan {
      targets.append(ScanTarget(id: "bar-access") { sheet = .access })
    }
    return targets
  }

  /// The tiles that say yes and no, when the other person asked a yes-or-no question. With
  /// both on screen a nod or a shake answers the question straight away.
  private var directAnswers: (yes: String?, no: String?) {
    guard phrasePage == nil, !choosingMore, !handsFreeMenu, !waitingForThem else {
      return (nil, nil)
    }
    var yes: String?
    var no: String?
    // A reply the user gave before ("LAST TIME") goes back in the slot it was picked from,
    // so in a yes-or-no question it can take the YES or NO place. It still answers that way:
    // seen on the iPad, a recalled yes took the YES tile's place and the question could no
    // longer be answered with a nod or a shake.
    let yesNoLayout = Array(model.pendingRoles.prefix(2)) == [.yes, .no]
    for (index, slot) in slots.enumerated() {
      guard case let .reply(reply) = slot else { continue }
      let role = reply.role == .usual && yesNoLayout && index < 2
        ? model.pendingRoles[index] : reply.role
      if role == .yes, yes == nil { yes = tileID(index, slot) }
      if role == .no, no == nil { no = tileID(index, slot) }
    }
    return (yes, no)
  }

  /// True when the tiles on screen answer nothing that was asked: the phrases shown before
  /// anyone has spoken, or replies to a statement. With nods and shakes none of them is put
  /// on offer until a shake asks for it (see `GestureSelection.Targets.waitsForNo`).
  private var waitsForNo: Bool {
    guard usesLadder, !handsFreeMenu, phrasePage == nil, !choosingMore, !showsFollowUp,
          !waitingForThem else { return false }
    return model.showsStarters || model.pendingRoles.first == .react
  }

  /// Changes whenever what can be chosen, or which tiles mean yes and no, changes.
  private var scanKey: [String] {
    let direct = directAnswers
    return scanTargets.map(\.id) + ["yes=\(direct.yes ?? "")", "no=\(direct.no ?? "")",
                                    "waits=\(waitsForNo)", "cloud=\(differentGoesToCloud)"]
  }

  private func syncScanTargets() {
    let direct = directAnswers
    let targets = scanTargets
    let ids = targets.map(\.id)
    // What is in the middle of the screen comes first in the list; the buttons and the way
    // out come after it.
    let replyCount = ids.prefix { !Self.isOutsideTiles($0) }.count
    model.access.setTargets(ids, replyCount: replyCount, yes: direct.yes, no: direct.no,
                            immediate: Set(targets.filter(\.isImmediate).map(\.id)),
                            skip: showsFollowUp ? Self.followUpSkipID : nil,
                            waitsForNo: waitsForNo)
  }

  private static func isOutsideTiles(_ id: String) -> Bool {
    id == ladderBarID || id == followUpSkipID || id.hasPrefix("rail-") || id.hasPrefix("bar-")
  }

  /// Whether choosing this item says something aloud.
  private func speaks(_ id: String) -> Bool {
    scanTargets.first { $0.id == id }?.speaks ?? true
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

  /// The signal just seen and whether it counted. Kept within about thirty characters.
  private var signalFeedback: String? {
    guard let feedback = model.access.feedback else { return nil }
    let method = model.access.method
    let name = feedback.signal == .yes ? method.yesName : method.noName
    return feedback.counted ? "\(name) seen" : "\(name) seen · not now"
  }

  private var feedbackSymbol: String {
    model.access.feedback?.counted == false ? "hourglass" : "checkmark.circle.fill"
  }

  private var feedbackTint: Color {
    model.access.feedback?.counted == true ? Theme.tint(for: .yes) : Theme.scan
  }

  /// One line saying what the two signals do right now.
  private var accessHint: String {
    let method = model.access.method
    guard method.usesFace else { return "Scanning · \(method.title)" }
    // Kept short: the top bar has room for about thirty characters beside the buttons.
    // How to stop it is written on the tile itself, where the user is looking.
    if model.access.pendingID != nil { return "Saying it" }
    if showsFollowUp { return "\(method.yesName): say it · \(method.noName): skip" }
    if model.access.answersDirectly {
      return "\(method.yesName): yes · \(method.noName): no"
    }
    guard let focus = model.access.focusID else {
      // Nothing on offer: the first no offers the first reply, or the way out when the user
      // has just spoken.
      return waitsForNo ? "\(method.noName) to choose a reply"
        : "\(method.noName) for other choices"
    }
    return "\(method.yesName): \(speaks(focus) ? "say it" : "choose") · \(method.noName): next"
  }

  /// True while items are offered one at a time by nod and shake.
  private var offering: Bool {
    usesLadder && !model.access.answersDirectly && model.access.focusID != nil
  }

  /// The items not on offer are faded, so the one that is stands out.
  private func dimmed(_ id: String) -> Bool {
    offering && model.access.focusID != id && model.access.pendingID != id
  }

  private static let dimmedOpacity = 0.4

  /// "Say this? Nod" on the item on offer; "Shake to stop" once it is about to be said.
  private func offerSignal(for id: String) -> String? {
    guard usesLadder else { return nil }
    if model.access.pendingID == id { return SignalBadge.stopCue(model.access.method.noName) }
    guard offering, model.access.focusID == id, model.access.pendingID == nil else { return nil }
    let yes = model.access.method.yesName
    if showsFollowUp { return "Say this too? \(yes)" }
    return speaks(id) ? "Say this? \(yes)" : "\(yes) to choose"
  }

  /// What to make to say this reply: "Nod" on the YES tile and "Shake" on the NO tile while
  /// a yes-or-no question is answered directly, "Say this? Nod" on the reply on offer.
  private func signalName(for reply: Reply, id: String) -> String? {
    guard usesLadder else { return nil }
    if model.access.pendingID == id { return SignalBadge.stopCue(model.access.method.noName) }
    guard model.access.answersDirectly else { return offerSignal(for: id) }
    // By place rather than by label: a "Last time" reply in the YES place is said by a nod
    // too (see `directAnswers`), and the tile must say so.
    let direct = directAnswers
    if id == direct.yes { return model.access.method.yesName }
    if id == direct.no { return model.access.method.noName }
    return nil
  }

  /// Rail buttons that open a screen scanning cannot operate.
  private static let leavesScanning: Set<String> = ["type", "look"]

  private var idleMessage: some View {
    VStack(spacing: 10) {
      Image(systemName: model.listener.state == .listening ? "waveform" : "ear")
        .scaledFont(compact ? 30 : 44, weight: .semibold)
        .symbolEffect(.variableColor.iterative,
                      isActive: model.listener.state == .listening && !reduceMotion)
      Text(model.listener.state == .listening
        ? "Listening for their reply"
        : "Tap Listen to hear their reply")
        .scaledFont(compact ? 18 : 24, weight: .semibold)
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
      // Indigo while on, like Back: red is kept for Help alone.
      RailAction(key: "listen", title: listening ? "Listening" : "Listen",
                 symbol: listening ? "waveform" : "ear",
                 tint: Theme.tint(for: nil),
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
                 prominent: true, animated: false, enabled: true) { model.callForHelp() },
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
