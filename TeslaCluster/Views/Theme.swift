import SwiftUI

/// Dark automotive cluster palette.
enum Theme {
    static let background = Color(red: 0.025, green: 0.032, blue: 0.045)
    static let card = Color(red: 0.085, green: 0.098, blue: 0.125)
    static let cardRaised = Color(red: 0.115, green: 0.130, blue: 0.165)
    static let stroke = Color.white.opacity(0.08)
    static let accent = Color(red: 0.34, green: 0.90, blue: 0.96)
    static let green = Color(red: 0.36, green: 0.93, blue: 0.60)
    static let amber = Color(red: 1.00, green: 0.74, blue: 0.25)
    static let red = Color(red: 1.00, green: 0.38, blue: 0.38)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.36)
}
