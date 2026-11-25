import Foundation

/// What a yes or a no does once it has been recognised, and how it can be taken back.
///
/// The user answers with two signals: yes and no (a nod and a shake). Nothing is spoken the
/// moment a signal is seen: the reply it points at is shown as "about to be said" for a
/// moment first, and during that moment the signal can be taken back. A wrong sentence said
/// aloud is worse than a slow one, and a nod can be an accident: people nod along while they
/// listen.
public struct AnswerSignals: Equatable, Sendable {
  /// What was recognised: a nod (yes) or a shake (no).
  public enum Signal: Equatable, Sendable {
    case yes, no
  }

  public enum Effect: Equatable, Sendable {
    /// Show this answer as about to be given.
    case arm(Signal)
    /// Give it.
    case commit(Signal)
    /// Nothing will be given after all.
    case cancel
  }

  /// How long an armed answer waits before it is given.
  public var confirmDelay: TimeInterval
  /// If time has run this far past the moment the answer was due (the camera stopped
  /// delivering frames, the app was in the background), the answer is dropped instead.
  public var latest: TimeInterval = 0.5

  /// The answer waiting to be given, and since when.
  public private(set) var pending: Signal?
  public private(set) var armedAt: TimeInterval = 0

  public init(confirmDelay: TimeInterval = 1.2) {
    self.confirmDelay = confirmDelay
  }

  public mutating func reset() {
    pending = nil
  }

  /// A signal was recognised.
  ///
  /// - Parameter noSpeaks: true when a no will say something (the other person asked a
  ///   yes-or-no question, so no speaks the "no" reply) and must therefore wait and be
  ///   cancellable; false when no only means "show me the next one", which is harmless and
  ///   happens at once.
  public mutating func handle(_ signal: Signal, at time: TimeInterval, noSpeaks: Bool) -> [Effect] {
    switch (signal, pending) {
    case (.yes, nil):
      return arm(.yes, at: time)
    case (.yes, .yes?), (.no, .no?):
      // The same signal again (a nod is often several bobs): still waiting.
      return []
    case (.yes, .no?), (.no, .yes?):
      // The opposite signal takes it back.
      pending = nil
      return [.cancel]
    case (.no, nil):
      return noSpeaks ? arm(.no, at: time) : [.commit(.no)]
    }
  }

  /// Time passing. Returns the answer when it has waited long enough. An answer that is
  /// found long overdue is taken back: saying it then, seconds or minutes after the moment
  /// it belonged to, would be saying something the user no longer means.
  public mutating func tick(at time: TimeInterval) -> Effect? {
    // The small allowance keeps rounding in the clock from adding a frame to the wait.
    guard let signal = pending, time - armedAt >= confirmDelay - 1e-6 else { return nil }
    pending = nil
    return time - armedAt > confirmDelay + latest ? .cancel : .commit(signal)
  }

  private mutating func arm(_ signal: Signal, at time: TimeInterval) -> [Effect] {
    pending = signal
    armedAt = time
    return [.arm(signal)]
  }
}
