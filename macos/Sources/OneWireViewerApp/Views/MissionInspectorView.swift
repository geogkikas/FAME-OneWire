import OneWireCore
import SwiftUI

private struct PillOption: Identifiable {
    var id: String { label }
    let label: String
    let isSelected: Bool
    let tint: Color?
}

struct MissionInspectorView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let status: DS1923Status?
    let summary: DS1923MissionSummary?
    let battery: DS1923BatteryEstimate?
    let unit: TemperatureUnit
    let isDownloading: Bool
    let limitSaturationDrift: Bool
    var isClockRunning: Bool = false
    var rtcDriftText: String? = nil
    var isRtcDriftWarning: Bool = false

    @State private var showBatteryPopover = false
    @State private var showPowerSection = true
    @State private var showMissionSection = true
    @State private var showChannelsSection = true
    @State private var showQCSection = true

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

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Section 1: POWER & CLOCK
                    collapsibleSection(title: "POWER & CLOCK", isExpanded: $showPowerSection) {
                        VStack(alignment: .leading, spacing: 8) {
                            if let battery {
                                batteryRow(battery)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("RTC")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                if isClockRunning {
                                    HStack(spacing: 4) {
                                        Text("Running")
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.green)
                                        if let drift = rtcDriftText {
                                            Text("(\(drift))")
                                                .font(.system(size: 12.5).monospacedDigit())
                                                .foregroundStyle(isRtcDriftWarning ? .orange : .secondary)
                                        }
                                    }
                                } else {
                                    Text("Halted")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.orange)
                                }
                            }
                            .padding(.vertical, 3.5)
                        }
                    }

                    sectionDivider

                    if !status.isMissionActive && status.sampleCount == 0 {
                        idleEmptyMissionBlock
                    } else {
                        let isActive = status.isMissionActive
                        let contentOpacity: Double = isActive ? 1.0 : 0.68

                        // Section 2: ACTIVE MISSION / LAST MISSION
                        collapsibleSection(
                            title: isActive ? "ACTIVE MISSION" : "LAST MISSION",
                            badge: isActive
                                ? (text: "Recording", color: .green, showDot: true)
                                : (text: "Stopped", color: .orange, showDot: false),
                            isExpanded: $showMissionSection
                        ) {
                            VStack(alignment: .leading, spacing: 4) {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text("Memory")
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text("\(status.sampleCount) / \(capacity) (\(fillPercent)%)")
                                            .font(.system(size: 12.5).monospacedDigit().weight(.medium))
                                    }
                                    slimBar(fraction: fillFraction, tint: memoryTint)
                                    if status.isMissionActive && remainingSamples > 0 {
                                        Text("~\(formatRemaining(remainingSeconds)) \(status.rolloverEnabled ? "until rollover" : "until full")")
                                            .font(.system(size: 11).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.bottom, 4)

                                kvRow("Sample Rate", "\(status.sampleRateSeconds)s")
                                kvRow("Mission Start", status.missionStartDate.map { Self.statusDateFormatter.string(from: $0) } ?? "—")
                                kvRow("First Sample", status.firstSampleTimestamp.map { Self.statusDateFormatter.string(from: $0) } ?? "—")
                                rolloverRow(status: status)
                                kvRow("Trigger", status.sutaEnabled ? (status.isWaitingForTemperatureAlarm ? "SUTA (Waiting)" : "SUTA") : "Immediate")
                            }
                        }
                        .opacity(contentOpacity)

                        sectionDivider

                        // Section 3: CHANNELS & ALARMS
                        collapsibleSection(title: "CHANNELS & ALARMS", isExpanded: $showChannelsSection) {
                            let tempEnabled = status.tempLoggingEnabled
                            let tempHigh = status.tempHighResolution
                            let tempOptions: [PillOption] = {
                                if status.deviceModel.isDS1921 {
                                    let label = status.deviceModel == .ds1921G ? "0.5 °C" : "0.125 °C"
                                    return [PillOption(label: label, isSelected: true, tint: nil)]
                                }
                                return [
                                    PillOption(label: "Off", isSelected: !tempEnabled, tint: nil),
                                    PillOption(label: "0.5 °C", isSelected: tempEnabled && !tempHigh, tint: nil),
                                    PillOption(label: "0.0625 °C", isSelected: tempEnabled && tempHigh, tint: nil)
                                ]
                            }()

                            VStack(alignment: .leading, spacing: 10) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Temperature")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.secondary)
                                    resolutionPillIndicator(tempOptions)
                                    kvRow(
                                        "Temp Alarms",
                                        alarmRangeText(
                                            low: status.tempAlarmLow.map { String(format: "%.0f%@", unit.convert(fromCelsius: $0), unit.rawValue) },
                                            high: status.tempAlarmHigh.map { String(format: "%.0f%@", unit.convert(fromCelsius: $0), unit.rawValue) }
                                        ),
                                        valueColor: (summary?.tempAlarmBreachCount ?? 0) > 0 ? .orange : nil
                                    )
                                }

                                if status.deviceModel.supportsHumidity {
                                    let rhEnabled = status.humidityLoggingEnabled
                                    let rhHigh = status.humidityHighResolution
                                    let rhOptions: [PillOption] = [
                                        PillOption(label: "Off", isSelected: !rhEnabled, tint: nil),
                                        PillOption(label: "0.6 %RH", isSelected: rhEnabled && !rhHigh, tint: nil),
                                        PillOption(label: "0.04 %RH", isSelected: rhEnabled && rhHigh, tint: nil)
                                    ]

                                    sectionDivider

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Humidity")
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.secondary)
                                        resolutionPillIndicator(rhOptions)
                                        kvRow(
                                            "RH Alarms",
                                            alarmRangeText(
                                                low: status.humidityAlarmLow.map { String(format: "%.0f%%", $0) },
                                                high: status.humidityAlarmHigh.map { String(format: "%.0f%%", $0) }
                                            ),
                                            valueColor: (summary?.rhAlarmBreachCount ?? 0) > 0 ? .orange : nil
                                        )
                                    }
                                }
                            }
                        }
                        .opacity(contentOpacity)

                        // Section 4: QUALITY CONTROL
                        if status.deviceModel.supportsHumidity, let summary {
                            sectionDivider

                            collapsibleSection(title: "QUALITY CONTROL", isExpanded: $showQCSection) {
                                VStack(alignment: .leading, spacing: 4) {
                                    kvRow(
                                        "Over 100 %RH",
                                        "\(summary.over100RHCount) (\(limitSaturationDrift ? "clamped" : "raw"))"
                                    )
                                    kvRow(
                                        "Invalid < 0 %RH",
                                        "\(summary.negativeRHCount)",
                                        valueColor: summary.negativeRHCount > 0 ? .orange : nil
                                    )

                                    if (summary.rhMax ?? 0) >= 95.0 || summary.negativeRHCount > 0 {
                                        Label("Near-saturation or condensation detected.", systemImage: "drop.triangle")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.orange)
                                            .padding(.top, 4)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .opacity(contentOpacity)
                        }
                    }
                }
            }
            .background(AppTheme.sidebar(colorScheme))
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
            .background(AppTheme.sidebar(colorScheme))
        }
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(AppTheme.hairline(colorScheme))
            .frame(height: 1)
    }

    private var idleEmptyMissionBlock: some View {
        VStack(spacing: 10) {
            Image(systemName: "pause.circle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Active Mission")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
            Text("Sensor is idle with empty memory. Click New Mission to configure and start logging.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
    }

    private func collapsibleSection<Content: View>(
        title: String,
        badge: (text: String, color: Color, showDot: Bool)? = nil,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(AppTheme.fluidSpring(reduceMotion: reduceMotion, duration: 0.26)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 0 : -90))
                        .frame(width: 11)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let badge {
                        HStack(spacing: 4) {
                            if badge.showDot {
                                Circle()
                                    .fill(badge.color)
                                    .frame(width: 5, height: 5)
                            }
                            Text(badge.text)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(badge.color)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(badge.color.opacity(colorScheme == .dark ? 0.16 : 0.12), in: Capsule())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactilePressButtonStyle())
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(isExpanded.wrappedValue ? "Double-click to collapse" : "Double-click to expand")

            if isExpanded.wrappedValue {
                content()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            }
        }
    }

    private func batteryRow(_ bat: DS1923BatteryEstimate) -> some View {
        let tint = batteryColor(bat.tier)
        let remainingFraction = max(0.0, min(1.0, (100.0 - bat.estimatedUsedPercent) / 100.0))
        return Button {
            showBatteryPopover.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Battery")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(String(format: "%.0f%%", 100.0 - bat.estimatedUsedPercent)) \(bat.tier.label)")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(tint)
                }
                slimBar(fraction: remainingFraction, tint: tint)
                HStack {
                    Text("Samples")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(bat.idleClockWarning
                        ? "Clock running idle"
                        : "\(bat.totalDeviceSamples) lifetime")
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(bat.idleClockWarning ? .orange : .primary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactilePressButtonStyle())
        .accessibilityLabel("Battery health \(Int(round(100.0 - bat.estimatedUsedPercent))) percent, \(bat.tier.label)")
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

    private func rolloverRow(status: DS1923Status) -> some View {
        let onLabel = status.rolloverOccurred ? "Occurred" : "On"
        let onSelected = status.rolloverEnabled || status.rolloverOccurred
        let onTint: Color? = status.rolloverOccurred ? .red : nil

        return HStack(alignment: .center, spacing: 8) {
            Text("Rollover")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            resolutionPillIndicator([
                PillOption(label: "Off", isSelected: !onSelected, tint: nil),
                PillOption(label: onLabel, isSelected: onSelected, tint: onTint)
            ])
            .frame(width: 128)
        }
        .padding(.vertical, 3.5)
    }

    private func resolutionPillIndicator(_ options: [PillOption]) -> some View {
        HStack(spacing: 2) {
            ForEach(options) { opt in
                let activeFill: Color = opt.tint.map { $0.opacity(colorScheme == .dark ? 0.22 : 0.14) }
                    ?? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.primary.opacity(0.10))
                let activeBorder: Color = opt.tint.map { $0.opacity(0.50) }
                    ?? (colorScheme == .dark ? Color.white.opacity(0.28) : Color.primary.opacity(0.24))
                let activeText: Color = opt.tint ?? .primary

                Text(opt.label)
                    .font(.system(size: 10.5, weight: opt.isSelected ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(opt.isSelected ? activeText : Color.secondary.opacity(0.50))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.vertical, 4.5)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .background(
                        opt.isSelected ? activeFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5.5)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5)
                            .stroke(opt.isSelected ? activeBorder : Color.clear, lineWidth: 0.75)
                    )
            }
        }
        .padding(2)
        .background(
            colorScheme == .dark ? Color.black.opacity(0.28) : Color.primary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(AppTheme.hairline(colorScheme), lineWidth: 0.5)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityValue(options.first(where: \.isSelected)?.label ?? "")
    }

    private func slimBar(fraction: Double, tint: Color) -> some View {
        let clamped = max(0.0, min(1.0, fraction))
        return GeometryReader { geo in
            let fillW = clamped > 0 ? max(4.0, geo.size.width * clamped) : 0.0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.primary.opacity(0.12))
                    .frame(height: 4)
                if fillW > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: fillW, height: 4)
                }
            }
        }
        .frame(height: 4)
    }

    private func kvRow(_ label: String, _ value: String, valueColor: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(valueColor ?? .primary)
                .lineLimit(1)
        }
        .padding(.vertical, 3.5)
    }

    private func batteryColor(_ tier: DS1923BatteryEstimate.HealthTier) -> Color {
        switch tier {
        case .good: return .green
        case .moderate: return .blue
        case .aging: return .orange
        case .replaceSoon: return .red
        }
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
