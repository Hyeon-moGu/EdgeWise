import SwiftUI

// The tiles in the middle of the conversation screen and what is drawn on them.

struct TileSurface: View {
  let tint: Color
  var strength: Double = 0.16
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let increased = contrast == .increased
    RoundedRectangle(cornerRadius: Theme.tileRadius)
      .fill(tint.opacity(increased ? strength / 2 : strength))
      .overlay {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(increased ? tint : tint.opacity(strength * 3.4),
                        lineWidth: increased ? 3 : 2)
      }
  }
}

/// A plain white card with a grey outline: every tile whose colour would carry no meaning.
struct PlainSurface: View {
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let increased = contrast == .increased
    RoundedRectangle(cornerRadius: Theme.tileRadius)
      .fill(Theme.card)
      .overlay {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(increased ? Color.primary : Theme.outline,
                        lineWidth: increased ? 3 : 1.5)
      }
  }
}

/// The surface of a reply tile: coloured for yes and no, plain for everything else.
struct RoleSurface: View {
  let role: SlotRole?
  var strength: Double = 0.16

  var body: some View {
    if Theme.isColoured(role) {
      TileSurface(tint: Theme.tint(for: role), strength: strength)
    } else {
      PlainSurface()
    }
  }
}

/// "Yes" or "No" on the tile a nod or a shake says. Other tiles carry no label: the sentence
/// is what the user reads, and "FIRST ONE" or "SOMETHING ELSE" only competed with it. A reply
/// the user gave before keeps "Last time", because it says the words are their own.
struct RoleBadge: View {
  let role: SlotRole
  let compact: Bool

  static func shows(_ role: SlotRole?) -> Bool {
    Theme.isColoured(role) || role == .usual
  }

  private var title: String {
    switch role {
    case .yes: "Yes"
    case .no: "No"
    default: "Last time"
    }
  }

  var body: some View {
    Label(title, systemImage: role.symbol)
      .scaledFont(compact ? 14 : 18, weight: .bold)
      .foregroundStyle(Theme.isColoured(role) ? Theme.tint(for: role) : .secondary)
  }
}

/// A fixed point size that still follows the user's text size setting.
struct ScaledFont: ViewModifier {
  @ScaledMetric private var size: CGFloat
  private let weight: Font.Weight

  init(size: CGFloat, weight: Font.Weight) {
    _size = ScaledMetric(wrappedValue: size, relativeTo: size >= 24 ? .title : .body)
    self.weight = weight
  }

  func body(content: Content) -> some View {
    content.font(.system(size: size, weight: weight))
  }
}

extension View {
  /// `.font(.system(size:weight:))` that grows and shrinks with Dynamic Type.
  func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
    modifier(ScaledFont(size: size, weight: weight))
  }
}

struct ReplyTile: View {
  let reply: Reply
  let compact: Bool
  /// Saved phrases sit six to a page, so their text is set a little smaller.
  var phrase = false
  /// The signal that says this tile ("Nod", "Shake"), shown while it answers directly.
  var signal: String?
  /// True with nods and shakes, where a signal badge can appear on any tile: the space is
  /// kept so the sentence does not jump when "Say this?" or "Shake to stop" arrives.
  var reservesBadge = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(reply.text)
        .scaledFont(compact ? (phrase ? 18 : 22) : (phrase ? 30 : 36), weight: .semibold)
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.6)
        .foregroundStyle(.primary)
        .padding(.horizontal, compact ? 12 : 28)
        .padding(.top, RoleBadge.shows(reply.role) || signal != nil || reservesBadge
          ? (compact ? 30 : 48) : (compact ? 12 : 24))
        .padding(.bottom, compact ? 12 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { RoleSurface(role: reply.role) }
        .overlay(alignment: .topLeading) {
          if let role = reply.role, RoleBadge.shows(role) {
            RoleBadge(role: role, compact: compact)
              .padding(compact ? 10 : 18)
          }
        }
        .overlay(alignment: .topTrailing) {
          if let signal {
            SignalBadge(text: signal,
                        tint: Theme.isColoured(reply.role) ? Theme.tint(for: reply.role)
                          : Theme.tint(for: nil),
                        compact: compact)
              .padding(compact ? 8 : 14)
          }
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.tileRadius))
    }
    .buttonStyle(TileButtonStyle())
    .accessibilityLabel(reply.text)
    .accessibilityHint("Speaks this reply aloud")
  }
}

/// Turns the page of the phrase board.
struct PageTile: View {
  let page: Int
  let of: Int
  let compact: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: compact ? 6 : 12) {
        Image(systemName: "arrow.right.circle.fill")
          .scaledFont(compact ? 28 : 44, weight: .semibold)
        Text("More phrases")
          .scaledFont(compact ? 16 : 24, weight: .semibold)
        Text("Page \(page) of \(of)")
          .scaledFont(compact ? 12 : 15, weight: .semibold)
          .foregroundStyle(.secondary)
      }
      .foregroundStyle(.primary)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(Theme.outline, style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
      }
      .contentShape(RoundedRectangle(cornerRadius: Theme.tileRadius))
    }
    .buttonStyle(TileButtonStyle())
    .accessibilityLabel("More phrases, page \(page) of \(of)")
  }
}

/// Offered after "More": asks for four replies of one kind.
struct MoreTile: View {
  let intent: Direction
  let compact: Bool
  var signal: String?
  /// True when a fresh set is asked of the cloud model first.
  var goesToCloud = false
  let action: () -> Void

  private var title: String {
    switch intent {
    case .yes: "More ways to say yes"
    case .no: "More ways to say no"
    case .askBack: "More questions to ask"
    case .somethingElse: goesToCloud ? "A fresh set from the cloud" : "A fresh set of replies"
    }
  }

  private var symbol: String {
    guard intent == .somethingElse else { return intent.symbol }
    return goesToCloud ? "cloud" : "arrow.triangle.2.circlepath"
  }

  private var tint: Color { Theme.isColoured(intent.role) ? Theme.tint(for: intent.role) : .primary }

  var body: some View {
    OptionTile(title: title, symbol: symbol, tint: tint, compact: compact, signal: signal,
               action: action)
  }
}

/// A tile that does something other than say a reply: a dashed outline, a symbol and a title.
struct OptionTile: View {
  let title: String
  let symbol: String
  let tint: Color
  let compact: Bool
  /// The signal that chooses it, shown while it is on offer.
  var signal: String?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: compact ? 8 : 14) {
        Image(systemName: symbol)
          .scaledFont(compact ? 28 : 46, weight: .semibold)
        Text(title)
          .scaledFont(compact ? 18 : 28, weight: .semibold)
          .multilineTextAlignment(.center)
          .minimumScaleFactor(0.6)
      }
      .foregroundStyle(tint)
      .padding()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: Theme.tileRadius)
          .strokeBorder(tint == .primary ? Theme.outline : tint.opacity(0.6),
                        style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
          .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.tileRadius))
      }
      .overlay(alignment: .topTrailing) {
        if let signal {
          SignalBadge(text: signal, tint: tint == .primary ? Theme.tint(for: nil) : tint,
                      compact: compact)
            .padding(compact ? 8 : 14)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: Theme.tileRadius))
    }
    .buttonStyle(TileButtonStyle())
    .accessibilityLabel(title)
  }
}

/// What to make to choose an item ("Nod", "Say this? Nod"), in a small filled capsule.
struct SignalBadge: View {
  let text: String
  let tint: Color
  let compact: Bool

  /// "Shake to stop" belongs to the countdown ring, so it takes the ring's colour.
  static func stopCue(_ signal: String) -> String { "\(signal) to stop" }

  private var stops: Bool { text.hasSuffix(" to stop") }

  var body: some View {
    Text(text)
      .scaledFont(compact ? 12 : 16, weight: .heavy)
      .foregroundStyle(.white)
      .padding(.horizontal, compact ? 8 : 12)
      .padding(.vertical, compact ? 3 : 5)
      .background(stops ? Theme.scan : tint, in: Capsule())
  }
}

struct TileButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
      .brightness(configuration.isPressed ? -0.04 : 0)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

/// The scanning highlight: a thick ring around the item that a select signal would pick.
struct ScanFocus: ViewModifier {
  let focused: Bool
  /// True while this item is about to be chosen: a ring closes around it, and it is chosen
  /// when the ring is complete unless the signal is taken back.
  var pending = false
  let radius: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .overlay {
        RoundedRectangle(cornerRadius: radius)
          .strokeBorder(Theme.scan, lineWidth: focused && !pending ? 7 : 0)
      }
      .overlay {
        if pending { CountdownRing(radius: radius) }
      }
      // The ring is information and stays; the small zoom is decoration and goes.
      .scaleEffect((focused || pending) && !reduceMotion ? 1.02 : 1)
      .animation(.easeOut(duration: 0.15), value: focused)
      .animation(.easeOut(duration: 0.15), value: pending)
  }
}

/// A border that draws itself once round the item in the time a signal can be taken back.
struct CountdownRing: View {
  let radius: CGFloat
  @State private var progress: CGFloat = 0

  var body: some View {
    RoundedRectangle(cornerRadius: radius)
      .inset(by: 5)
      .trim(from: 0, to: progress)
      .stroke(Theme.scan, style: StrokeStyle(lineWidth: 10, lineCap: .round))
      .onAppear {
        withAnimation(.linear(duration: ScanAccess.countdown)) { progress = 1 }
      }
      .accessibilityHidden(true)
  }
}
