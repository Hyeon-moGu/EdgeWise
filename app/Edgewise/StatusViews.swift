import SwiftUI

// The small marks at the top of the conversation screen: what the signals do right now,
// the words a set of replies was built on, and where the replies came from.

struct StatusChip: View {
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

/// A bordered button in the top bar.
struct BarButton: View {
  enum Form {
    case titled
    /// The icon alone, as tall as the titled form so the bar keeps its height when it switches.
    case iconOnly
    /// iPhone: the icon alone.
    case compact
  }

  let title: LocalizedStringKey
  let symbol: String
  let form: Form
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      switch form {
      case .titled:
        Label(title, systemImage: symbol)
          .frame(minHeight: 28)
      case .iconOnly:
        HStack(spacing: 0) {
          Image(systemName: symbol)
          // No width, but the title's line height.
          Text(title).fixedSize().frame(width: 0).hidden()
        }
        .frame(minWidth: 28, minHeight: 28)
      case .compact:
        Image(systemName: symbol)
          .frame(minWidth: 28, minHeight: 28)
      }
    }
    .font(.subheadline.weight(.semibold))
    .buttonStyle(.bordered)
    .tint(.primary)
  }
}

/// Shows the words the tiles were built on. Tapping it drops the hint and brings back the
/// usual replies.
struct HintChip: View {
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
struct RoutePill: View {
  let source: ReplySource?
  let seconds: Double?
  let withheldFacts: Int
  /// Why the replies came from where they did; said only when it is not the usual way.
  let reason: RouteReason?
  let onDeviceAvailable: Bool
  /// False when the user has turned the cloud model off.
  let cloudAllowed: Bool
  let refreshing: Bool
  /// Seconds are for demonstrations; where the replies came from is shown with every set,
  /// since it says whether the conversation left the iPad.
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
