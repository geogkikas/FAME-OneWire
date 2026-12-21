import AppKit
import SwiftUI

enum AppTheme {
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 40.0 / 255.0, green: 40.0 / 255.0, blue: 42.0 / 255.0) // #28282A
            : Color(nsColor: .windowBackgroundColor)
    }

    static func sidebar(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 33.0 / 255.0, green: 33.0 / 255.0, blue: 35.0 / 255.0) // #212123
            : Color(nsColor: .underPageBackgroundColor)
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 48.0 / 255.0, green: 48.0 / 255.0, blue: 51.0 / 255.0) // #303033
            : Color(nsColor: .controlBackgroundColor)
    }

    static func elevated(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 56.0 / 255.0, green: 56.0 / 255.0, blue: 60.0 / 255.0) // #38383C
            : Color.secondary.opacity(0.08)
    }

    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.10)
    }
}
