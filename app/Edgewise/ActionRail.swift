import SwiftUI

// The buttons along the edge of the conversation screen.

struct RailAction: Identifiable {
  /// Stays the same when the title changes ("Listen" / "Listening").
  let key: String
  let title: String
  let symbol: String
  let tint: Color
  let prominent: Bool
  let animated: Bool
  let enabled: Bool
  let run: () -> Void

  var id: String { key }
}

struct RailButton: View {
  let action: RailAction
  let compact: Bool
  var focused = false
  var pending = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button(action: action.run) {
      VStack(spacing: compact ? 4 : 8) {
        Image(systemName: action.symbol)
          .scaledFont(compact ? 20 : 30, weight: .semibold)
          .symbolEffect(.variableColor.iterative, isActive: action.animated && !reduceMotion)
        Text(action.title)
          .scaledFont(compact ? 12 : 17, weight: .bold)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
      }
      .foregroundStyle(action.prominent ? Color.white : Color.primary)
      .frame(maxWidth: .infinity, minHeight: compact ? 58 : 104)
      .background(action.prominent ? action.tint : Theme.card,
                  in: RoundedRectangle(cornerRadius: compact ? 16 : 24))
      .overlay {
        if !action.prominent {
          RoundedRectangle(cornerRadius: compact ? 16 : 24)
            .strokeBorder(Theme.outline, lineWidth: 1.5)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: compact ? 16 : 24))
    }
    .buttonStyle(TileButtonStyle())
    .disabled(!action.enabled)
    .opacity(action.enabled ? 1 : 0.4)
    .modifier(ScanFocus(focused: focused, pending: pending, radius: compact ? 16 : 24))
    .accessibilityLabel(action.title)
  }
}
