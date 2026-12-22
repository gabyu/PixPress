import SwiftUI

/// Pro-app dark palette (charcoal panels, one warm accent), shared by every view.
enum Theme {
    /// Collapsed inspector row (Resize, Reduce palette…) and the Export button below them.
    static let rowHeight: CGFloat = 40
    static let canvas = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let panel = Color(red: 0.15, green: 0.15, blue: 0.16)
    static let panelRaised = Color(red: 0.19, green: 0.19, blue: 0.20)
    static let hairline = Color.white.opacity(0.08)
    static let textPrimary = Color.white.opacity(0.92)
    static let textSecondary = Color.white.opacity(0.55)
    static let accent = Color(red: 0.98, green: 0.42, blue: 0.18)
    static let ok = Color(red: 0.36, green: 0.82, blue: 0.52)
    static let fail = Color(red: 0.95, green: 0.36, blue: 0.36)
}
