import SwiftUI

// Colours and sizes shared by every screen.

enum Theme {
  static let background = Color(.systemGroupedBackground)
  static let card = Color(.secondarySystemGroupedBackground)
  static let tileRadius: CGFloat = 30
  /// The Help button and the listening indicator.
  static let alert = Color(red: 0.86, green: 0.18, blue: 0.24)
  /// The scanning highlight: a colour no tile uses, so it reads as "the cursor".
  static let scan = Color(red: 0.98, green: 0.62, blue: 0.04)
  /// The outline of a plain tile or button.
  static let outline = Color(.systemGray3)

  /// True for the roles whose colour carries meaning: green yes and red no are a convention a
  /// partner can point to ("the green one"). Every other tile is a plain card, so colour
  /// keeps meaning something.
  static func isColoured(_ role: SlotRole?) -> Bool {
    role == .yes || role == .no
  }

  /// One colour per role, used for the tile's tint and badge everywhere. Each has a darker
  /// value for light backgrounds and a lighter one for dark, so labels stay readable in both.
  /// Questions are always blue and the way out is always purple; the first two slots take
  /// their colour from what they mean for this kind of remark.
  static func tint(for role: SlotRole?) -> Color {
    Color(uiColor: UIColor { traits in
      let dark = traits.userInterfaceStyle == .dark
      func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r, green: g, blue: b, alpha: 1)
      }
      switch role {
      case .yes: return dark ? rgb(0.33, 0.84, 0.58) : rgb(0.06, 0.52, 0.32)
      case .no: return dark ? rgb(1.00, 0.47, 0.52) : rgb(0.80, 0.20, 0.27)
      case .first, .react: return dark ? rgb(0.30, 0.82, 0.80) : rgb(0.04, 0.50, 0.52)
      case .second, .feel: return dark ? rgb(1.00, 0.66, 0.35) : rgb(0.78, 0.40, 0.06)
      case .ask: return dark ? rgb(0.42, 0.70, 1.00) : rgb(0.09, 0.40, 0.86)
      case .unsure, .neither, .next: return dark ? rgb(0.77, 0.60, 1.00) : rgb(0.50, 0.29, 0.82)
      case .usual: return dark ? rgb(1.00, 0.56, 0.76) : rgb(0.76, 0.20, 0.48)
      case .answer, .comment, .hinted, nil:
        return dark ? rgb(0.64, 0.68, 1.00) : rgb(0.29, 0.32, 0.79)
      }
    })
  }
}
