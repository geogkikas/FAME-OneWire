import OneWireCore
import SwiftUI

struct MissionKPIRowView: View {
    @Environment(\.colorScheme) private var colorScheme
    let summary: DS1923MissionSummary
    let status: DS1923Status
    let unit: TemperatureUnit

    var body: some View {
        HStack(spacing: 14) {
            temperatureCard
            if status.deviceModel.supportsHumidity {
                humidityCard
            }
            samplesCard
        }
    }

    private var temperatureCard: some View {
        let primary = summary.tempMean.map { String(format: "%.2f%@", $0, unit.label) } ?? "—"
        let sdText = summary.tempSD.map { String(format: "± %.2f", $0) }
        let secondary: String = {
            guard let min = summary.tempMin, let max = summary.tempMax else { return "No samples" }
            return String(format: "Min %.2f · Max %.2f", min, max)
        }()

        return kpiCard(
            icon: "thermometer.medium",
            title: "Temperature (\(unit.label))",
            primary: primary,
            sdText: sdText,
            secondary: secondary,
            breachCount: summary.tempAlarmBreachCount,
            tint: .red
        )
    }

    private var humidityCard: some View {
        let primary = summary.rhMean.map { String(format: "%.1f%%", $0) } ?? "—"
        let sdText = summary.rhSD.map { String(format: "± %.1f", $0) }
        let secondary: String = {
            guard let min = summary.rhMin, let max = summary.rhMax else { return "No samples" }
            var text = String(format: "Min %.1f · Max %.1f", min, max)
            if let dpC = summary.dewPointMeanC {
                let dp = unit.convert(fromCelsius: dpC)
                text += String(format: " · Dew %.1f%@", dp, unit.label)
            }
            return text
        }()

        return kpiCard(
            icon: "humidity.fill",
            title: "Humidity (%RH)",
            primary: primary,
            sdText: sdText,
            secondary: secondary,
            breachCount: summary.rhAlarmBreachCount,
            tint: .blue
        )
    }

    private var samplesCard: some View {
        kpiCard(
            icon: "waveform.path.ecg",
            title: "Samples & Span",
            primary: "\(summary.sampleCount)",
            sdText: nil,
            secondary: "Rate \(status.sampleRateSeconds)s · \(formatSpan(summary.durationSeconds))",
            breachCount: 0,
            tint: .indigo
        )
    }

    private func kpiCard(
        icon: String,
        title: String,
        primary: String,
        sdText: String?,
        secondary: String,
        breachCount: Int,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if breachCount > 0 {
                    Text("\(breachCount) alarm")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(primary)
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let sdText {
                    Text(sdText)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Text(secondary)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [tint.opacity(colorScheme == .dark ? 0.08 : 0.05), AppTheme.card(colorScheme)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(AppTheme.border(colorScheme), lineWidth: 0.75)
        )
        .shadow(color: AppTheme.cardShadow(colorScheme), radius: 8, y: 3)
    }

    private func formatSpan(_ seconds: TimeInterval) -> String {
        let totalHours = Int(seconds / 3600)
        let days = totalHours / 24
        let hours = totalHours % 24
        if days > 0 { return "\(days)d \(hours)h" }
        let mins = Int((seconds.truncatingRemainder(dividingBy: 3600)) / 60)
        return "\(hours)h \(mins)m"
    }
}
