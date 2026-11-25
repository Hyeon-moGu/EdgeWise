import Foundation

/// What a yes (nod) or a no (shake) does once recognised, and how it is taken back.
///
/// A reply is armed before it is spoken, and the opposite signal takes it back: people nod
/// along while they listen, and a wrong sentence said aloud is worse than a slow one.
public struct AnswerSignals: Equatable, Sendable {
  public enum Signal: Equatable, Sendable {
    case yes, no
  }

  public enum Effect: Equatable, Sendable {
    /// Show this answer as about to be given.
    case arm(Signal)
    case commit(Signal)
    case cancel
  }

  /// How long an armed answer waits before it is given.
  public var confirmDelay: TimeInterval
  /// How late past its due time an answer may still be given; later, it is dropped.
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

  /// Handles a recognised signal.
  ///
  /// - Parameter noSpeaks: Whether a no speaks a reply and so must be armed; otherwise it
  ///   only moves to the next reply and takes effect at once.
  public mutating func handle(_ signal: Signal, at time: TimeInterval, noSpeaks: Bool) -> [Effect] {
    switch (signal, pending) {
    case (.yes, nil):
      return arm(.yes, at: time)
    case (.yes, .yes?), (.no, .no?):
      // A nod is often several bobs: keep waiting.
      return []
    case (.yes, .no?), (.no, .yes?):
      pending = nil
      return [.cancel]
    case (.no, nil):
      return noSpeaks ? arm(.no, at: time) : [.commit(.no)]
    }
  }

  /// Returns the answer once it has waited long enough, or cancels it if long overdue.
  public mutating func tick(at time: TimeInterval) -> Effect? {
    // The small allowance keeps clock rounding from adding a frame to the wait.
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
