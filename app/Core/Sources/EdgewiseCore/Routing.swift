import Foundation

/// Which model wrote a set of replies.
public enum ReplySource: Sendable, Equatable {
  case onDevice
  case cloud
}

/// Why a set of replies came from where it did.
///
/// Shown next to the replies and in Activity, so the user can always see whether the
/// conversation went to the cloud, and why.
public enum RouteReason: String, Sendable, Equatable, CaseIterable {
  /// On the device, the usual way.
  case usual
  /// On the device only, because a device-only fact was relevant.
  case privateFacts
  /// On the device only, because the user turned the cloud off.
  case cloudOff
  /// In the cloud first, because the user said none of the replies fit.
  case askedForDifferent
  /// In the cloud first, because the user typed a word or two of what they mean.
  case hint
  /// In the cloud, because this device has no on-device model.
  case noOnDeviceModel
  /// In the cloud, because the on-device model failed or wrote nothing usable.
  case onDeviceFailed
  /// On the device, after the cloud was asked first and failed. The request did reach the
  /// cloud, so the screen must not show it as private.
  case cloudFailed
  /// In the cloud, because the on-device model cannot see photos.
  case photo

  /// A few words for the mark under the tiles; nil when there is nothing to explain.
  public var explanation: String? {
    switch self {
    case .usual: nil
    case .privateFacts: "private facts in use"
    case .cloudOff: "cloud is off"
    case .askedForDifferent: "you asked for different replies"
    case .hint: "built on your words"
    case .noOnDeviceModel: "no on-device model"
    case .onDeviceFailed: "the on-device model could not answer"
    case .cloudFailed: "the cloud was asked but could not answer"
    case .photo: "photos need the cloud"
    }
  }
}

/// Where a request for replies runs: the first model to ask and, if that fails or writes
/// nothing usable, the next.
///
/// The on-device model drafts by default: it is fast and may see everything. Gemini is asked
/// first only when the user has said the draft is not what they mean ("Different replies", or
/// a hint in their own words), and is the fallback when the device has no model or cannot
/// answer.
public struct RoutePlan: Equatable, Sendable {
  public enum Step: Equatable, Sendable {
    /// The on-device model alone. The request may carry everything relevant.
    case device
    /// Firebase's `HybridModel` with the on-device model first. The SDK moves to Gemini only
    /// when the device throws before writing anything.
    case deviceThenCloud
    /// Firebase's `HybridModel` with Gemini first. The SDK moves to the device when the cloud
    /// throws before writing anything (offline, or past the time limit).
    case cloudThenDevice
    /// Gemini alone.
    case cloud

    /// Whether a request sent this way can reach Gemini, and so must be built for the cloud.
    public var mayReachCloud: Bool { self != .device }
  }

  public let first: Step
  /// Tried when `first` fails or writes fewer than two usable replies; nil means give up.
  public let fallback: Step?
  public let reason: RouteReason

  public init(first: Step, fallback: Step?, reason: RouteReason) {
    self.first = first
    self.fallback = fallback
    self.reason = reason
  }

  /// The steps in the order they are tried.
  public var steps: [Step] { [first] + (fallback.map { [$0] } ?? []) }

  /// Decides where a request for replies runs. Nil when no model can take it: no on-device
  /// model and the cloud turned off.
  ///
  /// - Parameters:
  ///   - privateFactsRelevant: a device-only fact is among the facts for this request. It
  ///     keeps an ordinary draft on the device; a request the user sends to the cloud goes
  ///     without it.
  ///   - askedForDifferent: the user chose "Different replies" after seeing a draft.
  ///   - hint: the user typed a word or two of what they mean.
  public static func decide(onDeviceAvailable: Bool, cloudAllowed: Bool,
                            privateFactsRelevant: Bool, askedForDifferent: Bool,
                            hint: Bool) -> RoutePlan? {
    guard cloudAllowed else {
      return onDeviceAvailable ? RoutePlan(first: .device, fallback: nil, reason: .cloudOff) : nil
    }
    guard onDeviceAvailable else {
      // The SDK's hybrid model moves to the cloud on its own; the fallback is one more cloud
      // request if that draft is unusable. A hint goes too, without a device-only fact.
      return RoutePlan(first: .deviceThenCloud, fallback: .cloud, reason: .noOnDeviceModel)
    }
    // With a model on the device, a hint that touches a device-only fact stays there, with no
    // cloud fallback: the typed words would name the fact even with the fact left out.
    if hint, privateFactsRelevant {
      return RoutePlan(first: .device, fallback: nil, reason: .privateFacts)
    }
    if hint || askedForDifferent {
      return RoutePlan(first: .cloudThenDevice, fallback: .device,
                       reason: hint ? .hint : .askedForDifferent)
    }
    if privateFactsRelevant {
      return RoutePlan(first: .device, fallback: .cloud, reason: .privateFacts)
    }
    return RoutePlan(first: .deviceThenCloud, fallback: .cloud, reason: .usual)
  }

  /// Decides where `request` runs, with `privateFactsRelevant` taken from the request itself.
  ///
  /// - Parameter hintAsksCloudFirst: false drafts a hint like any other request.
  public static func decide(for request: DraftRequest, onDeviceAvailable: Bool,
                            cloudAllowed: Bool, askedForDifferent: Bool,
                            hintAsksCloudFirst: Bool = true) -> RoutePlan? {
    // A hint that names a device-only fact stays on the device however hints are routed.
    if request.isHint, request.touchesPrivateFacts, onDeviceAvailable, cloudAllowed {
      return RoutePlan(first: .device, fallback: nil, reason: .privateFacts)
    }
    return decide(onDeviceAvailable: onDeviceAvailable, cloudAllowed: cloudAllowed,
                  privateFactsRelevant: request.touchesPrivateFacts,
                  askedForDifferent: askedForDifferent,
                  hint: request.isHint && hintAsksCloudFirst)
  }

  /// Why the replies came from `source` once `step` had run.
  public func reason(after step: Step, ranOn source: ReplySource) -> RouteReason {
    switch (reason, source) {
    case (.askedForDifferent, .cloud), (.hint, .cloud), (.noOnDeviceModel, _):
      return reason
    case (.askedForDifferent, .onDevice), (.hint, .onDevice):
      return .cloudFailed
    case (_, .cloud):
      return .onDeviceFailed
    case (_, .onDevice):
      return reason
    }
  }

  /// Whether `step` is expected to run in the cloud, so its request gets the cloud's history
  /// length.
  func expectsCloud(_ step: Step) -> Bool {
    switch step {
    case .device: false
    case .deviceThenCloud: reason == .noOnDeviceModel
    case .cloudThenDevice, .cloud: true
    }
  }
}

/// What a request for replies is built from, before anything is left out for the cloud.
public struct DraftRequest: Sendable {
  public var history: [Turn]
  /// What the other person has said so far, if they are still talking.
  public var pendingPartner: String?
  /// The remembered facts relevant to this request, of both tiers.
  public var facts: [MemoryFact]
  /// Replies already shown for this remark.
  public var avoid: [String]
  /// The closing line: what to write, and the remark being answered.
  public var reminder: String
  /// Whether the request builds sentences on a hint. Such a request gets the cloud's history
  /// length and, on the device, leaves out the replies to avoid.
  public var isHint: Bool
  /// Whether the hint shares a word with a device-only fact, among all remembered facts
  /// (`FactRanker.namesDeviceOnlyFact`), even one left out of `facts`.
  public var hintNamesPrivateFact: Bool
  /// Whether a reply in `avoid` was drafted with a device-only fact in view.
  public var avoidDrawsOnPrivateFacts: Bool

  public init(history: [Turn], pendingPartner: String?, facts: [MemoryFact],
              avoid: [String] = [], avoidDrawsOnPrivateFacts: Bool = false, reminder: String,
              isHint: Bool = false, hintNamesPrivateFact: Bool = false) {
    self.history = history
    self.pendingPartner = pendingPartner
    self.facts = facts
    self.avoid = avoid
    self.reminder = reminder
    self.isHint = isHint
    self.hintNamesPrivateFact = hintNamesPrivateFact
    self.avoidDrawsOnPrivateFacts = avoidDrawsOnPrivateFacts
  }

  /// Whether a device-only fact is among the facts.
  public var hasPrivateFacts: Bool { facts.contains { $0.tier == .deviceOnly } }

  /// Whether a device-only fact bears on this request: one is among the facts, or the hint
  /// names one.
  public var touchesPrivateFacts: Bool { hasPrivateFacts || hintNamesPrivateFact }
}

/// Writes the text of every request for replies, so what may reach Gemini is decided, and
/// tested, in one place.
///
/// A request that may reach the cloud never carries:
/// - a device-only fact;
/// - a line of the conversation that the user said from a device-only fact, typed, or took
///   from their own earlier sentences (`Turn.staysOnDevice`);
/// - the replies already shown, when a device-only fact was relevant: they were drafted with
///   that fact in front of the model, so naming them would hand it over. Repeats are still
///   removed on the device (`ReplyParser.parse(excluding:)`).
///
/// The user's typed sentences are not sent as examples of how they talk, to either model:
/// the small one copies examples.
public enum DraftPrompt {
  /// Conversation lines sent when the on-device model is expected to answer: the remark and
  /// the exchange before it. Given more, the small model answers older remarks.
  public static let deviceHistoryLines = 3
  /// Conversation lines sent when the cloud is expected to answer, and for every hint.
  public static let cloudHistoryLines = 4

  /// The facts a request sent by `step` may carry.
  public static func facts(_ request: DraftRequest, for step: RoutePlan.Step) -> [MemoryFact] {
    step.mayReachCloud ? request.facts.filter { $0.tier == .shareable } : request.facts
  }

  /// Device-only facts that were relevant but left out because the request could reach the
  /// cloud. Counted by the step: a device standing in for the cloud saw the same request.
  public static func withheld(_ request: DraftRequest, for step: RoutePlan.Step) -> Int {
    step.mayReachCloud ? request.facts.filter { $0.tier == .deviceOnly }.count : 0
  }

  /// Whether replies drafted by `step` may carry a device-only fact: one went with the
  /// request, the hint named one, or, on the device alone, a line that stays on the device or
  /// a reply to avoid was drafted from one. Whichever of them is said stays out of later
  /// requests to the cloud (`Turn.staysOnDevice`).
  public static func drawsOnPrivateFacts(_ request: DraftRequest,
                                         for step: RoutePlan.Step) -> Bool {
    if request.hintNamesPrivateFact
      || facts(request, for: step).contains(where: { $0.tier == .deviceOnly }) {
      return true
    }
    return !step.mayReachCloud
      && (request.avoidDrawsOnPrivateFacts || request.history.contains(where: \.staysOnDevice))
  }

  /// The text of the request `step` sends.
  public static func text(_ request: DraftRequest, for step: RoutePlan.Step,
                          in plan: RoutePlan) -> String {
    let cloud = step.mayReachCloud
    var lines: [String] = []
    let facts = facts(request, for: step)
    if !facts.isEmpty {
      lines.append("Notes about the user: " + facts.map(\.text).joined(separator: " "))
    }
    let count = request.isHint || plan.expectsCloud(step) ? cloudHistoryLines
      : deviceHistoryLines
    // The stored note is not the only way a device-only fact could travel: a reply drafted
    // from it and then said is a line of the conversation. Those lines stay behind too.
    let history = cloud ? request.history.filter { !$0.staysOnDevice } : request.history
    // The remark still being spoken is a line of its own below, and counts as one.
    let before = request.pendingPartner == nil ? count : count - 1
    lines.append(contentsOf: history.suffix(before).map(promptLine))
    if let pending = request.pendingPartner {
      lines.append("Other person: \(pending)")
    }
    if !request.avoid.isEmpty {
      let joined = request.avoid.joined(separator: " | ")
      if !cloud {
        if !request.isHint { lines.append("The user wants different replies from these: \(joined)") }
      } else if !request.touchesPrivateFacts, !request.avoidDrawsOnPrivateFacts {
        lines.append(plan.expectsCloud(step)
          ? "Do not repeat these earlier suggestions: \(joined)"
          : "The user wants different replies from these: \(joined)")
      }
    }
    if plan.expectsCloud(step) {
      lines.append("Do not add symptoms, medicines, people or events that the conversation "
        + "and the notes do not mention.")
    }
    lines.append(request.reminder)
    return lines.joined(separator: "\n")
  }

  /// One turn of the conversation as a line of the request.
  public static func promptLine(_ turn: Turn) -> String {
    switch turn.speaker {
    case .partner: "Other person: \(turn.text)"
    case .user: "The user said: \(turn.text)"
    case .scene: "The user is looking at: \(turn.text)"
    }
  }
}
