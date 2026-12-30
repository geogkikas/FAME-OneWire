import AppKit
import SwiftUI

enum OnboardingAnimationKind {
    case connectUSBReader
    case placeIButton
}

struct OnboardingArtworkView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let kind: OnboardingAnimationKind

    private let baseImage: NSImage?
    private let movingImage: NSImage?
    private let overlayImage: NSImage?
    private let startTime = Date()

    private static let cycleDuration: Double = 2.9

    init(kind: OnboardingAnimationKind) {
        self.kind = kind
        switch kind {
        case .connectUSBReader:
            self.baseImage = Self.loadImage(name: "empty_no_adapter_base", ext: "jpg")
            self.movingImage = Self.loadImage(name: "empty_no_adapter_dongle", ext: "png")
            self.overlayImage = Self.loadImage(name: "empty_no_adapter_laptop_overlay", ext: "png")
        case .placeIButton:
            self.baseImage = Self.loadImage(name: "empty_place_ibutton_base", ext: "jpg")
            self.movingImage = Self.loadImage(name: "empty_place_ibutton_can", ext: "png")
            self.overlayImage = nil
        }
    }

    private static func loadImage(name: String, ext: String) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.module.url(forResource: name, withExtension: ext),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }

    private static func easeInOutCubic(_ t: Double) -> Double {
        let x = max(0.0, min(1.0, t))
        return x < 0.5 ? 4.0 * x * x * x : 1.0 - pow(-2.0 * x + 2.0, 3.0) / 2.0
    }

    private static func timelineState(elapsed: Double) -> (progress: Double, glow: Double) {
        let t = elapsed.truncatingRemainder(dividingBy: cycleDuration)
        if t < 0.45 {
            return (0.0, 0.0)
        } else if t < 1.45 {
            return (easeInOutCubic((t - 0.45) / 1.0), 0.0)
        } else if t < 2.35 {
            let phase = (t - 1.45) / 0.90
            return (1.0, sin(phase * .pi))
        } else {
            return (1.0 - easeInOutCubic((t - 2.35) / 0.55), 0.0)
        }
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let state: (progress: Double, glow: Double) = reduceMotion
                ? (0.0, 0.0)
                : Self.timelineState(elapsed: max(0.0, context.date.timeIntervalSince(startTime)))

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let offset = currentOffset(progress: state.progress, width: w, height: h)

                ZStack {
                    if let base = baseImage {
                        Image(nsImage: base)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w, height: h)
                    } else {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.15))
                    }

                    if let moving = movingImage {
                        Image(nsImage: moving)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w, height: h)
                            .offset(x: offset.width, y: offset.height)
                    }

                    if let overlay = overlayImage {
                        Image(nsImage: overlay)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w, height: h)
                    }
                }
                .frame(width: w, height: h)
                .clipped()
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        Color.accentColor.opacity(0.14 + 0.30 * state.glow),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: Color.accentColor.opacity(0.06 + 0.18 * state.glow),
                radius: 6 + 10 * state.glow,
                x: 0,
                y: 2
            )
        }
    }

    private func currentOffset(progress p: Double, width w: CGFloat, height h: CGFloat) -> CGSize {
        switch kind {
        case .connectUSBReader:
            let startX = (-25.0 / 1120.0) * w
            let startY = (11.0 / 630.0) * h
            let endX = (146.0 / 1120.0) * w
            let endY = (-63.0 / 630.0) * h
            return CGSize(
                width: startX + (endX - startX) * p,
                height: startY + (endY - startY) * p
            )
        case .placeIButton:
            let endX = (-4.4 / 1120.0) * w
            let endY = (152.0 / 630.0) * h
            return CGSize(
                width: endX * p,
                height: endY * p
            )
        }
    }
}
