import AppKit
import SwiftUI

enum AppTheme {
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 31.0 / 255.0) // #1C1C1F
            : Color(nsColor: .windowBackgroundColor)
    }

    static func sidebar(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 33.0 / 255.0, green: 33.0 / 255.0, blue: 35.0 / 255.0) // #212123
            : Color(nsColor: .underPageBackgroundColor)
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 40.0 / 255.0, green: 40.0 / 255.0, blue: 44.0 / 255.0) // #28282C
            : Color(nsColor: .controlBackgroundColor)
    }

    static func elevated(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 50.0 / 255.0, green: 50.0 / 255.0, blue: 55.0 / 255.0) // #323237
            : Color.secondary.opacity(0.08)
    }

    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.primary.opacity(0.11)
    }

    static func cardShadow(_ scheme: ColorScheme) -> Color {
        Color.black.opacity(scheme == .dark ? 0.28 : 0.06)
    }

    // Option 3: Modular Scientific Workbench tokens
    static func workbenchCanvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 26.0 / 255.0, green: 26.0 / 255.0, blue: 29.0 / 255.0) // #1A1A1D
            : Color(nsColor: .windowBackgroundColor)
    }

    static func workbenchBar(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 35.0 / 255.0, green: 35.0 / 255.0, blue: 38.0 / 255.0) // #232326
            : Color(nsColor: .controlBackgroundColor)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.primary.opacity(0.10)
    }

    static func fluidSpring(reduceMotion: Bool, duration: Double = 0.30) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: duration, bounce: 0.0)
    }
}

struct TactilePressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
