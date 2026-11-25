import Foundation

/// Choosing what to say with only two signals, yes and no.
///
/// A nod always means yes and a shake no. Nothing moves by itself, so a nod never means "say
/// whatever is lit".
/// - **Yes-or-no question:** yes says the yes reply, no the no reply. If both are taken back,
///   the other replies are offered as below.
/// - **Otherwise:** one item at a time is offered ("Say this?"); yes says it, no offers the
///   next. Where nothing needs an answer, nothing is offered until a no asks.
///
/// This is two-signal partner-assisted scanning, with the app as the partner who reads out
/// the choices. A yes never says the no reply. Whatever is spoken is armed first and the
/// opposite signal takes it back (see `AnswerSignals`); signals are ignored briefly after the
/// replies change.
public struct GestureSelection: Sendable {
  /// What can be chosen right now, in the order it is offered.
  public struct Targets: Equatable, Sendable {
    public var ids: [String]
    /// How many of `ids`, from the front, are replies; the rest are other items.
    public var replyCount: Int
    /// The replies that say yes and no to a yes-or-no question; nil when none was asked.
    public var yes: String?
    public var no: String?
    /// Items that say nothing aloud, so a yes chooses them without arming.
    public var immediate: Set<String>
    /// An item a no chooses to pass on a single offer; it is never offered itself.
    public var skip: String?
    /// Whether nothing is offered until a no asks, so a habitual nod cannot say a reply.
    public var waitsForNo: Bool

    public init(ids: [String] = [], replyCount: Int = 0, yes: String? = nil, no: String? = nil,
                immediate: Set<String> = [], skip: String? = nil, waitsForNo: Bool = false) {
      self.ids = ids
      self.replyCount = replyCount
      self.yes = yes
      self.no = no
      self.immediate = immediate
      self.skip = skip
      self.waitsForNo = waitsForNo
    }
  }

  public enum Event: Equatable, Sendable {
    /// This one is about to be chosen; show the countdown.
    case armed(String)
    /// The countdown was taken back.
    case cancelled
    /// A different item is now on offer.
    case offered(String?)
    /// Chosen: say it, or do it.
    case select(String)
  }

  /// How long signals are ignored after the replies change or an answer is taken back.
  public var settleTime: TimeInterval = 0.6

  /// The item on offer, if any.
  public private(set) var offered: String?
  /// The item about to be chosen.
  public private(set) var pending: String?

  private var targets = Targets()
  private var signals: AnswerSignals
  /// With both a yes and a no taken back, neither is the answer.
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

  /// Whether a yes or a no answers the other person's question directly.
  public var answersDirectly: Bool {
    guard !(rejectedYes && rejectedNo), let yes = targets.yes, let no = targets.no else {
      return false
    }
    return targets.ids.contains(yes) && targets.ids.contains(no)
  }

  // MARK: - What is on screen

  /// Replaces what can be chosen, drops a waiting answer and starts again from the top.
  public mutating func setTargets(_ new: Targets, at time: TimeInterval) {
    guard new != targets else { return }
    targets = new
    signals.reset()
    pending = nil
    rejectedYes = false
    rejectedNo = false
    offered = (answersDirectly || targets.replyCount == 0 || targets.waitsForNo) ? nil
      : order.first
    ignoreUntil = time + settleTime
  }

  /// Stops signals counting and drops a waiting answer.
  public mutating func suspend() {
    signals.reset()
    pending = nil
  }

  /// Lets signals count again after the usual moment to settle.
  public mutating func resume(at time: TimeInterval) {
    ignoreUntil = time + settleTime
  }

  // MARK: - Signals

  /// Handles a recognised nod or shake.
  public mutating func handle(_ signal: AnswerSignals.Signal, at time: TimeInterval) -> [Event] {
    guard time >= ignoreUntil, !targets.ids.isEmpty else { return [] }
    return apply(signals.handle(signal, at: time, noSpeaks: answersDirectly), at: time)
  }

  /// Gives the waiting answer once it has waited long enough.
  public mutating func tick(at time: TimeInterval) -> [Event] {
    guard let effect = signals.tick(at: time) else { return [] }
    if effect == .cancel {
      // Long overdue: dropped, but not a rejection by the user.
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
        let target = direct ? (signal == .yes ? targets.yes : targets.no) : offered
        // A second guard, after `order`, against a yes saying the no reply.
        guard let target, direct || target != targets.no else {
          signals.reset()
          continue
        }
        if !direct, targets.immediate.contains(target) {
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
          offered = order.first
          events.append(.offered(offered))
        }

      case let .commit(signal):
        if let chosen = pending {
          pending = nil
          ignoreUntil = time + settleTime
          events.append(.select(chosen))
        } else if signal == .no, let skip = targets.skip, targets.ids.contains(skip) {
          offered = nil
          ignoreUntil = time + settleTime
          events.append(.select(skip))
        } else if signal == .no, let next = next(after: offered) {
          offered = next
          events.append(.offered(next))
        }
      }
    }
    return events
  }

  /// The replies, then the other items, never the no reply (nor yes after "neither").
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
