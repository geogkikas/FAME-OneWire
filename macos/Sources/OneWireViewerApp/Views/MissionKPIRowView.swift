import OneWireCore
import SwiftUI

struct MissionKPIRowView: View {
    @Environment(\.colorScheme) private var colorScheme
    let summary: DS1923MissionSummary
    let status: DS1923Status
    let unit: TemperatureUnit

    private var memoryCapacity: Int {
        DS1923DataLogLayout(
            tempEnabled: status.tempLoggingEnabled,
            humidityEnabled: status.humidityLoggingEnabled,
            tempHighRes: status.tempHighResolution,
            humidityHighRes: status.humidityHighResolution,
            totalBytes: status.deviceModel.dataLogCapacityBytes
        ).capacitySamples
    }

    var body: some View {
        HStack(spacing: 0) {
            temperatureColumn

            Rectangle()
                .fill(AppTheme.hairline(colorScheme))
                .frame(width: 1)

            if status.deviceModel.supportsHumidity {
                humidityColumn

                Rectangle()
                    .fill(AppTheme.hairline(colorScheme))
                    .frame(width: 1)
            }

            samplesColumn
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(AppTheme.canvas(colorScheme))
    }

    private var temperatureColumn: some View {
        let value = summary.tempMean.map { String(format: "%.2f", $0) } ?? "—"
        let sd = summary.tempSD.map { String(format: "± %.2f", $0) }
        let leftMeta = summary.tempMin.map { String(format: "%.1f", $0) } ?? "No samples"
        let rightMeta = summary.tempMax.map { String(format: "%.1f %@", $0, unit.label) } ?? ""
        let dist = distributionFractions(
            minVal: summary.tempMin,
            q25: summary.tempQ25,
            q75: summary.tempQ75,
            mean: summary.tempMean,
            maxVal: summary.tempMax
        )

        return telemetryColumn(
            title: "Temperature",
            value: value,
            unitText: summary.tempMean != nil ? unit.label : nil,
            sdText: sd,
            breachCount: summary.tempAlarmBreachCount,
            tint: Color(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0),
            hasData: summary.tempMin != nil && summary.tempMax != nil,
            barStart: dist.start,
            barEnd: dist.end,
            meanFrac: dist.mean,
            leftMeta: leftMeta,
            rightMeta: rightMeta
        )
    }

    private var humidityColumn: some View {
        let value = summary.rhMean.map { String(format: "%.1f", $0) } ?? "—"
        let sd = summary.rhSD.map { String(format: "± %.1f", $0) }
        let leftMeta = summary.rhMin.map { String(format: "%.1f", $0) } ?? "No samples"
        let rightMeta = summary.rhMax.map { String(format: "%.1f %%RH", $0) } ?? ""
        let dist = distributionFractions(
            minVal: summary.rhMin,
            q25: summary.rhQ25,
            q75: summary.rhQ75,
            mean: summary.rhMean,
            maxVal: summary.rhMax
        )

        return telemetryColumn(
            title: "Humidity",
            value: value,
            unitText: summary.rhMean != nil ? "%RH" : nil,
            sdText: sd,
            breachCount: summary.rhAlarmBreachCount,
            tint: Color(red: 56.0 / 255.0, green: 189.0 / 255.0, blue: 248.0 / 255.0),
            hasData: summary.rhMin != nil && summary.rhMax != nil,
            barStart: dist.start,
            barEnd: dist.end,
            meanFrac: dist.mean,
            leftMeta: leftMeta,
            rightMeta: rightMeta
        )
    }

    private var samplesColumn: some View {
        let capacity = max(1, memoryCapacity)
        let fillFraction = min(1.0, Double(status.sampleCount) / Double(capacity))
        let fillPct = Int(round(fillFraction * 100))
        let formattedCount = Self.countFormatter.string(from: NSNumber(value: summary.sampleCount)) ?? "\(summary.sampleCount)"
        let meta = "\(fillPct)% · \(status.sampleRateSeconds)s · \(formatSpan(summary.durationSeconds))"

        return telemetryColumn(
            title: "Samples",
            value: formattedCount,
            unitText: nil,
            sdText: nil,
            breachCount: 0,
            tint: colorScheme == .dark ? Color.white.opacity(0.60) : Color.secondary,
            hasData: status.sampleCount > 0,
            barStart: 0.0,
            barEnd: fillFraction,
            meanFrac: nil,
            leftMeta: meta,
            rightMeta: "\(status.sampleCount) / \(capacity)"
        )
    }

    private func telemetryColumn(
        title: String,
        value: String,
        unitText: String?,
        sdText: String?,
        breachCount: Int,
        tint: Color,
        hasData: Bool,
        barStart: Double,
        barEnd: Double,
        meanFrac: Double?,
        leftMeta: String,
        rightMeta: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if breachCount > 0 {
                    Text("\(breachCount) alarm")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    .tracking(-0.5)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let unitText {
                    Text(unitText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                if let sdText {
                    Text(sdText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
            }

            // Distribution bar: full track = Min..Max, colored bar = Q25..Q75, white tick = Mean
            GeometryReader { geo in
                let w = geo.size.width
                let start = max(0.0, min(1.0, barStart))
                let end = max(start, min(1.0, barEnd))
                let rawWidth = w * (end - start)
                let segWidth = hasData ? max(6.0, rawWidth) : 0.0
                let centerX = w * ((start + end) * 0.5)
                let xOff = min(max(0.0, centerX - segWidth * 0.5), max(0.0, w - segWidth))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.primary.opacity(0.12))
                        .frame(height: 4)
                    if segWidth > 0 {
                        Capsule()
                            .fill(tint)
                            .frame(width: segWidth, height: 4)
                            .offset(x: xOff)
                    }
                    if hasData, let m = meanFrac {
                        let clampedM = max(0.0, min(1.0, m))
                        let tickX = min(max(0.0, w * clampedM - 1.0), max(0.0, w - 2.0))
                        RoundedRectangle(cornerRadius: 1)
                            .fill(colorScheme == .dark ? Color.white : Color.primary)
                            .frame(width: 2, height: 10)
                            .offset(x: tickX)
                    }
                }
                .frame(height: 10, alignment: .center)
            }
            .frame(height: 10)

            HStack {
                Text(leftMeta)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(rightMeta)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func distributionFractions(
        minVal: Double?,
        q25: Double?,
        q75: Double?,
        mean: Double?,
        maxVal: Double?
    ) -> (start: Double, end: Double, mean: Double?) {
        guard let lo = minVal, let hi = maxVal else { return (0.0, 0.0, nil) }
        let span = hi - lo
        guard span > 0 else { return (0.5, 0.5, 0.5) }
        let q1 = q25.map { max(0.0, min(1.0, ($0 - lo) / span)) } ?? 0.25
        let q3 = q75.map { max(q1, min(1.0, ($0 - lo) / span)) } ?? 0.75
        let m = mean.map { max(0.0, min(1.0, ($0 - lo) / span)) }
        return (q1, q3, m)
    }

    private static let countFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.locale = Locale(identifier: "en_US_POSIX")
        return nf
    }()

    private func formatSpan(_ seconds: TimeInterval) -> String {
        let totalHours = Int(seconds / 3600)
        let days = totalHours / 24
        let hours = totalHours % 24
        if days > 0 { return "\(days)d \(hours)h" }
        let mins = Int((seconds.truncatingRemainder(dividingBy: 3600)) / 60)
        return "\(hours)h \(mins)m"
    }
}
