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
      .overlay { calibrationOverlay(gap: gap) }
    }
  }

  /// Setting up pointing: a ring over one corner tile at a time, to face and nod at.
  @ViewBuilder
  private func calibrationOverlay(gap: CGFloat) -> some View {
    if let corner = model.access.calibrationTile {
      GeometryReader { proxy in
        let width = (proxy.size.width - gap) / 2
        let height = (proxy.size.height - gap) / 2
        let x = corner % 2 == 0 ? width / 2 : width + gap + width / 2
        let y = corner < 2 ? height / 2 : height + gap + height / 2
        ZStack {
          RoundedRectangle(cornerRadius: Theme.tileRadius)
            .fill(Theme.background.opacity(0.92))
          VStack(spacing: 14) {
            ZStack {
              Circle().strokeBorder(Theme.scan, lineWidth: 10)
              Circle().fill(Theme.scan).frame(width: 22, height: 22)
            }
            .frame(width: 120, height: 120)
            Text(corner == 0 ? "1 of 2: turn your face toward this corner, then nod"
                 : "2 of 2: now this corner, then nod")
              .font(.title3.weight(.bold))
              .multilineTextAlignment(.center)
            if let problem = model.access.calibrationProblem {
              Text(problem)
                .font(.subheadline)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
            }
            Button("Cancel") { model.access.cancelCalibration() }
              .buttonStyle(.bordered)
          }
          .frame(width: min(width, 360))
          .position(x: x, y: y)
        }
      }
      .transition(.opacity)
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
      + pointableTiles.map { $0 ?? "-" }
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
                            tiles: pointableTiles,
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

  /// The four tiles by position, for pointing with the face: replies, or the kinds on offer
  /// under More. Nothing while saved phrases are shown (six to a page) or nothing is on offer.
  private var pointableTiles: [String?] {
    guard phrasePage == nil, !handsFreeMenu, !waitingForThem else { return [] }
    return slots.enumerated().map { index, slot in
      switch slot {
      case .reply, .more: tileID(index, slot)
      case .thinking, .empty: nil
      }
    }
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
    if model.access.calibrationTile != nil {
      return model.access.calibrationProblem == nil ? "Face the ring and nod" : "Try again, further"
    }
    if model.access.needsFace { return "Face not in view" }
    if model.access.faceTooSteep { return "Bring the screen in front of your face" }
    return nil
  }

  /// What the user is doing right now, as the app sees it: a blink being held, or a signal
  /// just seen and whether it counted. Kept within about thirty characters.
  private var signalFeedback: String? {
    let method = model.access.method
    switch model.access.feedback {
    case .keepClosed: return "Keep your eyes closed…"
    case .openNow: return "Now open your eyes"
    case let .seen(input, counted):
      let name = switch input {
      case .yes: method.yesName
      case .no: method.noName
      case .blink: "Blink"
      }
      return counted ? "\(name) seen" : "\(name) seen · not now"
    case nil: return nil
    }
  }

  private var feedbackSymbol: String {
    switch model.access.feedback {
    case .keepClosed: return "eye.slash.fill"
    case .openNow: return "eye.fill"
    case .seen(_, counted: false): return "hourglass"
    default: return "checkmark.circle.fill"
    }
  }

  private var feedbackTint: Color {
    switch model.access.feedback {
    case .openNow, .seen(_, counted: true): return Theme.tint(for: .yes)
    default: return Theme.scan
    }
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
      let start = method == .blinks ? method.yesName : method.noName
      return waitsForNo ? "\(start) to choose a reply" : "\(start) for other choices"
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

// MARK: - Theme

enum Theme {
  static let background = Color(.systemGroupedBackground)
  static let card = Color(.secondarySystemGroupedBackground)
  static let tileRadius: CGFloat = 30
  /// The Help button and the listening indicator.
  static let alert = Color(red: 0.86, green: 0.18, blue: 0.24)
  /// The scanning highlight: a colour no tile uses, so it reads as "the cursor".
  static let scan = Color(red: 0.98, green: 0.62, blue: 0.04)
  /// The outline of a plain tile or button.
  static let outline = Color(.systemGray3)

  /// True for the roles whose colour carries meaning: green yes and red no are a convention a
  /// partner can point to ("the green one"). Every other tile is a plain card, so colour
  /// keeps meaning something.
  static func isColoured(_ role: SlotRole?) -> Bool {
    role == .yes || role == .no
  }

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
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let increased = contrast == .increased
    RoundedRectangle(cornerRadius: Theme.tileRadius)
      .fill(tint.opacity(increased ? strength / 2 : strength))
      .overlay {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(increased ? tint : tint.opacity(strength * 3.4),
                        lineWidth: increased ? 3 : 2)
      }
  }
}

/// A plain white card with a grey outline: every tile whose colour would carry no meaning.
private struct PlainSurface: View {
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let increased = contrast == .increased
    RoundedRectangle(cornerRadius: Theme.tileRadius)
      .fill(Theme.card)
      .overlay {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(increased ? Color.primary : Theme.outline,
                        lineWidth: increased ? 3 : 1.5)
      }
  }
}

/// The surface of a reply tile: coloured for yes and no, plain for everything else.
private struct RoleSurface: View {
  let role: SlotRole?
  var strength: Double = 0.16

  var body: some View {
    if Theme.isColoured(role) {
      TileSurface(tint: Theme.tint(for: role), strength: strength)
    } else {
      PlainSurface()
    }
  }
}

/// "Yes" or "No" on the tile a nod or a shake says. Other tiles carry no label: the sentence
/// is what the user reads, and "FIRST ONE" or "SOMETHING ELSE" only competed with it. A reply
/// the user gave before keeps "Last time", because it says the words are their own.
private struct RoleBadge: View {
  let role: SlotRole
  let compact: Bool

  static func shows(_ role: SlotRole?) -> Bool {
    Theme.isColoured(role) || role == .usual
  }

  private var title: String {
    switch role {
    case .yes: "Yes"
    case .no: "No"
    default: "Last time"
    }
  }

  var body: some View {
    Label(title, systemImage: role.symbol)
      .scaledFont(compact ? 14 : 18, weight: .bold)
      .foregroundStyle(Theme.isColoured(role) ? Theme.tint(for: role) : .secondary)
  }
}

/// A fixed point size that still follows the user's text size setting.
private struct ScaledFont: ViewModifier {
  @ScaledMetric private var size: CGFloat
  private let weight: Font.Weight

  init(size: CGFloat, weight: Font.Weight) {
    _size = ScaledMetric(wrappedValue: size, relativeTo: size >= 24 ? .title : .body)
    self.weight = weight
  }

  func body(content: Content) -> some View {
    content.font(.system(size: size, weight: weight))
  }
}

extension View {
  /// `.font(.system(size:weight:))` that grows and shrinks with Dynamic Type.
  func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
    modifier(ScaledFont(size: size, weight: weight))
  }
}

private struct ReplyTile: View {
  let reply: Reply
  let compact: Bool
  /// Saved phrases sit six to a page, so their text is set a little smaller.
  var phrase = false
  /// The signal that says this tile ("Nod", "Shake"), shown while it answers directly.
  var signal: String?
  /// True with nods and shakes, where a signal badge can appear on any tile: the space is
  /// kept so the sentence does not jump when "Say this?" or "Shake to stop" arrives.
  var reservesBadge = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(reply.text)
        .scaledFont(compact ? (phrase ? 18 : 22) : (phrase ? 30 : 36), weight: .semibold)
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.6)
        .foregroundStyle(.primary)
        .padding(.horizontal, compact ? 12 : 28)
        .padding(.top, RoleBadge.shows(reply.role) || signal != nil || reservesBadge
          ? (compact ? 30 : 48) : (compact ? 12 : 24))
        .padding(.bottom, compact ? 12 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { RoleSurface(role: reply.role) }
        .overlay(alignment: .topLeading) {
          if let role = reply.role, RoleBadge.shows(role) {
            RoleBadge(role: role, compact: compact)
              .padding(compact ? 10 : 18)
          }
        }
        .overlay(alignment: .topTrailing) {
          if let signal {
            SignalBadge(text: signal,
                        tint: Theme.isColoured(reply.role) ? Theme.tint(for: reply.role)
                          : Theme.tint(for: nil),
                        compact: compact)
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
          .scaledFont(compact ? 28 : 44, weight: .semibold)
        Text("More phrases")
          .scaledFont(compact ? 16 : 24, weight: .semibold)
        Text("Page \(page) of \(of)")
          .scaledFont(compact ? 12 : 15, weight: .semibold)
          .foregroundStyle(.secondary)
      }
      .foregroundStyle(.primary)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(Theme.outline, style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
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
  var signal: String?
  /// True when a fresh set is asked of the cloud model first.
  var goesToCloud = false
  let action: () -> Void

  private var title: String {
    switch intent {
    case .yes: "More ways to say yes"
    case .no: "More ways to say no"
    case .askBack: "More questions to ask"
    case .somethingElse: goesToCloud ? "A fresh set from the cloud" : "A fresh set of replies"
    }
  }

  private var symbol: String {
    guard intent == .somethingElse else { return intent.symbol }
    return goesToCloud ? "cloud" : "arrow.triangle.2.circlepath"
  }

  private var tint: Color { Theme.isColoured(intent.role) ? Theme.tint(for: intent.role) : .primary }

  var body: some View {
    OptionTile(title: title, symbol: symbol, tint: tint, compact: compact, signal: signal,
               action: action)
  }
}

/// A tile that does something other than say a reply: a dashed outline, a symbol and a title.
private struct OptionTile: View {
  let title: String
  let symbol: String
  let tint: Color
  let compact: Bool
  /// The signal that chooses it, shown while it is on offer.
  var signal: String?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: compact ? 8 : 14) {
        Image(systemName: symbol)
          .scaledFont(compact ? 28 : 46, weight: .semibold)
        Text(title)
          .scaledFont(compact ? 18 : 28, weight: .semibold)
          .multilineTextAlignment(.center)
          .minimumScaleFactor(0.6)
      }
      .foregroundStyle(tint)
      .padding()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(tint == .primary ? Theme.outline : tint.opacity(0.6),
                        style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
          .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.tileRadius))
      }
      .overlay(alignment: .topTrailing) {
        if let signal {
          SignalBadge(text: signal, tint: tint == .primary ? Theme.tint(for: nil) : tint,
                      compact: compact)
            .padding(compact ? 8 : 14)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: Theme.tileRadius))
    }
    .buttonStyle(TileButtonStyle())
    .accessibilityLabel(title)
  }
}

/// What to make to choose an item ("Nod", "Say this? Nod"), in a small filled capsule.
private struct SignalBadge: View {
  let text: String
  let tint: Color
  let compact: Bool

  /// "Shake to stop" belongs to the countdown ring, so it takes the ring's colour.
  static func stopCue(_ signal: String) -> String { "\(signal) to stop" }

  private var stops: Bool { text.hasSuffix(" to stop") }

  var body: some View {
    Text(text)
      .scaledFont(compact ? 12 : 16, weight: .heavy)
      .foregroundStyle(.white)
      .padding(.horizontal, compact ? 8 : 12)
      .padding(.vertical, compact ? 3 : 5)
      .background(stops ? Theme.scan : tint, in: Capsule())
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
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .overlay {
        RoundedRectangle(cornerRadius: radius)
          .strokeBorder(Theme.scan, lineWidth: focused && !pending ? 7 : 0)
      }
      .overlay {
        if pending { CountdownRing(radius: radius) }
      }
      // The ring is information and stays; the small zoom is decoration and goes.
      .scaleEffect((focused || pending) && !reduceMotion ? 1.02 : 1)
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
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button(action: action.run) {
      VStack(spacing: compact ? 4 : 8) {
        Image(systemName: action.symbol)
          .scaledFont(compact ? 20 : 30, weight: .semibold)
          .symbolEffect(.variableColor.iterative, isActive: action.animated && !reduceMotion)
        Text(action.title)
          .scaledFont(compact ? 12 : 17, weight: .bold)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
      }
      .foregroundStyle(action.prominent ? Color.white : Color.primary)
      .frame(maxWidth: .infinity, minHeight: compact ? 58 : 104)
      .background(action.prominent ? action.tint : Theme.card,
                  in: RoundedRectangle(cornerRadius: compact ? 16 : 24))
      .overlay {
        if !action.prominent {
          RoundedRectangle(cornerRadius: compact ? 16 : 24)
            .strokeBorder(Theme.outline, lineWidth: 1.5)
        }
      }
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
  /// Why the replies came from where they did; said only when it is not the usual way.
  let reason: RouteReason?
  let onDeviceAvailable: Bool
  /// False when the user has turned the cloud model off.
  let cloudAllowed: Bool
  let refreshing: Bool
  /// Seconds are for demonstrations; where the replies came from is always shown, since it
  /// says whether the conversation left the iPad.
  let showsTiming: Bool
  let compact: Bool

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: symbol)
      Text(title)
      if let why = reason?.explanation, reason != .cloudOff, !compact {
        Text("· \(why)")
          .foregroundStyle(.secondary)
      }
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
    let time = showsTiming ? seconds.map { String(format: " · %.1f s", $0) } ?? "" : ""
    switch source {
    case .onDevice: return "On this device" + time
    case .cloud: return "Cloud" + time
    case nil:
      if onDeviceAvailable { return cloudAllowed ? "On-device ready" : "On-device only" }
      return cloudAllowed ? "Cloud mode" : "Cloud is off"
    }
  }

  /// The cloud was asked first and the device answered: the conversation lines did reach
  /// the cloud, so this must not look like a private, on-device answer.
  private var cloudWasAsked: Bool { reason == .cloudFailed }

  private var symbol: String {
    if cloudWasAsked { return "icloud.slash" }
    switch source {
    case .onDevice: return "lock.shield.fill"
    case .cloud: return "cloud.fill"
    case nil: return onDeviceAvailable ? "lock.shield" : "cloud"
    }
  }

  private var color: Color {
    if cloudWasAsked { return Theme.tint(for: .ask) }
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
  /// True when Write it for me asks Gemini first, so the button can say so.
  var writesInCloud = false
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
            Label(writesInCloud ? "Write it for me · cloud" : "Write it for me",
                  systemImage: writesInCloud ? "cloud" : "lightbulb.fill")
              .font(.title2.weight(.semibold))
              .frame(maxWidth: .infinity, minHeight: 64)
          }
          .buttonStyle(.bordered)
          .tint(Theme.tint(for: .hinted))
          .disabled(isEmpty)
          Text(writesInCloud
            ? "Speak says exactly what you typed. Write it for me sends a word or two, like “morning”, with the last few lines of the conversation to Google's Gemini model, which writes four full sentences to pick from. Words that touch something you keep on this device are written on the iPad instead."
            : "Speak says exactly what you typed. Write it for me turns a word or two, like “morning”, into four full sentences to pick from.")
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
          Label("Suggest replies", systemImage: "text.bubble")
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
