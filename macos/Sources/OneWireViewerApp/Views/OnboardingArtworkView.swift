import AppKit
import SwiftUI

struct OnboardingArtworkView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let imageName: String
    @State private var pulse = false

    private var loadedImage: NSImage? {
        if let url = Bundle.main.url(forResource: imageName, withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.module.url(forResource: imageName, withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }

    var body: some View {
        Group {
            if let img = loadedImage {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(!reduceMotion && pulse ? 1.015 : 1.0)
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.15))
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    Color.accentColor.opacity(!reduceMotion && pulse ? 0.42 : 0.14),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.accentColor.opacity(!reduceMotion && pulse ? 0.22 : 0.05),
            radius: !reduceMotion && pulse ? 14 : 6,
            x: 0,
            y: 2
        )
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}
