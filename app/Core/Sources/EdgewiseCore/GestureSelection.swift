import Foundation

/// Choosing what to say with only two signals, yes and no.
///
/// The signals keep one meaning throughout, the one a nurse or a family member reads in them:
/// a nod is yes and a shake is no. Nothing moves by itself and nothing has to be timed. (Tried
/// on a device, a highlight that moved on its own was too fast, wandered into the buttons, and
/// turned a nod into "say whatever is lit", which once said a NO reply to a yes-or-no question.)
///
/// - **A yes-or-no question was asked** (there is a yes tile and a no tile): a yes signal
///   says the yes reply, a no signal says the no reply. The opposite signal takes either one
///   back, and the question can then be answered again. Once both have been taken back ("not
///   yes, and not no either") the other replies are offered one at a time, as below, without
///   yes and no.
/// - **Anything else**: one item at a time is offered, "Say this?". A yes says it; a no offers
///   the next. The replies come first, then the other items (the way out, "None of these"),
///   then the first again. This is two-signal partner-assisted scanning, with the app as the
///   partner who reads out the choices.
/// - **No replies on screen** (the user has just spoken), **or replies to something that asks
///   for no answer** (a statement, the phrases shown before anyone has spoken): nothing is
///   offered, so a yes does nothing. A no offers the first item.
///
/// A yes never says the reply that answers no: outside a yes-or-no question answered directly
/// (where the no signal says it) that reply is never offered.
///
/// Whatever says something aloud is first shown as about to be said, and the opposite signal
/// takes it back (see `AnswerSignals`). Items that say nothing (opening a list, going back,
/// asking for other replies) are chosen at once. Signals are ignored for a moment after the
/// replies change, so a nod made while listening does not answer a question that has only
/// just appeared.
public struct GestureSelection: Sendable {
  /// What can be chosen right now, in the order it is offered.
  public struct Targets: Equatable, Sendable {
    public var ids: [String]
    /// How many of `ids`, from the front, are replies. The rest are other items (a way out).
    public var replyCount: Int
    /// The replies that say yes and no to a yes-or-no question; nil when none was asked.
    public var yes: String?
    public var no: String?
    /// Items that say nothing aloud (opening a list, going back): a yes chooses them at once,
    /// without the moment to take it back.
    public var immediate: Set<String>
    /// The four reply tiles by position (0 top-left to 3 bottom-right), for pointing.
    public var tiles: [String?]
    /// An item a no chooses at once instead of offering the next one: passing on a single
    /// offer (the question back, offered after a yes-or-no question was answered). It is
    /// never offered itself.
    public var skip: String?
    /// True when nothing is put on offer until a no asks for it. A nod is how people take in
    /// a statement ("Emily is coming on Sunday."), and it is made out of habit in front of a
    /// screen nobody is talking to; with a reply already on offer that nod would say it. On
    /// the iPad the idle app said "Hi, how are you?" to an empty room this way (2026-11-25).
    public var waitsForNo: Bool

    public init(ids: [String] = [], replyCount: Int = 0, yes: String? = nil, no: String? = nil,
                immediate: Set<String> = [], tiles: [String?] = [], skip: String? = nil,
                waitsForNo: Bool = false) {
      self.ids = ids
      self.replyCount = replyCount
      self.yes = yes
      self.no = no
      self.immediate = immediate
      self.tiles = tiles
      self.skip = skip
      self.waitsForNo = waitsForNo
    }
  }

  public enum Event: Equatable, Sendable {
    /// This one is about to be chosen; show the countdown.
    case armed(String)
    /// The countdown was taken back.
    case cancelled
    /// A different item is now the one offered, because the user asked for the next one.
    case offered(String?)
    /// Chosen: say it, or do it.
    case select(String)
  }

  /// How long signals are ignored after the replies change or an answer is taken back.
  public var settleTime: TimeInterval = 0.6

  /// The item being offered when items are gone through one at a time. Nil while a
  /// yes-or-no question is being answered directly, and while nothing has been asked for.
  public private(set) var offered: String?
  /// The item about to be chosen.
  public private(set) var pending: String?

  private var targets = Targets()
  private var signals: AnswerSignals
  /// The user took a yes back, took a no back: with both, neither is the answer.
  private var rejectedYes = false
  private var rejectedNo = false
  private var ignoreUntil: TimeInterval = 0

  public init(confirmDelay: TimeInterval = 1.6) {
    signals = AnswerSignals(confirmDelay: confirmDelay)
  }

  /// How long an item is shown as about to be chosen before it is.
  public var confirmDelay: TimeInterval {
    get { signals.confirmDelay }
    set { signals.confirmDelay = newValue }
  }

  /// True when a yes or a no answers the other person's question straight away.
  public var answersDirectly: Bool {
    guard !(rejectedYes && rejectedNo), let yes = targets.yes, let no = targets.no else {
      return false
    }
    return targets.ids.contains(yes) && targets.ids.contains(no)
  }

  // MARK: - What is on screen

  /// The things that can be chosen changed (the ids carry the replies' words, so new words
  /// are new targets). Starts again from the top; an answer that was waiting pointed at
  /// something that is no longer there, so it is dropped.
  public mutating func setTargets(_ new: Targets, at time: TimeInterval) {
    guard new != targets else { return }
    targets = new
    signals.reset()
    pending = nil
    rejectedYes = false
    rejectedNo = false
    // With no replies on screen nothing is offered, so a nod made out of habit after
    // speaking does nothing.
    offered = (answersDirectly || targets.replyCount == 0 || targets.waitsForNo) ? nil
      : order.first
    ignoreUntil = time + settleTime
  }

  /// Signals stop counting (someone is talking, a sheet is open). A waiting answer is dropped.
  public mutating func suspend() {
    signals.reset()
    pending = nil
  }

  /// Signals count again, after the usual moment to settle.
  public mutating func resume(at time: TimeInterval) {
    ignoreUntil = time + settleTime
  }

  // MARK: - Signals

  /// A nod, a shake or a deliberate blink was recognised.
  public mutating func handle(_ input: AnswerSignals.Input, at time: TimeInterval) -> [Event] {
    guard time >= ignoreUntil, !targets.ids.isEmpty else { return [] }
    if input == .blink, offered == nil, pending == nil, !answersDirectly {
      // Blinks have no separate "no", so with nothing offered a blink starts the offering.
      guard let first = order.first else { return [] }
      offered = first
      return [.offered(first)]
    }
    return apply(signals.handle(input, at: time, noSpeaks: answersDirectly), at: time)
  }

  /// The id of the reply tile at a position, if there is one to say.
  public func tile(at position: Int) -> String? {
    guard position >= 0, position < targets.tiles.count, let id = targets.tiles[position],
          targets.ids.contains(id) else { return nil }
    return id
  }

  /// A nod made while the face pointed at a tile: that tile is about to be said, whatever
  /// kind of question was asked. The opposite signal takes it back as usual.
  public mutating func pick(_ id: String, at time: TimeInterval) -> [Event] {
    guard time >= ignoreUntil, targets.ids.contains(id), pending != id else { return [] }
    signals.reset()
    _ = signals.handle(.yes, at: time, noSpeaks: true)
    pending = id
    return [.armed(id)]
  }

  /// Time passing: gives the answer once it has waited long enough. Nothing else moves.
  public mutating func tick(at time: TimeInterval) -> [Event] {
    guard let effect = signals.tick(at: time) else { return [] }
    if effect == .cancel {
      // Found long overdue (frames stopped arriving): dropped, not a decision by the user.
      pending = nil
      return [.cancelled]
    }
    return apply([effect], at: time)
  }

  private mutating func apply(_ effects: [AnswerSignals.Effect], at time: TimeInterval) -> [Event] {
    var events: [Event] = []
    for effect in effects {
      switch effect {
      case let .arm(signal):
        let direct = answersDirectly
        // A second blink turns a waiting yes into a no: the yes was not meant.
        if direct, signal == .no, pending == targets.yes { rejectedYes = true }
        let target = direct ? (signal == .yes ? targets.yes : targets.no) : offered
        // `order` never offers the no reply; this keeps a yes from ever saying it.
        guard let target, direct || target != targets.no else {
          signals.reset()
          continue
        }
        if !direct, targets.immediate.contains(target) {
          // Says nothing aloud, so there is nothing to take back: done at once.
          signals.reset()
          pending = nil
          ignoreUntil = time + settleTime
          events.append(.select(target))
        } else {
          pending = target
          events.append(.armed(target))
        }

      case .cancel:
        let direct = answersDirectly
        if direct, pending == targets.yes { rejectedYes = true }
        if direct, pending == targets.no { rejectedNo = true }
        pending = nil
        events.append(.cancelled)
        ignoreUntil = time + settleTime
        if direct, rejectedYes, rejectedNo {
          // Neither yes nor no: go through the other replies one at a time.
          offered = order.first
          events.append(.offered(offered))
        }

      case let .commit(signal):
        if let chosen = pending {
          // A yes, or a no that answers a yes-or-no question.
          pending = nil
          ignoreUntil = time + settleTime
          events.append(.select(chosen))
        } else if signal == .no, let skip = targets.skip, targets.ids.contains(skip) {
          // "Not this one" when there is only this one: pass on it.
          offered = nil
          ignoreUntil = time + settleTime
          events.append(.select(skip))
        } else if signal == .no, let next = next(after: offered) {
          // "Not this one": offer the next.
          offered = next
          events.append(.offered(next))
        }
      }
    }
    return events
  }

  /// The order items are offered in: the replies, then the other items. The no reply is
  /// never in it (a yes must not say no), and once a yes-or-no question was answered
  /// "neither", the yes reply is not either.
  private var order: [String] {
    let replies = targets.ids.prefix(max(0, min(targets.replyCount, targets.ids.count)))
    let others = targets.ids.dropFirst(replies.count)
    let neither = rejectedYes && rejectedNo
    let kept = replies.filter { $0 != targets.no && !(neither && $0 == targets.yes) }
    return kept + others.filter { $0 != targets.no && $0 != targets.skip }
  }

  private func next(after id: String?) -> String? {
    let order = order
    guard !order.isEmpty else { return nil }
    guard let id, let index = order.firstIndex(of: id) else { return order.first }
    return order[(index + 1) % order.count]
  }
}
