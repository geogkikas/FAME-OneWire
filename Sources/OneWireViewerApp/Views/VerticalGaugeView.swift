import SwiftUI

struct VerticalGaugeView: View {
    let title: String
    let value: Double?
    let range: ClosedRange<Double>
    let tickCount: Int

    var body: some View {
        GroupBox(title) {
            GeometryReader { geo in
                let barHeight = max(80, geo.size.height - 20)
                let minVal = range.lowerBound
                let maxVal = range.upperBound
                let span = max(1e-6, maxVal - minVal)
                let clamped = value.map { min(maxVal, max(minVal, $0)) }
                let fraction = clamped.map { ($0 - minVal) / span } ?? 0

                HStack(spacing: 4) {
                    // Left tick labels
                    VStack {
                        ForEach(0..<tickCount, id: \.self) { idx in
                            let val = maxVal - (Double(idx) / Double(max(1, tickCount - 1))) * span
                            Text(String(format: "%.1f", val))
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundStyle(.secondary)
                            if idx < tickCount - 1 { Spacer(minLength: 0) }
                        }
                    }
                    .frame(width: 34, height: barHeight)

                    // Vertical bar
                    ZStack(alignment: .bottom) {
                        Rectangle()
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .border(Color.secondary.opacity(0.6), width: 1)
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.75))
                            .frame(height: max(0, barHeight * fraction))
                    }
                    .frame(width: 24, height: barHeight)

                    // Right tick labels
                    VStack {
                        ForEach(0..<tickCount, id: \.self) { idx in
                            let val = maxVal - (Double(idx) / Double(max(1, tickCount - 1))) * span
                            Text(String(format: "%.0f", val))
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundStyle(.secondary)
                            if idx < tickCount - 1 { Spacer(minLength: 0) }
                        }
                    }
                    .frame(width: 26, height: barHeight)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(4)
        }
        .frame(width: 115)
    }
}
