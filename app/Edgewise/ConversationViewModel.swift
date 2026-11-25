import Combine
import Foundation
import SwiftUI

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
  /// What each of the four slots will hold for the request in flight, so the screen can
  /// label the tiles before the replies arrive.
  @Published private(set) var pendingRoles: [SlotRole] = RemarkKind.yesNo.roles
  /// After a yes-or-no question was answered with a nod or a shake: the question back that
  /// was drafted with the answer, offered once more ("Say this too?"). Before the answer a
  /// nod and a shake both answer the question, so the question back cannot be chosen then.
  @Published private(set) var followUp: Reply?
  private var followUpTask: Task<Void, Never>?
  /// A word or two the user typed for what they mean. While it is set, the tiles on screen
  /// are full sentences built on it rather than the model's own guesses.
  @Published private(set) var hint: String?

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
  /// The replies on screen for the remark being answered. Only a set the user asks for
  /// ("More") avoids them; see `ShownReplies`.
  private var shown = ShownReplies()
  /// The draft key (see `draftKey`) of the partner text the request in flight was started for.
  private var inFlightFor: String?
  /// The draft key of the partner text the tiles on screen were drafted for, if drafted early.
  private var pregeneratedFor: String?
  /// A reply recalled from the user's own history for the remark being answered.
  private var recalled: Reply?
  /// True when the replies on screen were drafted with a device-only fact in the request, so
  /// the one that is said stays out of later requests to the cloud (`Turn.staysOnDevice`).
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

    // Nods and blinks count only once the other person has finished and the replies are
    // ready: a nod while listening is not an answer, and neither is one made while replies
    // are being written or the app itself is speaking. Read at the moment a signal arrives.
    access.isWindowOpen = { [weak self] in
      guard let self else { return false }
      return !self.isThinking && self.liveText == nil && !self.speaker.isSpeaking
    }

    // Do not transcribe the app's own voice: mute the microphone feed while speaking and for
    // a moment after, so the tail of the speech is not heard as the partner.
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

  /// The other person is mid-sentence. Show what has been heard and start drafting replies
  /// once the text has held still for a moment.
  func partnerSpeaking(_ partial: String) {
    let piece = partial.trimmingCharacters(in: .whitespacesAndNewlines)
    // "Oh" or "Mm" alone is not somebody talking: it changes nothing on screen and does not
    // close the moment for a nod. (More words may follow, and then they count.)
    guard !piece.isEmpty, !RemarkKind.isOnlySounds(piece) else { return }
    let trimmed = continued(piece)
    liveText = trimmed
    previewTask?.cancel()
    // A noise can be heard as a word that is then withdrawn, and listening can stop with an
    // error; neither sends a final result. Without this the screen kept saying "They're
    // saying" and nods stopped counting until the next full sentence.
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
    // Words that carry the remark on without changing what is asked leave the replies as
    // they are: drafting again would change the tiles under a nod that is about to be made.
    if let base = continuingRemark, keepsReplies(for: trimmed, carriedOnFrom: base) { return }
    // Drafting from half a sentence is what the on-device model is for. Without it every
    // draft is a request to the cloud, and those are made once, for the finished remark.
    guard engine.onDeviceAvailable else { return }
    previewTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled, let self else { return }
      guard self.inFlightFor != Self.draftKey(trimmed),
            self.pregeneratedFor != Self.draftKey(trimmed) else { return }
      self.suggest(direction: nil, pendingPartner: trimmed)
    }
  }

  /// When the other person's last remark was taken as finished.
  private var partnerRemarkEnded: ContinuousClock.Instant?
  /// The remark that what is being heard now carries on, if it does.
  private var continuingRemark: String?
  /// How soon after a remark more words carry it on rather than start a new one.
  private static let continuationWindow: Duration = .seconds(3)

  /// A pause in the middle of a remark ends the turn too early. On the iPad "Do you want the
  /// lights off, … or a little on?" was heard as two remarks and only the second half was
  /// answered; "Hi! … Did you sleep well?" was split the same way. Words that start within a
  /// moment of the last remark, before the user has said anything, carry it on.
  /// True when replies for `base` are on screen (or being written) and still answer it now
  /// that more was said (see `RemarkKind.asksTheSame`).
  private func keepsReplies(for carriedOn: String, carriedOnFrom base: String) -> Bool {
    (!replies.isEmpty || isThinking) && RemarkKind.asksTheSame(carriedOn, as: base)
  }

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
    // Something new was said: the question back to the last answer is out of date.
    clearFollowUp()
    if let carriedOnFrom, hint == nil, keepsReplies(for: trimmed, carriedOnFrom: carriedOnFrom) {
      #if DEBUG
        if logsLiveSession { print("[Live] same question, replies kept") }
      #endif
      return
    }

    // The user typed towards the tiles that are on screen; something else being said must
    // not take them away. More, or dismissing the hint, drafts for the new remark.
    if hint != nil, !replies.isEmpty || isThinking { return }

    // Replies drafted while they were talking are kept only if the final wording is exactly
    // what they were drafted for. A few more words can turn the meaning round ("Are you
    // feeling" ... "worse?") or change a yes-or-no question into a choice ("tea" ... "or
    // coffee?"), so anything else is drafted again; the early tiles stay on screen meanwhile.
    // The kind it is read as must be the same too (see `draftKey`).
    let target = Self.draftKey(trimmed)
    let draftedEarly = pregeneratedFor == target
    let draftingNow = isThinking && inFlightFor == target
    if (draftedEarly && !replies.isEmpty && !isThinking) || draftingNow {
      return
    }
    shown.reset()
    suggest(direction: nil)
  }

  /// The user took a photo to talk about. Always a cloud request: the on-device model cannot
  /// see images. The description that comes back is kept as text, so everything after it can
  /// run on-device again.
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
        print("[Conversation] photo failed: \(error)")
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

  /// The user asked for a fresh set: one of each kind again, or, while a hint is set, four
  /// other sentences built on the same words. Having seen the on-device draft and turned it
  /// down, the user is asking for a second opinion, so the cloud model is asked first.
  func regenerate() {
    suggest(direction: nil, askedForMore: true, hint: hint, askedForDifferent: true)
  }

  /// The user typed a word or two of what they mean ("morning") instead of a whole sentence.
  /// Four full replies are drafted around those words, in the context of the conversation.
  func expand(_ text: String) {
    guard let cleaned = HintExpansion.clean(text) else { return }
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

  /// True while the tiles are the phrases for starting a conversation: nobody has said
  /// anything to reply to.
  var showsStarters: Bool {
    lastContext == nil && hint == nil && !isThinking
  }

  /// True when there is something to reply to, so "More" has meaning.
  var canAskForMore: Bool {
    !turns.isEmpty && !isThinking
  }

  /// The user picked a tile.
  func choose(_ reply: Reply) {
    // A sentence built on a hint sits wherever the model put it, so its slot says nothing
    // about what kind of reply it is; it is remembered like a typed reply.
    // The user's own earlier sentence, a reply drafted from a device-only fact, or the
    // question written from such a reply: none of them goes into a later cloud request.
    let fromPrivateAnswer = followUp?.text == reply.text && turns.last?.staysOnDevice == true
    say(reply.text, slot: reply.role == .hinted ? nil : reply.slot,
        staysOnDevice: reply.role == .usual || repliesDrawOnPrivateFacts || fromPrivateAnswer)
  }

  /// The user typed their own words: spoken as written, no model involved. Typed sentences
  /// are also what the app learns the user's way of talking from.
  func speakTyped(_ text: String) {
    say(text, typed: true, staysOnDevice: true)
    style.add(text)
    engine.setStyle(summary: style.summary)
  }

  func forgetStyle() {
    style.clear()
    engine.setStyle(summary: nil)
  }

  /// A saved phrase: spoken as stored, no model involved. It is said whenever the user needs
  /// it ("I need the bathroom"), so it is not taken as their answer to whatever was said last.
  func speakPhrase(_ text: String) {
    say(text, isAnswer: false, staysOnDevice: true)
  }

  /// The Help button: says the help phrase without touching the conversation, so it works
  /// at any moment and never waits for a model.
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

  /// - Parameter isAnswer: false when the words are not a reply to what was said last, so
  ///   they are neither offered again for a similar remark nor mined for facts with it.
  /// - Parameter typed: true when the user typed the words themselves rather than picking a
  ///   tile; only then is everything they said mined for facts.
  /// - Parameter staysOnDevice: see `Turn.staysOnDevice`.
  private func say(_ text: String, slot: Int? = nil, isAnswer: Bool = true,
                   typed: Bool = false, staysOnDevice: Bool = false) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    speaker.speak(trimmed)
    // Only what is said straight after the other person's remark answers it. A second
    // sentence in a row is not another answer to the same remark.
    let answering = isAnswer && turns.last?.speaker == .partner
    #if DEBUG
      if let ended = scriptLineEnded {
        print("[Script] USER: \(trimmed)  (\(Self.seconds(since: ended)) s after they finished)")
        scriptLineEnded = nil
      }
    #endif
    let partner = answering ? lastPartnerText : nil
    // Remember what was answered to what, so it can be offered again next time.
    if let partner { choices.record(remark: partner, reply: trimmed, slot: slot) }
    recalled = nil
    // The exchange is over: what was offered for it must not hold back replies to the next
    // remark (drafting can start while the other person is still talking).
    shown.reset()
    hint = nil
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
    if learnsFromConversations, let partner {
      // A tile was written by a model, so whatever it adds beyond yes ("Yes, I took it
      // twice.") is not the user's statement; picking it only confirms what the other person
      // asked. Typed replies are mined in full.
      // A bare yes confirms nothing after a choice or an open question. Seen in the logs:
      // "Yes, I want lunch at home." as a tile for "... the Mariners game on Sunday, or have
      // lunch at home?"; kept as "Yes.", it would let either half be stored as a fact.
      let kind = RemarkKind.classify(partner)
      let confirms = kind != .choice && kind != .open && FactParser.affirms(trimmed)
      let spoken = typed ? trimmed : (confirms ? "Yes." : "")
      if !spoken.isEmpty { remember(partner: partner, spoken: spoken) }
    }
  }

  /// True when a question back is offered after this answer: a yes-or-no question was
  /// answered from its YES or NO tile with nods and shakes on (see `followUp`).
  private func offersQuestionBack(afterSlot slot: Int?, partner: String?) -> Bool {
    guard access.isEnabled, access.method.usesFace, access.offersQuestionBack,
          let slot, slot < 2, let partner else {
      return false
    }
    return RemarkKind.classify(partner) == .yesNo
  }

  /// Writes the question back now that the answer is known, while the answer is being
  /// spoken (see `QuestionBack`; 0.4-0.5 s on the iPad). When nothing usable comes back no
  /// question is offered: the one drafted with the replies did not know the answer ("Is the
  /// pain still there?" after "No, I am not in pain."). Only without the on-device model is
  /// that one offered, if it passes the same checks.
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

  /// The question back is no longer offered, or being written.
  private func clearFollowUp() {
    followUpTask?.cancel()
    followUpTask = nil
    followUp = nil
  }

  /// The user passed on the question back.
  func dismissFollowUp() {
    clearFollowUp()
  }

  /// Only what the user actually chose to say is mined for facts; unchosen suggestions and
  /// raw transcripts are never stored.
  private func remember(partner: String, spoken: String) {
    // "No." or "Hm." can support no fact, so no model is asked; and with the cloud turned off
    // on a device without an on-device model there is no model to ask.
    guard engine.canExtractFacts,
          FactParser.isWorthMining(partner: partner, spoken: spoken) else { return }
    pendingExchanges.append((partner, spoken))
    if pendingExchanges.count > 4 { pendingExchanges.removeFirst() }
    scheduleMemoryWork()
  }

  /// The on-device model answers one request at a time, so fact extraction must never sit in
  /// front of reply drafting. It waits for a quiet moment, and if a reply request arrives
  /// while it is running it is cancelled and tried again later.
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
          // Interrupted by a reply request: put the exchange back and wait for the next
          // quiet moment.
          self.pendingExchanges.insert(exchange, at: 0)
          self.scheduleMemoryWork()
          return
        }
        if found != nil {
          let elapsed = ContinuousClock.now - started
          self.record(.memory, source: self.engine.onDeviceAvailable ? .onDevice : .cloud,
                      seconds: Double(elapsed.components.seconds)
                        + Double(elapsed.components.attoseconds) / 1e18,
                      used: 0, withheld: 0,
                      reason: self.engine.onDeviceAvailable ? .usual : .noOnDeviceModel)
        }
        var added: [String] = []
        for fact in found ?? [] {
          // Whatever the app learns by itself starts as device only, whether or not the
          // model marked it private: a small model forgets the mark, and a fact must never
          // reach the cloud because of that. The user opens a fact up in Memory.
          if let stored = self.memory.add(fact.text, tier: .deviceOnly) {
            added.append(stored.text)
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

  private func announceLearned(_ text: String) {
    withAnimation { justLearned = text }
    Task {
      try? await Task.sleep(for: .seconds(5))
      if justLearned == text { withAnimation { justLearned = nil } }
    }
  }

  // MARK: - Suggestions

  /// Drafts replies. `pendingPartner` is what the other person has said so far when they are
  /// still talking; it is used for the draft but not yet recorded as a turn. `askedForMore`
  /// is true only when the user asked for another set: a redraft because the other person
  /// kept talking is not a request for something different.
  /// `hint` is a word or two the user typed; all four replies are then built on it.
  private func suggest(direction: Direction?, pendingPartner: String? = nil,
                       askedForMore: Bool = false, hint: String? = nil,
                       askedForDifferent: Bool = false) {
    generation += 1
    let ticket = generation
    suggestionTask?.cancel()
    interruptMemoryWork()
    clearFollowUp()
    // Any draft without a hint ends the hint: the tiles are the model's guesses again.
    self.hint = hint
    // Tiles drafted while the other person was talking stay on screen while the final
    // wording is checked, instead of flashing to spinners.
    keepsTilesWhileThinking = preparedEarly && !replies.isEmpty && !askedForMore && hint == nil
    let kind = remarkKind(pendingPartner: pendingPartner)
    pendingRoles = hint != nil ? Array(repeating: .hinted, count: 4)
      : direction.map { Array(repeating: $0.role, count: 4) } ?? kind.roles

    // If the user has answered a remark like this before, that answer is on screen at once,
    // before any model has been asked. Asking for more means it was not wanted this time.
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
    // A hint can name what the user wants to talk about ("Emily"), so it counts when picking
    // the remembered facts to offer the model.
    let facts = memory.relevant(to: [partnerText, hint ?? ""].joined(separator: " "))
    // Until the draft is back and says what it was made from, assume the most: a tile can
    // be picked while the rest are still being written.
    let mayDrawOnPrivateFacts = facts.contains { $0.tier == .deviceOnly }
    repliesDrawOnPrivateFacts = keepsTilesWhileThinking
      ? repliesDrawOnPrivateFacts || mayDrawOnPrivateFacts : mayDrawOnPrivateFacts
    let avoid = shown.toAvoid(askedForMore: askedForMore)
    inFlightFor = Self.draftKey(partnerText)

    suggestionTask = Task {
      do {
        let suggestion = try await engine.suggest(
          history: history, pendingPartner: pendingPartner, kind: kind,
          direction: direction, hint: hint, askedForDifferent: askedForDifferent,
          facts: facts, avoid: avoid
        ) { [weak self] partial in
          // Tiles appear one by one as the model writes them.
          guard let self, ticket == self.generation else { return }
          self.keepsTilesWhileThinking = false
          self.replies = ChoiceRecall.merge(recalled: self.recalled, with: partial)
        }
        guard ticket == generation else { return }
        replies = ChoiceRecall.merge(recalled: recalled, with: suggestion.replies)
        // Only what a model wrote is remembered as shown. A recalled reply is the user's own
        // earlier sentence, and "shown" replies are named in the next request for different
        // ones, which goes to the cloud first.
        shown.record(suggestion.replies.map(\.text), askedForMore: askedForMore)
        source = suggestion.source
        seconds = suggestion.seconds
        withheldFacts = suggestion.withheldFacts
        repliesDrawOnPrivateFacts = suggestion.drawsOnPrivateFacts
        routeReason = suggestion.reason
        pregeneratedFor = pendingPartner.map(Self.draftKey)
        preparedEarly = pendingPartner != nil
        record(.replies, source: suggestion.source, seconds: suggestion.seconds,
               used: suggestion.factsUsed, withheld: suggestion.withheldFacts,
               reason: suggestion.reason)
        // No conversation content in logs: only where the answer came from and how fast.
        print("[Conversation] replies: \(suggestion.source == .onDevice ? "on-device" : "cloud"), \(String(format: "%.1f", suggestion.seconds)) s, early: \(pendingPartner != nil), private facts withheld: \(suggestion.withheldFacts), reason: \(suggestion.reason.rawValue)")
      } catch {
        guard ticket == generation else { return }
        print("[Conversation] suggestion failed: \(error)")
        replies = ChoiceRecall.merge(recalled: recalled, with: Self.fallbackReplies)
        source = nil
        seconds = nil
        withheldFacts = 0
        repliesDrawOnPrivateFacts = false
        routeReason = nil
        pregeneratedFor = nil
        preparedEarly = false
        self.hint = nil
        notice = (error as? ReplyEngine.EngineError) == .cloudOff
          ? "The on-device model could not draft replies and the cloud is turned off. Showing quick phrases."
          : "No model could draft replies. Showing quick phrases."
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

  /// What kind of remark is being answered: decided from the other person's words, or from
  /// the fact that the user is talking about a photo.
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
    private var scriptLineEnded: ContinuousClock.Instant?
    /// A live test session: what was heard is printed, for reading back afterwards.
    private var logsLiveSession = false

    /// A conversation with a real person speaking, for testing the whole path including the
    /// microphone: listening starts at once, nod and shake answer, and what was heard, what
    /// the model wrote and what was said are printed. Launch with `-live`.
    func startLiveTest() async {
      access.setMethod(.nodShake, remembered: false)
      access.setEnabled(true, remembered: false)
      // `-live -askback` also tries the question offered after a yes or a no.
      access.setOffersQuestionBack(ProcessInfo.processInfo.arguments.contains("-askback"),
                                   remembered: false)
      ReplyEngine.logsRawOutput = true
      logsLiveSession = true
      if !listener.isOn { await toggleListening() }
      print("[Live] READY, listening: \(listener.isOn)")
    }

    private func logHeard(_ text: String) {
      guard logsLiveSession else { return }
      print("[Live] HEARD: \(text)")
      scriptLineEnded = .now
    }

    /// A scripted other person, for testing the whole conversation without anyone speaking:
    /// each line appears a few words at a time, as live listening delivers it, then the app
    /// waits for the user to answer (by nodding, shaking, blinking or touch) before the next
    /// line. Everything but the microphone takes the real path: early drafts, the final
    /// draft, the answer window, the countdown and speaking. Launch with `-partnerscript`
    /// (and `-blinks` to answer with blinks instead of nods, or `-gaze` to answer with the
    /// Eye Tracking built into iPadOS, which needs the front camera to itself, so the app's
    /// own face signals are switched off). The lines are fictional.
    func runPartnerScript(blinks: Bool, gaze: Bool, point: Bool = false) async {
      if gaze {
        access.setEnabled(false, remembered: false)
      } else {
        access.setMethod(blinks ? .blinks : .nodShake, remembered: false)
        access.setEnabled(true, remembered: false)
      }
      if point {
        // Set up pointing first: face the top-left tile and nod, then the bottom-right one.
        print("[Script] Setting up pointing: face each ring and nod.")
        access.startCalibration()
        let deadline = ContinuousClock.now + .seconds(120)
        while access.calibrationTile != nil, ContinuousClock.now < deadline {
          try? await Task.sleep(for: .milliseconds(200))
        }
        print(access.pointingReady && access.calibrationTile == nil
          ? "[Script] pointing is set up" : "[Script] pointing was not set up")
        access.cancelCalibration()
      }
      let lines = [
        "Hi! Did you sleep well last night?",
        "Do you want to take your medicine now?",
        "Would you like tea or coffee this morning?",
        "Should I open the window a little?",
        "What would you like to watch tonight?",
        "Emily is coming over on Sunday.",
        "Are you feeling okay right now?",
        "Do you want to go outside after lunch?",
      ]
      let how = gaze ? "a look at a tile (Eye Tracking with Dwell) or a touch"
        : blinks ? "one blink (yes) or two (no)" : "a nod (yes) or a shake (no)"
      print("[Script] \(lines.count) lines. Answer each with \(how).")
      try? await Task.sleep(for: .seconds(3))
      for (index, line) in lines.enumerated() {
        print("[Script] THEM \(index + 1)/\(lines.count): \(line)")
        // Live recognition delivers words in bursts with short gaps.
        let words = line.split(separator: " ").map(String.init)
        var shown = 0
        while shown < words.count {
          shown = min(words.count, shown + Int.random(in: 2 ... 3))
          partnerSpeaking(words.prefix(shown).joined(separator: " "))
          try? await Task.sleep(for: .milliseconds(Int.random(in: 450 ... 750)))
        }
        try? await Task.sleep(for: AppConfig.shared.endOfTurnPause)
        partnerSaid(line)
        scriptLineEnded = .now

        let deadline = ContinuousClock.now + .seconds(40)
        while turns.last?.speaker != .user, ContinuousClock.now < deadline {
          try? await Task.sleep(for: .milliseconds(200))
        }
        if turns.last?.speaker != .user {
          print("[Script] no answer within 40 s")
          scriptLineEnded = nil
        }
        // Let the answer be spoken, and leave a moment before the next line.
        while speaker.isSpeaking { try? await Task.sleep(for: .milliseconds(200)) }
        try? await Task.sleep(for: .seconds(2.5))
      }
      print("[Script] DONE")
    }

    /// Canned screens for design review, shown without calling any model. Launch the app
    /// with `-snapshot <name>`; the content is fictional.
    func loadSnapshot(_ name: String) {
      let question = "Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?"
      let drafted = [
        Reply(text: "Let's go to the game.", role: .first, slot: 0),
        Reply(text: "I'd rather have lunch at home.", role: .second, slot: 1),
        Reply(text: "What time does it start?", role: .ask, slot: 2),
        Reply(text: "Can we do both?", role: .neither, slot: 3),
      ]
      switch name {
      case "replies":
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
        // A yes-or-no question being answered with a nod: the YES reply is counting down.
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

    /// Holds a fictional conversation with the real models and prints what comes back and
    /// how fast, so prompt and routing changes can be checked on a device without anyone
    /// speaking to it.
    func runSelfTest() async {
      let family = [
        MemoryFact(text: "Has a daughter named Emily who visits on Sundays.", tier: .shareable),
        MemoryFact(text: "Loves the Seattle Mariners and watches every game.", tier: .shareable),
      ]
      let health = [
        MemoryFact(text: "Takes riluzole twice a day.", tier: .deviceOnly),
        MemoryFact(text: "Gets tired in the late afternoon.", tier: .deviceOnly),
      ]
      let script: [(line: String, facts: [MemoryFact], direction: Direction?, say: String?)] = [
        ("Emily called. Do you want to go to the Mariners game on Sunday, or have lunch at home?", family, nil, "Let's go to the game!"),
        ("Great. Do you want me to get tickets near the front?", [], nil, nil),
        ("How was your day?", [], nil, "Pretty good, thanks."),
        ("How are you feeling this afternoon? Did you take your medicine?", health, nil, nil),
        ("The insurance company denied the wheelchair again.", [], nil, nil),
        ("I got the job!", [], nil, nil),
        ("What do you want for dinner?", [], nil, nil),
        ("Tea or coffee?", [], nil, "Coffee, please."),
        // Seen on the device with one long session: after tea and coffee, "Yes, I need more
        // tea." to the window and to what to watch. These must be about the window and TV.
        ("Should I open the window a little?", [], nil, nil),
        ("What would you like to watch tonight?", [], nil, nil),
        ("Do you want to come to dinner with us on Friday?", [], .no, nil),
      ]
      ReplyEngine.logsRawOutput = true
      ReplyEngine.hintsStayOnDevice = ProcessInfo.processInfo.arguments.contains("-hintdevice")
      let begin = ContinuousClock.now
      await engine.prepare()
      print("[SelfTest] session prepared in \(Self.seconds(since: begin)) s")

      var history: [Turn] = []
      for item in script {
        history.append(Turn(speaker: .partner, text: item.line))
        let kind = RemarkKind.classify(item.line)
        print("[SelfTest] THEM: \(item.line) [\(item.direction.map { "four of: \($0.rawValue)" } ?? kind.rawValue)]")
        let start = ContinuousClock.now
        var firstTile: String?
        do {
          let result = try await engine.suggest(
            history: history, pendingPartner: nil, kind: kind, direction: item.direction,
            facts: item.facts, avoid: []
          ) { _ in
            if firstTile == nil { firstTile = Self.seconds(since: start) }
          }
          print("[SelfTest]   \(result.source == .onDevice ? "on-device" : "cloud"): first tile \(firstTile ?? "-") s, all \(String(format: "%.1f", result.seconds)) s, withheld \(result.withheldFacts), reason \(result.reason.rawValue)")
          for reply in result.replies {
            print("[SelfTest]   \((reply.slot ?? -1) + 1) \(reply.role?.title ?? "-"): \(reply.text)")
          }
        } catch {
          print("[SelfTest]   FAILED: \(error)")
        }
        if let say = item.say {
          history.append(Turn(speaker: .user, text: say))
          print("[SelfTest] USER: \(say)")
        }
      }

      // Hints: the user types a word or two and the model writes the sentence around it.
      let hinted = [
        ("Do you want to come to the clinic with me tomorrow?", "morning"),
        ("What do you want for dinner?", "soup Emily"),
      ]
      for (line, hint) in hinted {
        history.append(Turn(speaker: .partner, text: line))
        print("[SelfTest] THEM: \(line) [hint: \(hint)]")
        do {
          let result = try await engine.suggest(
            history: history, pendingPartner: nil, kind: RemarkKind.classify(line),
            direction: nil, hint: hint, facts: family, avoid: []
          ) { _ in }
          print("[SelfTest]   \(result.source == .onDevice ? "on-device" : "cloud"): all \(String(format: "%.1f", result.seconds)) s, \(result.replies.count) built on the hint, reason \(result.reason.rawValue)")
          for reply in result.replies {
            print("[SelfTest]   \((reply.slot ?? -1) + 1) \(reply.role?.title ?? "-"): \(reply.text)")
          }
        } catch {
          print("[SelfTest]   FAILED: \(error)")
        }
      }

      let factStart = ContinuousClock.now
      let found = try? await engine.extractFacts(
        partner: "Do you still like going to the lake house in summer?",
        spoken: "Yes, I go every July with my brother Tom."
      )
      print("[SelfTest] memory: \(Self.seconds(since: factStart)) s -> \((found ?? []).map { ($0.sensitive ? "[private] " : "") + $0.text })")

      // Remarks whose kind takes more than their first word to read: a leading word, a
      // question handed back, a suggestion, a request. They run after everything above, with
      // a history of their own, so the earlier lines stay comparable with older logs.
      let kindLines = [
        "So what do you want for dinner?",
        "I'm fine. How about you?",
        "Why don't we go outside for a bit?",
        "Do you mind if I open the window?",
        "Can you tell me what you ate today?",
        "Tell me about your day.",
        "Want some water",
        "Sam, how are you feeling?",
      ]
      var kindHistory: [Turn] = []
      for line in kindLines {
        kindHistory.append(Turn(speaker: .partner, text: line))
        let kind = RemarkKind.classify(line)
        print("[SelfTest] THEM: \(line) [\(kind.rawValue)]")
        let start = ContinuousClock.now
        var firstTile: String?
        do {
          let result = try await engine.suggest(
            history: kindHistory, pendingPartner: nil, kind: kind, direction: nil,
            facts: [], avoid: []
          ) { _ in
            if firstTile == nil { firstTile = Self.seconds(since: start) }
          }
          let route = result.source == .onDevice ? "on-device" : "cloud"
          let all = String(format: "%.1f", result.seconds)
          print("[SelfTest]   \(route): first tile \(firstTile ?? "-") s, all \(all) s, "
            + "withheld \(result.withheldFacts)")
          for reply in result.replies {
            let label = "\((reply.slot ?? -1) + 1) \(reply.role?.title ?? "-")"
            print("[SelfTest]   \(label): \(reply.text)")
          }
        } catch {
          print("[SelfTest]   FAILED: \(error)")
        }
      }

      // Different replies: the user turned down the on-device draft, so the cloud is asked
      // first. A device-only fact is relevant here: it must stay out of the cloud request and
      // be counted, and the tiles already shown (drafted with it) must not be sent either.
      let differentLine = "How are you feeling this afternoon? Did you take your medicine?"
      let differentHistory = [Turn(speaker: .partner, text: differentLine)]
      let differentKind = RemarkKind.classify(differentLine)
      print("[SelfTest] THEM: \(differentLine) [different replies]")
      do {
        let first = try await engine.suggest(
          history: differentHistory, pendingPartner: nil, kind: differentKind, direction: nil,
          facts: health, avoid: []
        ) { _ in }
        print("[SelfTest]   first draft: \(ReplyEngine.name(first.source)), reason "
          + "\(first.reason.rawValue): \(first.replies.map(\.text).joined(separator: " | "))")
        let start = ContinuousClock.now
        var firstTile: String?
        let different = try await engine.suggest(
          history: differentHistory, pendingPartner: nil, kind: differentKind, direction: nil,
          askedForDifferent: true, facts: health, avoid: first.replies.map(\.text)
        ) { _ in
          if firstTile == nil { firstTile = Self.seconds(since: start) }
        }
        print("[SelfTest]   \(ReplyEngine.name(different.source)): first tile \(firstTile ?? "-") s, "
          + "all \(String(format: "%.1f", different.seconds)) s, withheld "
          + "\(different.withheldFacts), reason \(different.reason.rawValue)")
        for reply in different.replies {
          print("[SelfTest]   \((reply.slot ?? -1) + 1) \(reply.role?.title ?? "-"): \(reply.text)")
        }
      } catch {
        print("[SelfTest]   FAILED: \(error)")
      }

      // What is learned from an answer: a "No" said in words, a "Yes." to news about someone
      // else, how the user feels today, and plain yes to a question about them.
      let probes = [
        ("Do you like fish?", "I don't like fish anymore."),
        ("My sister Ann is a nurse, did you know?", "Yes."),
        ("How are you feeling?", "I'm tired today."),
        ("Is Emily your daughter?", "Yes."),
        ("Did you sleep well last night?", "Yes, I slept well."),
        ("What did you do before you retired?", "I taught high school history for thirty years."),
      ]
      for (partner, spoken) in probes {
        print("[SelfTest] memory probe: \(partner) / \(spoken)")
        let probeStart = ContinuousClock.now
        let learned = try? await engine.extractFacts(partner: partner, spoken: spoken)
        let facts = (learned ?? []).map { ($0.sensitive ? "[private] " : "") + $0.text }
        print("[SelfTest] memory: \(Self.seconds(since: probeStart)) s -> \(facts)")
      }
      print("[SelfTest] DONE")
    }

    private static func seconds(since start: ContinuousClock.Instant) -> String {
      let duration = ContinuousClock.now - start
      return String(format: "%.1f", Double(duration.components.seconds)
        + Double(duration.components.attoseconds) / 1e18)
    }
  #endif

  private static func normalized(_ text: String) -> String {
    text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
      .split(separator: " ").joined(separator: " ")
  }

  /// What a draft is remembered under. Tiles drafted while the other person was talking are
  /// kept only if the final wording and the kind it is read as are both unchanged: "You took
  /// your medicine" is a statement until the question mark arrives, and "You took your
  /// medicine?" has the same letters.
  private static func draftKey(_ text: String) -> String {
    normalized(text) + "|" + RemarkKind.classify(text).rawValue
  }

}
