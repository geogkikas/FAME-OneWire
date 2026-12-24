import OneWireCore
import SwiftUI

struct MissionInspectorView: View {
    @Environment(\.colorScheme) private var colorScheme
    let status: DS1923Status?
    let summary: DS1923MissionSummary?
    let battery: DS1923BatteryEstimate?
    let unit: TemperatureUnit
    let isDownloading: Bool
    let limitSaturationDrift: Bool

    @State private var showBatteryPopover = false

    private static let statusDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    var body: some View {
        if let status {
            let capacity = DS1923DataLogLayout(
                tempEnabled: status.tempLoggingEnabled,
                humidityEnabled: status.humidityLoggingEnabled,
                tempHighRes: status.tempHighResolution,
                humidityHighRes: status.humidityHighResolution,
                totalBytes: status.deviceModel.dataLogCapacityBytes
            ).capacitySamples
            let fillFraction = capacity > 0 ? min(1.0, Double(status.sampleCount) / Double(capacity)) : 0.0
            let fillPercent = Int(round(fillFraction * 100))
            let memoryTint: Color = status.rolloverOccurred ? .red : (fillFraction > 0.85 ? .orange : .accentColor)
            let remainingSamples = max(0, capacity - status.sampleCount)
            let remainingSeconds = TimeInterval(remainingSamples * max(1, status.sampleRateSeconds))

            VStack(alignment: .leading, spacing: 0) {
                if let battery {
                    batteryHeaderCard(battery)
                    Divider()
                }

                HStack {
                    Label("Mission Status", systemImage: "info.circle")
                        .font(.headline)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // Memory Usage Card
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("Memory Usage", systemImage: "internaldrive")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(status.sampleCount) / \(capacity) (\(fillPercent)%)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                            }
                            ProgressView(value: fillFraction)
                                .progressViewStyle(.linear)
                                .tint(memoryTint)
                            if status.isMissionActive && remainingSamples > 0 {
                                Text("~\(formatRemaining(remainingSeconds)) \(status.rolloverEnabled ? "until rollover" : "until full")")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .background(AppTheme.elevated(colorScheme), in: RoundedRectangle(cornerRadius: 8))

                        // Mission Timing & Mode Card
                        VStack(alignment: .leading, spacing: 0) {
                            statusRow("Sample Rate", "Every \(status.sampleRateSeconds)s")
                            Divider()
                            statusRow("Mission Start", status.missionStartDate.map { Self.statusDateFormatter.string(from: $0) } ?? "—")
                            Divider()
                            statusRow("First Sample", status.firstSampleTimestamp.map { Self.statusDateFormatter.string(from: $0) } ?? "—")
                            Divider()
                            rolloverStatusRow(status: status)
                            Divider()
                            statusRow("Trigger", status.sutaEnabled ? (status.isWaitingForTemperatureAlarm ? "SUTA (Waiting)" : "SUTA") : "Immediate")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(AppTheme.elevated(colorScheme), in: RoundedRectangle(cornerRadius: 8))

                        // Channel Mini-Cards
                        HStack(spacing: 8) {
                            let tempResText: String = {
                                guard status.tempLoggingEnabled else { return "Disabled" }
                                if status.deviceModel.isDS1921 {
                                    return status.deviceModel == .ds1921G ? "0.5 °C · 8-bit" : "0.125 °C · 8-bit"
                                }
                                if status.deviceModel == .ds1925 {
                                    return status.tempHighResolution ? "0.0625 °C · 16-bit" : "0.5 °C · 8-bit"
                                }
                                return status.tempHighResolution ? "0.0625 °C · 11-bit" : "0.5 °C · 8-bit"
                            }()
                            channelMiniCard(
                                icon: "thermometer.medium",
                                title: "Temp",
                                tint: .red,
                                resolution: tempResText,
                                qualityLabel: status.tempLoggingEnabled ? (status.tempHighResolution ? "High" : "Low") : "Off",
                                qualityColor: status.tempLoggingEnabled ? (status.tempHighResolution ? Color.green : Color.orange) : Color.secondary,
                                alarms: alarmRangeText(
                                    low: status.tempAlarmLow.map { String(format: "%.0f%@", unit.convert(fromCelsius: $0), unit.rawValue) },
                                    high: status.tempAlarmHigh.map { String(format: "%.0f%@", unit.convert(fromCelsius: $0), unit.rawValue) }
                                ),
                                breachCount: summary?.tempAlarmBreachCount ?? 0
                            )
                            if status.deviceModel.supportsHumidity {
                                channelMiniCard(
                                    icon: "humidity.fill",
                                    title: "Humidity",
                                    tint: .blue,
                                    resolution: status.humidityLoggingEnabled
                                        ? (status.humidityHighResolution ? "0.04 %RH · 12-bit" : "0.6 %RH · 8-bit")
                                        : "Disabled",
                                    qualityLabel: status.humidityLoggingEnabled ? (status.humidityHighResolution ? "High" : "Low") : "Off",
                                    qualityColor: status.humidityLoggingEnabled ? (status.humidityHighResolution ? Color.green : Color.orange) : Color.secondary,
                                    alarms: alarmRangeText(
                                        low: status.humidityAlarmLow.map { String(format: "%.0f%%", $0) },
                                        high: status.humidityAlarmHigh.map { String(format: "%.0f%%", $0) }
                                    ),
                                    breachCount: summary?.rhAlarmBreachCount ?? 0
                                )
                            }
                        }

                        // Quality Control Card
                        if status.deviceModel.supportsHumidity, let summary {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Quality Control", systemImage: "checkmark.shield")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)

                                VStack(spacing: 0) {
                                    statusRow(
                                        "Over 100 %RH",
                                        "\(summary.over100RHCount) (\(limitSaturationDrift ? "clamped" : "raw"))"
                                    )
                                    Divider()
                                    statusRow(
                                        "Invalid < 0 %RH",
                                        "\(summary.negativeRHCount)",
                                        highlight: summary.negativeRHCount > 0 ? .orange : nil
                                    )
                                    if let maxDpC = summary.dewPointMaxC {
                                        Divider()
                                        let maxDp = unit.convert(fromCelsius: maxDpC)
                                        statusRow("Max Dew Point", String(format: "%.1f %@", maxDp, unit.label))
                                    }
                                }

                                if (summary.rhMax ?? 0) >= 95.0 || summary.negativeRHCount > 0 {
                                    Label("Near-saturation or condensation conditions detected.", systemImage: "drop.triangle")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(10)
                            .background(AppTheme.elevated(colorScheme), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(14)
                }
            }
        } else {
            VStack {
                Spacer()
                if isDownloading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    ContentUnavailableView("No Mission Status", systemImage: "info.circle", description: Text("Click Refresh to read the DS1923."))
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func batteryHeaderCard(_ bat: DS1923BatteryEstimate) -> some View {
        let tint = batteryColor(bat.tier)
        let remainingFraction = max(0.0, min(1.0, (100.0 - bat.estimatedUsedPercent) / 100.0))
        return Button {
            showBatteryPopover.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: batteryIcon(bat.tier))
                        .foregroundStyle(tint)
                    Text("Battery Estimate")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(bat.tier.label) (\(String(format: "%.0f%%", 100.0 - bat.estimatedUsedPercent)))")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                }

                ProgressView(value: remainingFraction)
                    .progressViewStyle(.linear)
                    .tint(tint)

                Text(bat.idleClockWarning
                    ? "Clock running while idle (Halt to save)"
                    : "\(bat.totalDeviceSamples) lifetime samples")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(bat.idleClockWarning ? .orange : .secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(colorScheme == .dark ? 0.10 : 0.06), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(tint.opacity(0.25), lineWidth: 0.5)
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .help("Click for Battery Health Estimate details")
        .popover(isPresented: $showBatteryPopover, arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Battery Health Estimate")
                    .font(.headline)
                Text("Lifetime samples: \(bat.totalDeviceSamples) / ~\(bat.referenceBudgetSamples)")
                    .font(.caption.monospacedDigit())
                Text("Estimated wear: \(String(format: "%.1f%%", bat.estimatedUsedPercent))")
                    .font(.caption.monospacedDigit())
                Divider()
                Text("Note: The DS1923 has no hardware voltage sensor. This estimate uses the permanent Total Device Samples counter against datasheet budgets; calendar age (5–10 yrs) and high temperatures also reduce cell life.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(width: 290)
        }
    }

    private func batteryIcon(_ tier: DS1923BatteryEstimate.HealthTier) -> String {
        switch tier {
        case .good: return "battery.100percent"
        case .moderate: return "battery.50percent"
        case .aging: return "battery.25percent"
        case .replaceSoon: return "battery.0percent"
        }
    }

    private func batteryColor(_ tier: DS1923BatteryEstimate.HealthTier) -> Color {
        switch tier {
        case .good: return .green
        case .moderate: return .blue
        case .aging: return .orange
        case .replaceSoon: return .red
        }
    }

    private func rolloverStatusRow(status: DS1923Status) -> some View {
        let labelText: String
        let iconName: String
        let badgeColor: Color
        if status.rolloverOccurred {
            labelText = "Occurred"
            iconName = "arrow.triangle.2.circlepath"
            badgeColor = Color.red
        } else if status.rolloverEnabled {
            labelText = "On"
            iconName = "arrow.triangle.2.circlepath"
            badgeColor = Color.orange
        } else {
            labelText = "Off"
            iconName = "lock.shield"
            badgeColor = Color.green
        }
        return HStack(alignment: .center, spacing: 8) {
            Text("Rollover")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Label(labelText, systemImage: iconName)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(badgeColor.opacity(status.rolloverEnabled ? 0.16 : 0.14), in: Capsule())
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.vertical, 4)
    }

    private func channelMiniCard(
        icon: String,
        title: String,
        tint: Color,
        resolution: String,
        qualityLabel: String,
        qualityColor: Color,
        alarms: String,
        breachCount: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Label(title, systemImage: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Spacer(minLength: 4)
                Text(qualityLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(qualityColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(qualityColor.opacity(0.15), in: Capsule())
                    .fixedSize()
            }
            Text(resolution)
                .font(.caption.monospacedDigit().weight(.medium))
            Text("Alarms: \(alarms)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if breachCount > 0 {
                Text("\(breachCount) breach(es)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.elevated(colorScheme), in: RoundedRectangle(cornerRadius: 8))
    }

    private func statusRow(_ label: String, _ value: String, highlight: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(highlight ?? .primary)
                .lineLimit(1)
        }
        .padding(.vertical, 5)
    }

    private func alarmRangeText(low: String?, high: String?) -> String {
        switch (low, high) {
        case (nil, nil): return "Disabled"
        case let (l?, h?): return "\(l) .. \(h)"
        case let (l?, nil): return "Low \(l)"
        case let (nil, h?): return "High \(h)"
        }
    }

    private func formatRemaining(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int(seconds / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let mins = totalMinutes % 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(mins)m"
    }
}
