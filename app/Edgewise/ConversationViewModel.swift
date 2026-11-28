import Combine
import Foundation
import SwiftUI

/// Runs one conversation: the other person's remarks, the reply tiles and what the user says.
///
/// Replies are drafted while the other person is still talking; the early tiles are kept only
/// if the finished remark has the same wording and kind, and are replaced otherwise. Picked
/// replies are spoken, and facts are learned from them on the device. Learned facts start
/// device-only, and lines drawn from them are marked so they never reach the cloud. Nods and
/// shakes count only once the remark is finished, the replies are ready and the app is not
/// speaking.
@MainActor
final class ConversationViewModel: ObservableObject {
  @Published private(set) var turns: [Turn] = []
  @Published private(set) var replies: [Reply] = ConversationViewModel.starters
  @Published private(set) var isThinking = false
  @Published private(set) var source: ReplySource?
  @Published private(set) var seconds: Double?
  @Published private(set) var withheldFacts = 0
  /// Why the replies on screen came from where they did.
  @Published private(set) var routeReason: RouteReason?
  @Published private(set) var notice: String?
  @Published private(set) var justLearned: String?
  /// What the other person is saying right now, before they have finished.
  @Published private(set) var liveText: String?
  /// True when the tiles on screen were drafted while the other person was still talking.
  @Published private(set) var preparedEarly = false
  /// True while a newer draft is being made but the current tiles should stay usable.
  @Published private(set) var keepsTilesWhileThinking = false
  /// The roles of the four slots in the request in flight, to label tiles before they fill.
  @Published private(set) var pendingRoles: [SlotRole] = RemarkKind.yesNo.roles
  /// The question back ("Say this too?") offered after a yes-or-no answer given by face.
  @Published private(set) var followUp: Reply?
  private var followUpTask: Task<Void, Never>?
  /// A word or two the user typed; while it is set, the tiles are sentences built on it.
  @Published private(set) var hint: String? {
    didSet { if hint == nil { hintRemark = nil } }
  }
  /// The remark the hint answers (see `HintExpansion.remark(answeredIn:)`).
  private var hintRemark: String?

  /// Recent model requests, newest first, for the Activity screen. Kept in memory only.
  @Published private(set) var activity: [RouteEvent] = []

  let memory = MemoryStore()
  let phrases = PhraseStore()
  /// Sentences the user typed, from which their way of talking is learned.
  let style = StyleStore()
  /// What the user answered to what, so the same answer can be offered again at once.
  let choices = ChoiceStore()
  let speaker = Speaker()
  let engine = ReplyEngine()
  let listener = PartnerListener()
  /// Scanning with a face gesture or a single tap, for people who cannot point.
  let access = ScanAccess()

  /// Bumped on every request so a slow answer cannot overwrite a newer one.
  private var generation = 0
  private var suggestionTask: Task<Void, Never>?
  private var previewTask: Task<Void, Never>?
  /// The replies shown for the remark being answered; see `ShownReplies`.
  private var shown = ShownReplies()
  /// The draft key (`RemarkKind.draftKey`) of the partner text the request in flight is for.
  private var inFlightFor: String?
  /// The draft key of the partner text the tiles on screen were drafted for, if drafted early.
  private var pregeneratedFor: String?
  /// A reply recalled from the user's own history for the remark being answered.
  private var recalled: Reply?
  /// Whether the tiles were drafted with a device-only fact (see `Turn.staysOnDevice`).
  private var repliesDrawOnPrivateFacts = false
  private var cancellables = Set<AnyCancellable>()
  /// Exchanges waiting to be mined for facts once the model is idle.
  private var pendingExchanges: [(partner: String, spoken: String)] = []
  private var memoryTask: Task<Void, Never>?
  /// Clears "what they are saying" if nothing more is heard.
  private var liveWatch: Task<Void, Never>?

  static var starters: [Reply] {
    [
      "Hi, how are you?",
      "Can we talk for a minute?",
      "I'd like to tell you something.",
      "I need help with something.",
    ].map { Reply(text: $0) }
  }

  /// Shown when no model can be reached, so the user is never left without words.
  static var fallbackReplies: [Reply] {
    [
      Reply(text: "Yes.", role: .yes, slot: 0),
      Reply(text: "No.", role: .no, slot: 1),
      Reply(text: "Could you say that again?", role: .ask, slot: 2),
      Reply(text: "Give me a moment.", role: .unsure, slot: 3),
    ]
  }

  static let learnKey = "learnFromConversations"

  init() {
    listener.onPartial = { [weak self] text in self?.partnerSpeaking(text) }
    listener.onFinal = { [weak self] text in self?.partnerSaid(text) }

    // The view observes this model only, so republish changes from the pieces it shows.
    listener.objectWillChange
      .sink { [weak self] _ in self?.objectWillChange.send() }
      .store(in: &cancellables)
    speaker.objectWillChange
      .sink { [weak self] _ in self?.objectWillChange.send() }
      .store(in: &cancellables)
    phrases.objectWillChange
      .sink { [weak self] _ in self?.objectWillChange.send() }
      .store(in: &cancellables)
    access.objectWillChange
      .sink { [weak self] _ in self?.objectWillChange.send() }
      .store(in: &cancellables)
    choices.objectWillChange
      .sink { [weak self] _ in self?.objectWillChange.send() }
      .store(in: &cancellables)
    engine.setStyle(summary: style.summary)

    access.isWindowOpen = { [weak self] in
      guard let self else { return false }
      return !self.isThinking && self.liveText == nil && !self.speaker.isSpeaking
    }

    // Listening pauses while the app speaks and briefly after, so it does not hear itself.
    speaker.$isSpeaking
      .removeDuplicates()
      .sink { [weak self] speaking in
        guard let self else { return }
        if speaking {
          self.listener.setPaused(true)
        } else {
          Task {
            try? await Task.sleep(for: .milliseconds(350))
            if !self.speaker.isSpeaking { self.listener.setPaused(false) }
          }
        }
      }
      .store(in: &cancellables)
  }

  /// The most recent thing to respond to: what the other person said, or a photo's description.
  var lastContext: Turn? {
    turns.last { $0.speaker != .user }
  }

  var lastPartnerText: String? {
    guard let context = lastContext, context.speaker == .partner else { return nil }
    return context.text
  }

  var lastSpokenText: String? {
    guard let last = turns.last, last.speaker == .user else { return nil }
    return last.text
  }

  var learnsFromConversations: Bool {
    UserDefaults.standard.object(forKey: Self.learnKey) as? Bool ?? true
  }

  // MARK: - Listening

  func toggleListening() async {
    if listener.isOn {
      listener.stop()
      speaker.sharesRecordingSession = false
      liveText = nil
    } else {
      speaker.sharesRecordingSession = true
      Task { await engine.prepare() }
      await listener.start()
      if !listener.isOn { speaker.sharesRecordingSession = false }
    }
  }

  /// Shows what the other person has said so far and drafts once it holds still a moment.
  func partnerSpeaking(_ partial: String) {
    let piece = partial.trimmingCharacters(in: .whitespacesAndNewlines)
    // "Oh" or "Mm" alone is not somebody talking and does not close the moment for a nod.
    guard !piece.isEmpty, !RemarkKind.isOnlySounds(piece) else { return }
    let trimmed = continued(piece)
    liveText = trimmed
    previewTask?.cancel()
    // A withdrawn word or a listening error sends no final result, so the live text clears
    // itself after a quiet spell and nods count again.
    liveWatch?.cancel()
    liveWatch = Task { [weak self] in
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled, let self, self.liveText == trimmed else { return }
      self.liveText = nil
      self.continuingRemark = nil
    }
    // Tiles built on the user's own words stay until they are used or dismissed.
    guard hint == nil else { return }
    guard trimmed.split(separator: " ").count >= 3 else { return }
    // Drafting again would change the tiles under a nod that is about to be made.
    if let base = continuingRemark, keepsReplies(for: trimmed, carriedOnFrom: base) { return }
    // Early drafts need the on-device model; like any draft they fall back to Gemini if it fails.
    guard engine.onDeviceAvailable else { return }
    previewTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled, let self else { return }
      guard self.inFlightFor != RemarkKind.draftKey(trimmed),
            self.pregeneratedFor != RemarkKind.draftKey(trimmed) else { return }
      self.suggest(direction: nil, pendingPartner: trimmed)
    }
  }

  /// When the other person's last remark was taken as finished.
  private var partnerRemarkEnded: ContinuousClock.Instant?
  /// The remark that what is being heard now carries on, if it does.
  private var continuingRemark: String?
  /// How soon after a remark more words carry it on rather than start a new one.
  private static let continuationWindow: Duration = .seconds(3)

  /// Whether the replies for `base` still answer it now that more was said.
  private func keepsReplies(for carriedOn: String, carriedOnFrom base: String) -> Bool {
    (!replies.isEmpty || isThinking) && RemarkKind.asksTheSame(carriedOn, as: base)
  }

  /// Joins the text onto the remark it carries on. A pause mid-remark ends a turn too early, so
  /// words soon after a remark, before the user has said anything, carry it on.
  private func continued(_ text: String) -> String {
    if continuingRemark == nil, let last = turns.last, last.speaker == .partner,
       let ended = partnerRemarkEnded, ContinuousClock.now - ended < Self.continuationWindow {
      continuingRemark = last.text
    }
    guard let base = continuingRemark else { return text }
    return base + " " + text
  }

  // MARK: - Input

  /// The other person finished saying something (heard or typed).
  func partnerSaid(_ text: String) {
    let piece = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !piece.isEmpty else { return }
    #if DEBUG
      logHeard(piece)
    #endif
    previewTask?.cancel()
    liveText = nil
    let trimmed = continued(piece)
    continuingRemark = nil
    // "Oh." or "Hmm." from the room is not a remark: the replies on screen stay.
    guard !RemarkKind.isOnlySounds(piece) else { return }
    justLearned = nil
    var carriedOnFrom: String?
    if trimmed != piece, let last = turns.last, last.speaker == .partner {
      carriedOnFrom = last.text
      turns[turns.count - 1] = Turn(speaker: .partner, text: trimmed)
      #if DEBUG
        if logsLiveSession { print("[Live] JOINED: \(trimmed)") }
      #endif
    } else {
      turns.append(Turn(speaker: .partner, text: trimmed))
    }
    partnerRemarkEnded = .now
    clearFollowUp()
    if let carriedOnFrom, hint == nil, keepsReplies(for: trimmed, carriedOnFrom: carriedOnFrom) {
      #if DEBUG
        if logsLiveSession { print("[Live] same question, replies kept") }
      #endif
      return
    }

    // Tiles built on a hint stay through "Take your time." but not under a new question.
    if hint != nil, !replies.isEmpty || isThinking,
       HintExpansion.outlasts(trimmed, builtFor: hintRemark) { return }

    // A few more words can turn a yes-or-no question into a choice ("tea" … "or coffee?").
    let target = RemarkKind.draftKey(trimmed)
    let draftedEarly = pregeneratedFor == target
    let draftingNow = isThinking && inFlightFor == target
    if (draftedEarly && !replies.isEmpty && !isThinking) || draftingNow {
      return
    }
    shown.reset()
    suggest(direction: nil)
  }

  /// Drafts replies about a photo, always in the cloud since the on-device model cannot see
  /// images. The description is kept as text, so later requests can run on the device.
  func lookAt(_ image: UIImage) {
    generation += 1
    let ticket = generation
    suggestionTask?.cancel()
    previewTask?.cancel()
    interruptMemoryWork()
    keepsTilesWhileThinking = false
    isThinking = true
    notice = nil
    liveText = nil
    inFlightFor = nil
    pregeneratedFor = nil
    preparedEarly = false
    hint = nil
    let history = Array(turns.suffix(6))

    suggestionTask = Task {
      do {
        let result = try await engine.suggest(about: image, history: history)
        guard ticket == generation else { return }
        turns.append(Turn(speaker: .scene, text: result.scene))
        replies = result.suggestion.replies
        shown.record(result.suggestion.replies.map(\.text), askedForMore: false)
        source = .cloud
        seconds = result.suggestion.seconds
        withheldFacts = 0
        repliesDrawOnPrivateFacts = false
        routeReason = .photo
        record(.photo, source: .cloud, seconds: result.suggestion.seconds, used: 0, withheld: 0,
               reason: .photo)
        print("[Conversation] photo replies: cloud, \(String(format: "%.1f", result.suggestion.seconds)) s")
      } catch {
        guard ticket == generation else { return }
        print("[Conversation] photo failed: \(ReplyEngine.logged(error))")
        notice = (error as? ReplyEngine.EngineError) == .cloudOff
          ? "Photos need the cloud model, which is turned off."
          : "The photo could not be described. Photos need an internet connection."
      }
      isThinking = false
      scheduleMemoryWork()
    }
  }

  /// The user asked for four replies of one kind, or for a fresh set.
  func steer(_ direction: Direction) {
    if direction == .somethingElse {
      regenerate()
    } else {
      suggest(direction: direction, askedForMore: true)
    }
  }

  /// Asks for a fresh set: one of each kind, or four other sentences on the same hint. The
  /// user has turned the draft down, so the cloud model is asked first for a second opinion.
  func regenerate() {
    suggest(direction: nil, askedForMore: true, hint: hint, askedForDifferent: true)
  }

  /// Drafts four full replies around a word or two the user typed ("morning").
  func expand(_ text: String) {
    guard let cleaned = HintExpansion.clean(text) else { return }
    hintRemark = HintExpansion.remark(answeredIn: turns)
    suggest(direction: nil, hint: cleaned)
  }

  /// Drops the hint and goes back to the usual replies for what was said last.
  func clearHint() {
    guard hint != nil else { return }
    if lastContext != nil {
      suggest(direction: nil)
    } else {
      cancelPending()
      hint = nil
      replies = Self.starters
    }
  }

  /// Whether the tiles are conversation starters, because there is nothing to reply to.
  var showsStarters: Bool {
    lastContext == nil && hint == nil && !isThinking
  }

  /// True when there is something to reply to, so "More" has meaning.
  var canAskForMore: Bool {
    !turns.isEmpty && !isThinking
  }

  /// The user picked a tile.
  func choose(_ reply: Reply) {
    // A hinted sentence can sit in any slot, so it is remembered like a typed reply.
    say(reply.text, slot: reply.role == .hinted ? nil : reply.slot,
        staysOnDevice: Turn.staysOnDevice(picking: reply,
                                          draftedWithPrivateFacts: repliesDrawOnPrivateFacts,
                                          followUp: followUp, after: turns.last))
  }

  /// Speaks typed words as written; typed sentences also teach the app the user's style.
  func speakTyped(_ text: String) {
    say(text, typed: true, staysOnDevice: true)
    style.add(text)
    engine.setStyle(summary: style.summary)
  }

  func forgetStyle() {
    style.clear()
    engine.setStyle(summary: nil)
  }

  /// Speaks a saved phrase, which is not taken as an answer to what was said last.
  func speakPhrase(_ text: String) {
    say(text, isAnswer: false, staysOnDevice: true)
  }

  /// Says the help phrase at once, without touching the conversation or waiting for a model.
  func callForHelp() {
    speaker.speak(PhraseStore.helpPhrase)
  }

  /// Says the user's last sentence again, for a partner who missed it. It is not a new turn.
  func sayAgain() {
    guard let spoken = lastSpokenText else { return }
    speaker.speak(spoken)
  }

  /// Keeps what the user just said as a saved phrase.
  func saveLastSpoken() {
    guard let spoken = lastSpokenText else { return }
    phrases.add(spoken)
  }

  var lastSpokenIsSaved: Bool {
    lastSpokenText.map(phrases.contains) ?? false
  }

  func startOver() {
    cancelPending()
    clearFollowUp()
    turns = []
    replies = Self.starters
    source = nil
    seconds = nil
    withheldFacts = 0
    repliesDrawOnPrivateFacts = false
    routeReason = nil
    notice = nil
    liveText = nil
    hint = nil
    shown.reset()
  }

  // MARK: - Speaking and learning

  /// Speaks the words and records them as the user's turn.
  /// - Parameters:
  ///   - isAnswer: False for words that do not answer the last remark: not recalled or mined.
  ///   - typed: True for typed words, the only ones mined for facts in full.
  private func say(_ text: String, slot: Int? = nil, isAnswer: Bool = true,
                   typed: Bool = false, staysOnDevice: Bool = false) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    speaker.speak(trimmed)
    // Only what is said straight after the other person's remark answers it.
    let answering = isAnswer && turns.last?.speaker == .partner
    #if DEBUG
      if let ended = scriptLineEnded {
        print("[Script] USER: \(trimmed)  (\(Self.seconds(since: ended)) s after they finished)")
        scriptLineEnded = nil
      }
    #endif
    let partner = answering ? lastPartnerText : nil
    if let partner { choices.record(remark: partner, reply: trimmed, slot: slot) }
    recalled = nil
    // The exchange is over, so its tiles must not hold back drafts for the next remark.
    shown.reset()
    hint = nil
    justLearned = nil
    turns.append(Turn(speaker: .user, text: trimmed, staysOnDevice: staysOnDevice))
    // What they say next is a new remark, however soon it comes.
    partnerRemarkEnded = nil
    continuingRemark = nil
    let asksBack = offersQuestionBack(afterSlot: slot, partner: partner)
    let drafted = replies.first { $0.role == .ask }
    cancelPending()
    replies = []
    clearFollowUp()
    if asksBack, let partner {
      writeQuestionBack(remark: partner, answer: trimmed, drafted: drafted)
    }
    notice = nil
    liveText = nil
    if learnsFromConversations, let partner,
       let spoken = FactParser.toMine(trimmed, typed: typed, answering: partner) {
      remember(partner: partner, spoken: spoken)
    }
  }

  /// Whether a yes-or-no question was answered from its YES or NO tile by nod or shake.
  private func offersQuestionBack(afterSlot slot: Int?, partner: String?) -> Bool {
    guard access.isEnabled, access.method.usesFace, access.offersQuestionBack,
          let slot, slot < 2, let partner else {
      return false
    }
    return RemarkKind.classify(partner) == .yesNo
  }

  /// Writes the question back while the answer is being spoken (see `QuestionBack`).
  /// The question drafted with the replies did not know the answer, so it is offered only
  /// without an on-device model, and only if it passes the same checks.
  private func writeQuestionBack(remark: String, answer: String, drafted: Reply?) {
    let ticket = generation
    followUpTask = Task { [weak self] in
      guard let self else { return }
      let started = ContinuousClock.now
      let written = try? await self.engine.questionBack(remark: remark, answer: answer)
      if !Task.isCancelled, self.engine.onDeviceAvailable {
        let took = ContinuousClock.now - started
        self.record(.question, source: .onDevice,
                    seconds: Double(took.components.seconds)
                      + Double(took.components.attoseconds) / 1e18,
                    used: 0, withheld: 0, reason: nil)
      }
      // Something new was said or drafted meanwhile: the offer is out of date.
      guard !Task.isCancelled, ticket == self.generation, self.replies.isEmpty,
            self.turns.last?.speaker == .user, self.turns.last?.text == answer else { return }
      let fallback = self.engine.onDeviceAvailable ? nil : drafted.flatMap {
        QuestionBack.parse($0.text, remark: remark, answer: answer)
      }
      guard let text = written ?? fallback else { return }
      self.followUp = Reply(text: text, role: .ask, slot: drafted?.slot ?? 2)
      #if DEBUG
        if self.logsLiveSession {
          print("[Live] FOLLOW-UP: \(text)\(written == nil ? "  (drafted with the replies)" : "")")
        }
      #endif
    }
  }

  private func clearFollowUp() {
    followUpTask?.cancel()
    followUpTask = nil
    followUp = nil
  }

  /// The user passed on the question back.
  func dismissFollowUp() {
    clearFollowUp()
  }

  /// Queues what the user chose to say for fact mining; unchosen tiles and transcripts never are.
  private func remember(partner: String, spoken: String) {
    // "No." or "Hm." supports no fact, so no model is asked.
    guard engine.canExtractFacts,
          FactParser.isWorthMining(partner: partner, spoken: spoken) else { return }
    pendingExchanges.append((partner, spoken))
    if pendingExchanges.count > 4 { pendingExchanges.removeFirst() }
    scheduleMemoryWork()
  }

  /// Mines queued exchanges at a quiet moment. The on-device model takes one request at a
  /// time, so a reply request cancels mining, which is tried again later.
  private func scheduleMemoryWork() {
    guard memoryTask == nil, !pendingExchanges.isEmpty else { return }
    memoryTask = Task { [weak self] in
      while let self, !Task.isCancelled, !self.pendingExchanges.isEmpty {
        try? await Task.sleep(for: .milliseconds(1500))
        if Task.isCancelled { return }
        if self.isThinking || self.liveText != nil || self.speaker.isSpeaking { continue }

        let exchange = self.pendingExchanges.removeFirst()
        let started = ContinuousClock.now
        let found = try? await self.engine.extractFacts(partner: exchange.partner,
                                                         spoken: exchange.spoken)
        if Task.isCancelled {
          // Interrupted by a reply request: try again at the next quiet moment.
          self.pendingExchanges.insert(exchange, at: 0)
          self.scheduleMemoryWork()
          return
        }
        if found != nil {
          let elapsed = ContinuousClock.now - started
          // Facts are learned by the on-device model only (`ReplyEngine.canExtractFacts`).
          self.record(.memory, source: .onDevice,
                      seconds: Double(elapsed.components.seconds)
                        + Double(elapsed.components.attoseconds) / 1e18,
                      used: 0, withheld: 0, reason: .usual)
        }
        var added: [String] = []
        for fact in found ?? [] {
          // Whatever the app learns starts as device only, whether or not the model marked
          // it private: a small model can forget the mark. The user opens a fact up in Memory.
          if let stored = self.memory.add(fact.text, tier: .deviceOnly) {
            added.append(stored.text)
            #if DEBUG
              if self.logsLiveSession {
                print("[Live] \(PartnerListener.stamp()) learned: \(stored.text)")
              }
            #endif
          }
        }
        if let first = added.first { self.announceLearned(first) }
      }
      self?.memoryTask = nil
    }
  }

  private func interruptMemoryWork() {
    memoryTask?.cancel()
    memoryTask = nil
  }

  /// Shows what was learned until the next remark or reply, or for 20 seconds at most.
  private func announceLearned(_ text: String) {
    withAnimation { justLearned = text }
    Task {
      try? await Task.sleep(for: .seconds(20))
      if justLearned == text { withAnimation { justLearned = nil } }
    }
  }

  // MARK: - Suggestions

  /// Drafts replies, from `pendingPartner` while the other person is still talking.
  /// `askedForMore` is true only when the user asked for another set, not for a redraft
  /// because the other person kept talking. With a `hint`, all four replies are built on it.
  private func suggest(direction: Direction?, pendingPartner: String? = nil,
                       askedForMore: Bool = false, hint: String? = nil,
                       askedForDifferent: Bool = false) {
    generation += 1
    let ticket = generation
    suggestionTask?.cancel()
    interruptMemoryWork()
    clearFollowUp()
    // Drafted tiles for this remark that stay if a request for another set brings nothing.
    // The request leaves their source, timing, route reason and early mark alone.
    let earlier = (askedForMore || hint != nil) && !isThinking && source != nil
      && !replies.isEmpty
      ? (replies: replies, recalled: recalled, roles: pendingRoles, hint: self.hint,
         hintRemark: hintRemark, drawsOnPrivateFacts: repliesDrawOnPrivateFacts,
         context: lastContext?.id)
      : nil
    // Any draft without a hint ends the hint: the tiles are the model's guesses again.
    self.hint = hint
    // Early tiles stay usable while the final wording is checked, instead of spinners.
    keepsTilesWhileThinking = preparedEarly && !replies.isEmpty && !askedForMore && hint == nil
    let kind = remarkKind(pendingPartner: pendingPartner)
    pendingRoles = ReplyRequest.roles(for: kind, direction: direction, isHint: hint != nil)

    // A remembered answer to a similar remark shows at once, unless the user asked for more.
    let remark = pendingPartner ?? lastPartnerText
    if askedForMore || hint != nil {
      recalled = nil
    } else if let remark, let choice = choices.recall(for: remark) {
      let tile = ChoiceRecall.tile(for: choice)
      if recalled?.text != tile.text {
        record(.recall, source: .onDevice, seconds: 0, used: 0, withheld: 0, reason: nil)
      }
      recalled = tile
    } else {
      recalled = nil
    }

    if !keepsTilesWhileThinking { replies = ChoiceRecall.merge(recalled: recalled, with: []) }
    isThinking = true
    notice = nil

    let history = Array(turns.suffix(6))
    let partnerText = pendingPartner ?? lastContext?.text ?? ""
    // A hint can name a topic ("Emily"), so it counts when picking facts.
    let facts = memory.relevant(to: [partnerText, hint ?? ""].joined(separator: " "))
    // Asked of every fact: the limit on relevant facts can leave out the one a hint names.
    let hintNamesPrivateFact = hint.map {
      FactRanker.namesDeviceOnlyFact($0, in: memory.facts)
    } ?? false
    let avoid = shown.toAvoid(askedForMore: askedForMore)
    // Replies drafted from a private fact or hint are never named to the cloud, even once the
    // hint is gone.
    let avoidDrawsOnPrivateFacts = askedForMore && shown.drawOnPrivateFacts
    // Assume the worst until the draft is back: a tile can be picked while others are written.
    // With the cloud off the device sees every line, private ones included.
    let mayDrawOnPrivateFacts = hintNamesPrivateFact || facts.contains { $0.tier == .deviceOnly }
      || !engine.cloudAllowed && (avoidDrawsOnPrivateFacts || history.contains { $0.staysOnDevice })
    repliesDrawOnPrivateFacts = keepsTilesWhileThinking
      ? repliesDrawOnPrivateFacts || mayDrawOnPrivateFacts : mayDrawOnPrivateFacts
    let hintAnswers = hint == nil ? nil : hintRemark
    inFlightFor = RemarkKind.draftKey(partnerText)

    suggestionTask = Task {
      do {
        let suggestion = try await engine.suggest(
          history: history, pendingPartner: pendingPartner, kind: kind,
          direction: direction, hint: hint, askedForDifferent: askedForDifferent,
          facts: facts, hintNamesPrivateFact: hintNamesPrivateFact, hintAnswers: hintAnswers,
          avoid: avoid, avoidDrawsOnPrivateFacts: avoidDrawsOnPrivateFacts
        ) { [weak self] partial in
          guard let self, ticket == self.generation else { return }
          self.keepsTilesWhileThinking = false
          self.replies = ChoiceRecall.merge(recalled: self.recalled, with: partial)
        }
        guard ticket == generation else { return }
        replies = ChoiceRecall.merge(recalled: recalled, with: suggestion.replies)
        // Shown replies are named in the next cloud request for different ones, so a recalled
        // reply, the user's own sentence, is left out.
        shown.record(suggestion.replies.map(\.text), askedForMore: askedForMore,
                     drawOnPrivateFacts: suggestion.drawsOnPrivateFacts)
        source = suggestion.source
        seconds = suggestion.seconds
        withheldFacts = suggestion.withheldFacts
        repliesDrawOnPrivateFacts = suggestion.drawsOnPrivateFacts
        routeReason = suggestion.reason
        pregeneratedFor = pendingPartner.map(RemarkKind.draftKey)
        preparedEarly = pendingPartner != nil
        record(.replies, source: suggestion.source, seconds: suggestion.seconds,
               used: suggestion.factsUsed, withheld: suggestion.withheldFacts,
               reason: suggestion.reason)
        // No conversation content in logs: only where the answer came from and how fast.
        print("[Conversation] replies: \(suggestion.source == .onDevice ? "on-device" : "cloud"), \(String(format: "%.1f", suggestion.seconds)) s, early: \(pendingPartner != nil), private facts withheld: \(suggestion.withheldFacts), reason: \(suggestion.reason.rawValue)")
      } catch {
        guard ticket == generation else { return }
        print("[Conversation] suggestion failed: \(ReplyEngine.logged(error))")
        let cloudOff = (error as? ReplyEngine.EngineError) == .cloudOff
        if let earlier, !cloudOff, earlier.context == lastContext?.id {
          replies = earlier.replies
          recalled = earlier.recalled
          pendingRoles = earlier.roles
          self.hint = earlier.hint
          hintRemark = earlier.hintRemark
          repliesDrawOnPrivateFacts = earlier.drawsOnPrivateFacts
          notice = "No new replies this time. These are the ones from before."
        } else {
          replies = ChoiceRecall.merge(recalled: recalled, with: Self.fallbackReplies)
          source = nil
          seconds = nil
          withheldFacts = 0
          repliesDrawOnPrivateFacts = false
          routeReason = nil
          pregeneratedFor = nil
          preparedEarly = false
          self.hint = nil
          notice = cloudOff
            ? "The on-device model could not draft replies and the cloud is turned off. Showing quick phrases."
            : "No model could draft replies. Showing quick phrases."
        }
      }
      isThinking = false
      keepsTilesWhileThinking = false
      inFlightFor = nil
      scheduleMemoryWork()
    }
  }

  private func record(_ kind: RouteEvent.Kind, source: ReplySource, seconds: Double,
                      used: Int, withheld: Int, reason: RouteReason?) {
    activity.insert(RouteEvent(kind: kind, source: source, seconds: seconds,
                               factsUsed: max(used, 0), factsWithheld: withheld,
                               reason: reason), at: 0)
    if activity.count > 60 { activity.removeLast(activity.count - 60) }
  }

  /// The kind of remark being answered, from the other person's words or a photo.
  private func remarkKind(pendingPartner: String?) -> RemarkKind {
    if let pendingPartner { return RemarkKind.classify(pendingPartner) }
    guard let context = lastContext else { return .statement }
    return context.speaker == .scene ? .scene : RemarkKind.classify(context.text)
  }

  func forgetChoices() {
    choices.clear()
    recalled = nil
  }

  private func cancelPending() {
    generation += 1
    suggestionTask?.cancel()
    previewTask?.cancel()
    isThinking = false
    keepsTilesWhileThinking = false
    inFlightFor = nil
    pregeneratedFor = nil
    preparedEarly = false
  }

  #if DEBUG
    /// When the scripted other person finished the line being answered.
    var scriptLineEnded: ContinuousClock.Instant?
    /// Whether a `-live` session prints what is heard.
    var logsLiveSession = false

    /// Shows a canned, fictional screen for design review without calling any model. Started
    /// with `-snapshot <name>`.
    func loadSnapshot(_ name: String) {
      let question = "Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?"
      let drafted = [
        Reply(text: "Let's go to the game.", role: .first, slot: 0),
        Reply(text: "I'd rather have lunch at home.", role: .second, slot: 1),
        Reply(text: "What time does it start?", role: .ask, slot: 2),
        Reply(text: "Can we do both?", role: .neither, slot: 3),
      ]
      switch name {
      case "replies", "type", "theirwords":
        turns = [Turn(speaker: .partner, text: question)]
        replies = drafted
        source = .onDevice
        seconds = 1.2
        preparedEarly = true
      case "private":
        turns = [Turn(speaker: .partner, text: "How are you feeling this afternoon? Did you take your medicine?")]
        replies = [
          Reply(text: "Yes, I took it.", role: .yes, slot: 0),
          Reply(text: "Not yet. Can you bring it?", role: .no, slot: 1),
          Reply(text: "Is it time for the next one?", role: .ask, slot: 2),
          Reply(text: "I'm not sure. Let me think.", role: .unsure, slot: 3),
        ]
        source = .cloud
        seconds = 2.1
        withheldFacts = 2
      case "live":
        turns = [Turn(speaker: .user, text: "Hi, how are you?")]
        liveText = "Emily called. Do you want to go to the Mariners"
        replies = drafted
        source = .onDevice
        seconds = 1.1
        preparedEarly = true
      case "spoken":
        turns = [Turn(speaker: .partner, text: question),
                 Turn(speaker: .user, text: "Let's go to the game.")]
        replies = []
        source = .onDevice
        seconds = 1.2
        justLearned = "Likes going to Mariners games."
      case "thinking":
        turns = [Turn(speaker: .partner, text: question)]
        replies = []
        isThinking = true
      case "photo":
        turns = [Turn(speaker: .scene, text: "A cafe menu with soups, sandwiches and a list of teas.")]
        replies = [
          "I'd like the tomato soup, please.",
          "Which tea do you recommend?",
          "Can we share a sandwich?",
          "Does the soup come with bread?",
        ].map { Reply(text: $0) }
        source = .cloud
        seconds = 2.4
      case "news":
        turns = [Turn(speaker: .partner, text: "The insurance company denied the wheelchair again.")]
        replies = [
          Reply(text: "That's so frustrating.", role: .react, slot: 0),
          Reply(text: "I'm really upset about this.", role: .feel, slot: 1),
          Reply(text: "What reason did they give?", role: .ask, slot: 2),
          Reply(text: "Let's appeal it tomorrow.", role: .next, slot: 3),
        ]
        source = .onDevice
        seconds = 0.9
      case "open":
        turns = [Turn(speaker: .partner, text: "What do you want for dinner?")]
        replies = [
          Reply(text: "Something light, maybe soup.", role: .answer, slot: 0),
          Reply(text: "Pizza sounds good.", role: .answer, slot: 1),
          Reply(text: "What do we have at home?", role: .ask, slot: 2),
          Reply(text: "I don't know yet.", role: .unsure, slot: 3),
        ]
        source = .onDevice
        seconds = 1.0
      case "recall":
        turns = [Turn(speaker: .partner, text: "Did you take your medicine?")]
        replies = [
          Reply(text: "Yes, after lunch.", role: .usual, slot: 0),
          Reply(text: "No, I forgot.", role: .no, slot: 1),
          Reply(text: "Is it time for the next one?", role: .ask, slot: 2),
          Reply(text: "I'm not sure.", role: .unsure, slot: 3),
        ]
        source = .onDevice
        seconds = 0.8
      case "nod":
        turns = [Turn(speaker: .partner, text: "Did you take your medicine?")]
        replies = [
          Reply(text: "Yes, I took it.", role: .yes, slot: 0),
          Reply(text: "Not yet. Can you bring it?", role: .no, slot: 1),
          Reply(text: "Is it time for the next one?", role: .ask, slot: 2),
          Reply(text: "I'm not sure.", role: .unsure, slot: 3),
        ]
        source = .onDevice
        seconds = 1.0
        access.showPendingForSnapshot("tile-0|Yes, I took it.")
      case "ladder":
        // Not a yes-or-no question: one reply at a time asks "Say this?", the second one now.
        turns = [Turn(speaker: .partner, text: question)]
        replies = drafted
        source = .onDevice
        seconds = 1.0
        access.showOfferForSnapshot("tile-1|I'd rather have lunch at home.")
      case "menu":
        // Behind "None of these": other replies, asking for a yes-or-no question, phrases, Help.
        turns = [Turn(speaker: .partner, text: "What would you like to watch tonight?")]
        replies = drafted
        source = .onDevice
        seconds = 1.0
        access.showOfferForSnapshot("menu-yesNo")
      case "hint":
        turns = [Turn(speaker: .partner, text: "Do you want to come to the clinic with me tomorrow?")]
        hint = "morning"
        replies = [
          Reply(text: "Can we go in the morning?", role: .hinted, slot: 0),
          Reply(text: "Morning works better for me.", role: .hinted, slot: 1),
          Reply(text: "I get tired later, so morning please.", role: .hinted, slot: 2),
          Reply(text: "Is a morning appointment possible?", role: .hinted, slot: 3),
        ]
        source = .onDevice
        seconds = 1.1
      case "activity":
        activity = [
          RouteEvent(kind: .replies, source: .onDevice, seconds: 1.2, factsUsed: 3, factsWithheld: 0),
          RouteEvent(kind: .memory, source: .onDevice, seconds: 0.9, factsUsed: 0, factsWithheld: 0),
          RouteEvent(kind: .replies, source: .cloud, seconds: 2.1, factsUsed: 1, factsWithheld: 2),
          RouteEvent(kind: .photo, source: .cloud, seconds: 2.4, factsUsed: 0, factsWithheld: 0),
          RouteEvent(kind: .replies, source: .onDevice, seconds: 1.4, factsUsed: 2, factsWithheld: 0),
        ]
      default:
        break
      }
    }
  #endif

}
