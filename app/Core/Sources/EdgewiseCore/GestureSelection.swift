import Foundation

/// Choosing what to say with only two signals, yes and no.
///
/// Timed scanning asks the user to wait for a highlight and act at the right instant, which
/// is slow and impossible for someone whose movements cannot be timed. Here the signals carry
/// meaning instead of timing, which works because the tiles have meanings: the first says yes
/// and the second says no whenever the other person asked a yes-or-no question.
///
/// - **A yes-or-no question was asked** (there is a yes tile and a no tile): a yes signal
///   says the yes reply, a no signal says the no reply. The opposite signal takes either one
///   back, and the question can then be answered again. Once both have been taken back
///   ("not yes, and not no either") the other replies are offered one at a time, as below.
/// - **Anything else**: one reply is offered at a time. Yes says it, no shows the next.
/// - **No replies on screen** (the user has just spoken): nothing is offered, so a nod does
///   nothing. A no signal starts going through the buttons.
///
/// Nothing is said at once: the reply is shown as about to be said, and the opposite signal
/// takes it back (see `AnswerSignals`). Signals are ignored for a moment after the replies
/// change, so a nod made while listening does not answer a question that has only just
/// appeared.
public struct GestureSelection: Sendable {
  /// What can be chosen right now, in the order it is offered.
  public struct Targets: Equatable, Sendable {
    public var ids: [String]
    /// How many of `ids`, from the front, are replies. The rest are buttons (Help, Listen).
    public var replyCount: Int
    /// The replies that say yes and no to a yes-or-no question; nil when none was asked.
    public var yes: String?
    public var no: String?

    public init(ids: [String] = [], replyCount: Int = 0, yes: String? = nil, no: String? = nil) {
      self.ids = ids
      self.replyCount = replyCount
      self.yes = yes
      self.no = no
    }
  }

  public enum Event: Equatable, Sendable {
    /// This one is about to be chosen; show the countdown.
    case armed(String)
    /// The countdown was taken back.
    case cancelled
    /// A different item is now the one offered.
    case offered(String?)
    /// Chosen: say it.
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
    // With no replies on screen nothing is offered: the first of the buttons is Help, and a
    // nod made out of habit after speaking must not call for help.
    offered = (answersDirectly || targets.replyCount == 0) ? nil : targets.ids.first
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
      offered = order.first
      return [.offered(offered)]
    }
    return apply(signals.handle(input, at: time, noSpeaks: answersDirectly), at: time)
  }

  /// Time passing: gives the answer once it has waited long enough.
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
        if let target {
          pending = target
          events.append(.armed(target))
        } else {
          signals.reset()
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
        } else if signal == .no {
          // "Not this one": offer the next.
          offered = next(after: offered)
          events.append(.offered(offered))
        }
      }
    }
    return events
  }

  /// The order items are offered in. After a yes-or-no question was answered "neither", the
  /// other replies come first, then yes and no again, and the buttons last, so getting back
  /// to "yes" never means stepping past Help.
  private var order: [String] {
    guard rejectedYes, rejectedNo else { return targets.ids }
    let replies = targets.ids.prefix(max(0, min(targets.replyCount, targets.ids.count)))
    let buttons = targets.ids.dropFirst(replies.count)
    let answers = replies.filter { $0 == targets.yes || $0 == targets.no }
    return replies.filter { $0 != targets.yes && $0 != targets.no } + answers + buttons
  }

  private func next(after id: String?) -> String? {
    let order = order
    guard !order.isEmpty else { return nil }
    guard let id, let index = order.firstIndex(of: id) else { return order.first }
    return order[(index + 1) % order.count]
  }
}
