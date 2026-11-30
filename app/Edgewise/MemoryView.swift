import SwiftUI

/// Everything the app remembers, and the recent model requests for replies, photos and facts.
///
/// Memory: each fact can be deleted or moved between "stays on this device" and "may be
/// shared with the cloud model". Activity: one line per model request, saying where it ran
/// and what was held back, so "what left the device" is something the user can check rather
/// than take on trust.
struct MemoryView: View {
  @ObservedObject var store: MemoryStore
  @ObservedObject var phrases: PhraseStore
  @ObservedObject var style: StyleStore
  @ObservedObject var choices: ChoiceStore
  let activity: [RouteEvent]
  let onDeviceAvailable: Bool
  let onForgetStyle: () -> Void
  let onForgetChoices: () -> Void
  /// Called after the cloud switch is flipped, so the model session can be restarted.
  let onCloudSettingChanged: () -> Void

  @Environment(\.dismiss) private var dismiss
  @AppStorage(ConversationViewModel.learnKey) private var learns = true
  @AppStorage(ReplyEngine.cloudKey) private var cloudAllowed = true
  @AppStorage("showRouteDetails") private var showRouteDetails = false
  @State private var tab: Tab
  @State private var draft = ""

  private enum Tab: String, CaseIterable, Identifiable {
    case memory = "Memory"
    case activity = "Activity"
    var id: String { rawValue }
  }

  init(store: MemoryStore, phrases: PhraseStore, style: StyleStore, choices: ChoiceStore,
       activity: [RouteEvent], onDeviceAvailable: Bool,
       onForgetStyle: @escaping () -> Void, onForgetChoices: @escaping () -> Void,
       onCloudSettingChanged: @escaping () -> Void) {
    self.store = store
    self.phrases = phrases
    self.style = style
    self.choices = choices
    self.activity = activity
    self.onDeviceAvailable = onDeviceAvailable
    self.onForgetStyle = onForgetStyle
    self.onForgetChoices = onForgetChoices
    self.onCloudSettingChanged = onCloudSettingChanged
    var initial = Tab.memory
    #if DEBUG
      if Snapshot.requested == "activity" || RemoteControl.opensActivity { initial = .activity }
    #endif
    _tab = State(initialValue: initial)
  }

  private var deviceOnly: [MemoryFact] { store.facts.filter { $0.tier == .deviceOnly } }
  private var shareable: [MemoryFact] { store.facts.filter { $0.tier == .shareable } }

  var body: some View {
    NavigationStack {
      Group {
        switch tab {
        case .memory: memoryList
        case .activity: activityList
        }
      }
      .navigationTitle(tab.rawValue)
      .navigationBarTitleDisplayMode(.inline)
      #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: RemoteControl.showActivityTab)) { _ in
          tab = .activity
        }
      #endif
      .toolbar {
        ToolbarItem(placement: .principal) {
          Picker("View", selection: $tab) {
            ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
          }
          .pickerStyle(.segmented)
          .frame(maxWidth: 280)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
  }

  // MARK: - Memory

  private var memoryList: some View {
    ScrollViewReader { proxy in
      factList
      #if DEBUG
        .task {
          guard RemoteControl.showsNewestFact, let newest = store.facts.last else { return }
          try? await Task.sleep(for: .milliseconds(500))
          withAnimation { proxy.scrollTo(newest.id, anchor: .center) }
        }
      #endif
    }
  }

  private var factList: some View {
    List {
      Section {
        HStack(spacing: 12) {
          TierCard(title: "Stays on this device", count: deviceOnly.count, symbol: "lock.fill",
                   tint: Theme.tint(for: .yes),
                   detail: "Only the on-device model ever reads these.")
          TierCard(title: "May go to the cloud", count: shareable.count, symbol: "cloud.fill",
                   tint: Theme.tint(for: .ask),
                   detail: "Included when the cloud model drafts a reply.")
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      }

      Section {
        Toggle("Learn from my conversations", isOn: $learns)
      } footer: {
        Text(onDeviceAvailable
          ? "Facts are picked out by the on-device model, only from what you choose to say. Transcripts are never kept. Every new fact stays on this device until you allow it to go to the cloud."
          : "This device has no on-device model, so no facts are learned from conversations. Facts you add here are stored only on this device, and each starts as device only until you allow it.")
      }

      factSection("Stays on this device", facts: deviceOnly, moveTitle: "Allow cloud",
                  moveSymbol: "cloud", moveTint: Theme.tint(for: .ask))
      factSection("May go to the cloud", facts: shareable, moveTitle: "Keep on device",
                  moveSymbol: "lock.fill", moveTint: Theme.tint(for: .yes))

      Section {
        HStack {
          TextField("Add a fact about yourself", text: $draft)
            .onSubmit(addDraft)
          Button("Add", action: addDraft)
            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      } footer: {
        Text("Facts you add start as device only.")
      }

      Section {
        if choices.choices.isEmpty {
          Text("Nothing yet. Each reply you give is remembered with what it answered.")
            .foregroundStyle(.secondary)
        }
        ForEach(choices.recent) { choice in
          VStack(alignment: .leading, spacing: 3) {
            Text(choice.reply)
              .font(.body.weight(.semibold))
            Text("to: \(choice.remark)\(choice.count > 1 ? "  ·  \(choice.count) times" : "")")
              .font(.footnote)
              .foregroundStyle(.secondary)
              .lineLimit(2)
          }
          .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
              choices.remove(choice)
            } label: {
              Label("Delete", systemImage: "trash")
            }
          }
        }
        if !choices.choices.isEmpty {
          Button("Forget all \(choices.choices.count) replies", role: .destructive,
                 action: onForgetChoices)
        }
      } header: {
        Text("What you said before")
      } footer: {
        Text("When someone says something close to what you have answered before, your answer comes back at once as a LAST TIME tile, without asking any model. These stay on this device and are never sent anywhere.")
      }

      Section {
        if let summary = style.summary {
          Text(summary
            .replacingOccurrences(of: "How the user talks: ", with: "")
            .replacingOccurrences(of: " Write replies the same way.", with: "")
            .replacingOccurrences(of: "; ", with: ", "))
          Button("Forget how I talk", role: .destructive, action: onForgetStyle)
        } else {
          Text("Not enough yet. \(style.samples.count) of \(StyleProfile.minimumSamples) typed sentences so far.")
            .foregroundStyle(.secondary)
        }
      } header: {
        Text("How you talk")
      } footer: {
        Text("Learned only from sentences you type with Type, so replies can be drafted your way. The sentences stay on this device. The cloud model is given only the description above, never your words.")
      }

      Section {
        if phrases.phrases.isEmpty {
          Text("No saved phrases.")
            .foregroundStyle(.secondary)
        }
        ForEach(phrases.phrases, id: \.self) { phrase in
          Text(phrase)
        }
        .onDelete { phrases.remove(at: $0) }
      } header: {
        Text("Saved phrases")
      } footer: {
        Text("Spoken exactly as stored, with no model involved. Swipe to delete. To save a new one, tap the star next to something you just said.")
      }

      if store.facts.isEmpty {
        Section {
          Button("Load a sample profile") { store.loadSampleProfile() }
        } footer: {
          Text("Adds a fictional user so you can try the app.")
        }
      }
    }
  }

  private func factSection(_ title: String, facts: [MemoryFact], moveTitle: String,
                           moveSymbol: String, moveTint: Color) -> some View {
    Section(title) {
      if facts.isEmpty {
        Text("Nothing here yet.")
          .foregroundStyle(.secondary)
      }
      ForEach(facts) { fact in
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 3) {
            Text(fact.text)
            Text(origin(of: fact))
              .font(.footnote)
              .foregroundStyle(.secondary)
          }
          .accessibilityElement(children: .combine)
          Spacer(minLength: 8)
          Button {
            store.toggleTier(of: fact)
          } label: {
            Label(moveTitle, systemImage: moveSymbol)
              .font(.footnote.weight(.semibold))
              .frame(minHeight: 30)
          }
          .buttonStyle(.bordered)
          .tint(moveTint)
        }
        .swipeActions(edge: .trailing) {
          Button(role: .destructive) {
            store.remove(fact)
          } label: {
            Label("Delete", systemImage: "trash")
          }
        }
      }
    }
  }

  /// "Learned today", "Added 3 days ago", "Added in October": wording that stays true as
  /// time passes.
  private func origin(of fact: MemoryFact) -> String {
    let verb = store.isLearned(fact) ? "Learned" : "Added"
    // The sentence is in the app's language, so the date is too, whatever the device's.
    let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    let calendar = Calendar.current
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: fact.createdAt),
                                       to: calendar.startOfDay(for: .now)).day ?? 0
    if days < 7 {
      let formatter = RelativeDateTimeFormatter()
      formatter.locale = locale
      formatter.dateTimeStyle = .named
      formatter.formattingContext = .middleOfSentence
      return "\(verb) \(formatter.localizedString(from: DateComponents(day: -max(days, 0))))"
    }
    let style = calendar.isDate(fact.createdAt, equalTo: .now, toGranularity: .year)
      ? Date.FormatStyle().month(.wide) : Date.FormatStyle().month(.wide).year()
    return "\(verb) in \(fact.createdAt.formatted(style.locale(locale)))"
  }

  /// Says exactly what the switch changes, in the state it is in now.
  private var cloudFooter: String {
    if !onDeviceAvailable {
      return cloudAllowed
        ? "This device has no on-device model, so replies are drafted by Google's Gemini model: what is said on both sides and the facts you allowed are sent to it."
        : "Off: nothing is sent to a cloud model. This device has no on-device model, so no replies can be drafted. Saved phrases and typing still work."
    }
    return cloudAllowed
      ? "On: replies are drafted on this device first. Google's Gemini model is used when you ask for different replies, when you type a word or two for a reply, when you take a photo with Look, and when the on-device model cannot answer. It is sent the last few lines of the conversation and the facts you allowed. Facts kept on this device are never sent. Each set of replies says where it was written and why."
      : "Off: nothing is sent to a cloud model. If the on-device model cannot draft a reply you get quick phrases instead, and Look is unavailable."
  }

  private func addDraft() {
    // Facts typed by hand start as device only; the user can open them up with one tap.
    store.add(draft, tier: .deviceOnly, learned: false)
    draft = ""
  }

  // MARK: - Activity

  private var activityList: some View {
    // A request that asked the cloud first counts as cloud even when the device answered:
    // it did leave the iPad.
    let onDevice = activity.filter { $0.source == .onDevice && $0.reason != .cloudFailed }.count
    let cloud = activity.count - onDevice
    return List {
      Section {
        HStack(spacing: 12) {
          TierCard(title: "On this device", count: onDevice, symbol: "lock.shield.fill",
                   tint: Theme.tint(for: .yes), detail: "Requests that never left it.")
          TierCard(title: "In the cloud", count: cloud, symbol: "cloud.fill",
                   tint: Theme.tint(for: .ask), detail: "Requests sent to Gemini.")
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      } footer: {
        Text("Where replies, photo descriptions and learned facts ran since the app was opened. No conversation text is kept in this list, and it is cleared when the app closes.")
      }

      Section {
        Toggle("Use the cloud model", isOn: $cloudAllowed)
          .onChange(of: cloudAllowed) { _, _ in onCloudSettingChanged() }
      } footer: {
        Text(cloudFooter)
      }

      Section {
        Toggle("Show timing on the main screen", isOn: $showRouteDetails)
      } footer: {
        Text("Adds how long each set of replies took, and whether it was ready before the other person finished. Each set of replies shows where it came from.")
      }

      Section {
        if activity.isEmpty {
          Text("Nothing yet. Requests appear here as you talk.")
            .foregroundStyle(.secondary)
        }
        ForEach(activity) { event in
          ActivityRow(event: event)
        }
      }
    }
  }
}

private struct TierCard: View {
  let title: String
  let count: Int
  let symbol: String
  let tint: Color
  let detail: String

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Image(systemName: symbol)
        Spacer()
        Text("\(count)")
          .font(.title.weight(.bold))
      }
      .foregroundStyle(tint)
      Text(title)
        .font(.subheadline.weight(.semibold))
      Text(detail)
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    .accessibilityElement(children: .combine)
  }
}

private struct ActivityRow: View {
  let event: RouteEvent

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: event.reason == .cloudFailed ? "icloud.slash"
        : event.source == .onDevice ? "lock.shield.fill" : "cloud.fill")
        .font(.title3)
        .foregroundStyle(event.source == .onDevice && event.reason != .cloudFailed
          ? Theme.tint(for: .yes) : Theme.tint(for: .ask))
        .frame(width: 30)
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.body.weight(.semibold))
        Text(detail)
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      Text(event.date, style: .time)
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .combine)
  }

  private var place: String {
    event.source == .onDevice ? "on this device" : "in the cloud"
  }

  private var title: String {
    switch event.kind {
    case .replies: "Replies drafted \(place)"
    case .photo: "Photo described \(place)"
    case .memory: "Memory updated \(place)"
    case .recall: "Reply recalled from your history"
    case .question: "Question drafted \(place)"
    }
  }

  private var detail: String {
    var parts = [String(format: "%.1f s", event.seconds)]
    switch event.kind {
    case .replies:
      if event.source == .cloud || event.reason == .privateFacts
        || event.reason == .cloudFailed,
        let why = event.reason?.explanation {
        parts.append(why)
      }
      if event.factsUsed > 0 {
        parts.append("used \(event.factsUsed) remembered \(event.factsUsed == 1 ? "fact" : "facts")")
      }
      if event.factsWithheld > 0 {
        parts.append("\(event.factsWithheld) private \(event.factsWithheld == 1 ? "fact" : "facts") stayed here")
      }
    case .photo:
      parts.append("photo sent, no remembered facts sent")
    case .memory, .question:
      break
    case .recall:
      return "no model used"
    }
    return parts.joined(separator: " · ")
  }
}
