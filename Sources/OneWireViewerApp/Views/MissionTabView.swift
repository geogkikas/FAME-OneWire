import OneWireCore
import SwiftUI

struct MissionTabView: View {
    @ObservedObject var vm: OneWireViewModel
    @State private var showBatteryPopover = false
    @State private var showCalibrationPopover = false

    private static let statusDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top Status Pills + Compact Actions
            HStack(spacing: 10) {
                statusBadgesBar
                Spacer(minLength: 8)
                actionButtonsBar
            }

            if vm.isBusy {
                ProgressView(value: vm.downloadProgress)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
            }

            // 4 KPI Summary Cards
            if let summary = vm.missionSummary, let status = vm.missionData?.status {
                kpiSummaryRow(summary: summary, status: status)
                qcWarningBannerIfNeeded(summary: summary, status: status)
            }

            // Side-by-Side Combined Plots + Mission Status Inspector
            HStack(alignment: .top, spacing: 12) {
                combinedChartView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(.separator.opacity(0.45), lineWidth: 0.5)
                    )

                missionStatusView
                    .frame(width: 300)
                    .frame(maxHeight: .infinity)
                    .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(.separator.opacity(0.45), lineWidth: 0.5)
                    )
            }
        }
        .padding(14)
        .sheet(isPresented: $vm.showInitializeMissionSheet) {
            InitializeNewMissionSheet(
                presets: vm.studyPresets,
                onSavePreset: { name, cfg in vm.savePreset(name: name, config: cfg) },
                onDeletePreset: { id in vm.deletePreset(id: id) },
                onConfirm: { config in Task { await vm.startNewMission(config: config) } }
            )
        }
        .sheet(isPresented: $vm.showTurnaroundSheet) {
            DownloadAndRestartSheet(vm: vm)
        }
        .alert("Overwrite Active / Existing Mission?", isPresented: $vm.showOverwriteMissionAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Continue", role: .destructive) {
                vm.showInitializeMissionSheet = true
            }
        } message: {
            Text("Starting a new mission will stop any active mission and clear all stored readings in the DS1923. Make sure you have exported your CSV data first.")
        }
    }

    @ViewBuilder
    private var statusBadgesBar: some View {
        HStack(spacing: 8) {
            if let status = vm.missionData?.status {
                Label(
                    status.isMissionActive ? "Active Mission" : "Stopped",
                    systemImage: status.isMissionActive ? "record.circle" : "stop.circle"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(status.isMissionActive ? .green : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background((status.isMissionActive ? Color.green : Color.secondary).opacity(0.12), in: Capsule())

                if !vm.isMinimalMode {
                    if !vm.isClockRunning {
                        Label("Clock Halted", systemImage: "pause.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(.orange.opacity(0.12), in: Capsule())
                    } else if let clock = vm.deviceClock {
                        let drift = Int(round(Date().timeIntervalSince(clock)))
                        let driftColor: Color = abs(drift) > 5 ? .orange : .secondary
                        Label("Drift: \(drift >= 0 ? "+" : "")\(drift)s", systemImage: "clock")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(driftColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(driftColor.opacity(0.12), in: Capsule())
                    }
                }
            }
        }
    }

    private var actionButtonsBar: some View {
        HStack(spacing: 8) {
            Button {
                vm.showTurnaroundSheet = true
            } label: {
                Label("Download & Restart…", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!vm.canDownloadAndRestart)
            .help(vm.canDownloadAndRestart ? "Download CSVs, verify on disk, sync clock, and start next mission" : "No mission data on device — use New Mission instead")
            .fixedSize()

            Button {
                Task { await vm.refreshMissionResults() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(vm.isBusy || vm.selectedDS1923Driver == nil)
            .fixedSize()

            Button {
                vm.requestStartNewMission()
            } label: {
                Label("New Mission…", systemImage: "play.circle")
            }
            .disabled(!vm.canStartNewMission)
            .help(vm.canStartNewMission ? "Configure and start a new mission" : "Stop the active mission first, or use Download & Restart")
            .fixedSize()

            Button(role: .destructive) {
                Task { await vm.disableMission() }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .disabled(!vm.canStopMission)
            .help(vm.canStopMission ? "Stop the currently active mission" : "No active mission to stop")
            .fixedSize()

            Button {
                showCalibrationPopover.toggle()
            } label: {
                Label("Calibration", systemImage: "slider.horizontal.3")
            }
            .fixedSize()
            .popover(isPresented: $showCalibrationPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Humidity Calibration")
                        .font(.headline)
                    Toggle("Factory Calibration (Page 18)", isOn: $vm.factoryHumidityCalibration)
                    Toggle("%RH Temperature Compensation", isOn: $vm.tempCompensatedHumidity)
                    Toggle("Saturation Drift Compensation", isOn: $vm.saturationDriftCompensated)
                    Toggle("Limit %RH to 0%–100%", isOn: $vm.limitSaturationDrift)
                }
                .toggleStyle(.checkbox)
                .padding(14)
                .frame(width: 265, alignment: .leading)
            }

            Menu {
                Button("Export Temperature CSV…") { vm.exportCSV(.temperature) }
                Button("Export Humidity CSV…") { vm.exportCSV(.humidity) }
                Button("Export Combined CSV…") { vm.exportCSV(.combined) }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .fixedSize()
            .disabled(!vm.canExportMission)
        }
        .controlSize(.regular)
    }

    private func kpiSummaryRow(summary: DS1923MissionSummary, status: DS1923Status) -> some View {
        HStack(spacing: 10) {
            kpiCard(
                icon: "thermometer.medium",
                title: "Temperature (\(vm.temperatureUnit.label))",
                primary: summary.tempMean.map { String(format: "%.2f%@", $0, vm.temperatureUnit.label) } ?? "—",
                secondary: (summary.tempMin != nil && summary.tempMax != nil)
                    ? String(format: "Min %.2f · Max %.2f", summary.tempMin!, summary.tempMax!)
                    : "No samples",
                tint: .red
            )

            kpiCard(
                icon: "humidity.fill",
                title: "Humidity (%RH)",
                primary: summary.rhMean.map { String(format: "%.1f%%", $0) } ?? "—",
                secondary: (summary.rhMin != nil && summary.rhMax != nil)
                    ? String(format: "Min %.1f · Max %.1f", summary.rhMin!, summary.rhMax!)
                    : "No samples",
                tint: .blue
            )

            kpiCard(
                icon: "waveform.path.ecg",
                title: "Samples & Span",
                primary: "\(summary.sampleCount)",
                secondary: "Rate \(status.sampleRateSeconds)s · \(formatSpan(summary.durationSeconds))",
                tint: .primary
            )

            if let bat = vm.batteryEstimate {
                Button {
                    showBatteryPopover.toggle()
                } label: {
                    kpiCard(
                        icon: batteryIcon(bat.tier),
                        title: "Battery Estimate",
                        primary: "\(bat.tier.label) (\(String(format: "%.0f%%", 100.0 - bat.estimatedUsedPercent)))",
                        secondary: bat.idleClockWarning
                            ? "Clock running while idle (Halt to save)"
                            : "\(bat.totalDeviceSamples) lifetime samples",
                        tint: batteryColor(bat.tier)
                    )
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showBatteryPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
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
                    .padding(12)
                    .frame(width: 280)
                }
            }
        }
    }

    private func kpiCard(icon: String, title: String, primary: String, secondary: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(primary)
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
            Text(secondary)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(.separator.opacity(0.45), lineWidth: 0.5)
        )
    }

    private func qcNotes(summary: DS1923MissionSummary, status: DS1923Status) -> [String] {
        var notes: [String] = []
        if summary.negativeRHCount > 0 {
            notes.append("\(summary.negativeRHCount) sample(s) < 0 %RH (sensor error / condensation)")
        }
        if summary.over100RHCount > 0 && !vm.limitSaturationDrift {
            notes.append("\(summary.over100RHCount) sample(s) > 100 %RH")
        }
        if status.rolloverOccurred {
            notes.append("Memory rollover occurred")
        }
        return notes
    }

    @ViewBuilder
    private func qcWarningBannerIfNeeded(summary: DS1923MissionSummary, status: DS1923Status) -> some View {
        let notes = qcNotes(summary: summary, status: status)
        if !notes.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("QC Notice: " + notes.joined(separator: " · "))
                    .font(.caption)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var combinedChartView: some View {
        CombinedMissionChartView(
            tempPoints: temperaturePoints,
            rhPoints: humidityPoints,
            tempUnit: vm.temperatureUnit,
            isLoading: vm.isBusy
        )
    }

    private var temperaturePoints: [MissionChartPoint] {
        (vm.missionData?.samples ?? []).compactMap { sample in
            guard let tC = sample.calibratedTemperatureC else { return nil }
            return MissionChartPoint(
                id: sample.index,
                date: sample.timestamp,
                value: vm.temperatureUnit.convert(fromCelsius: tC)
            )
        }
    }

    private var humidityPoints: [MissionChartPoint] {
        guard let data = vm.missionData else { return [] }
        let evals = data.evaluatedHumidityValues(
            factoryCalibrated: vm.factoryHumidityCalibration,
            tempCompensated: vm.tempCompensatedHumidity,
            saturationDriftCompensated: vm.saturationDriftCompensated,
            limitSaturationDrift: vm.limitSaturationDrift
        )
        return data.samples.enumerated().compactMap { idx, sample in
            guard let rh = evals[idx]?.value else { return nil }
            return MissionChartPoint(id: sample.index, date: sample.timestamp, value: rh)
        }
    }

    @ViewBuilder
    private var missionStatusView: some View {
        if let status = vm.missionData?.status {
            let capacity = DS1923DataLogLayout(
                tempEnabled: status.tempLoggingEnabled,
                humidityEnabled: status.humidityLoggingEnabled,
                tempHighRes: status.tempHighResolution,
                humidityHighRes: status.humidityHighResolution
            ).capacitySamples
            let fillFraction = capacity > 0 ? min(1.0, Double(status.sampleCount) / Double(capacity)) : 0.0
            let fillPercent = Int(round(fillFraction * 100))
            let memoryTint: Color = status.rolloverOccurred ? .red : (fillFraction > 0.85 ? .orange : .accentColor)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label("Mission Status", systemImage: "info.circle")
                        .font(.headline)
                    Spacer()
                    Text(status.isMissionActive ? "Active" : "Stopped")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(status.isMissionActive ? .green : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((status.isMissionActive ? Color.green : Color.secondary).opacity(0.14), in: Capsule())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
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
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))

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
                        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))

                        // Channel Mini-Cards
                        HStack(spacing: 8) {
                            channelMiniCard(
                                icon: "thermometer.medium",
                                title: "Temp",
                                tint: .red,
                                resolution: status.tempLoggingEnabled
                                    ? (status.tempHighResolution ? "0.0625 °C · 11-bit" : "0.5 °C · 8-bit")
                                    : "Disabled",
                                qualityLabel: status.tempLoggingEnabled ? (status.tempHighResolution ? "High" : "Low") : "Off",
                                qualityColor: status.tempLoggingEnabled ? (status.tempHighResolution ? Color.green : Color.orange) : Color.secondary,
                                alarms: alarmRangeText(
                                    low: status.tempAlarmLow.map { String(format: "%.0f%@", vm.temperatureUnit.convert(fromCelsius: $0), vm.temperatureUnit.rawValue) },
                                    high: status.tempAlarmHigh.map { String(format: "%.0f%@", vm.temperatureUnit.convert(fromCelsius: $0), vm.temperatureUnit.rawValue) }
                                )
                            )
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
                                )
                            )
                        }

                        // Device Lifetime Card
                        if let bat = vm.batteryEstimate {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label("Lifetime Samples", systemImage: batteryIcon(bat.tier))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(bat.totalDeviceSamples)")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                }
                                ProgressView(value: min(1.0, bat.estimatedUsedPercent / 100.0))
                                    .progressViewStyle(.linear)
                                    .tint(batteryColor(bat.tier))
                            }
                            .padding(10)
                            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(12)
                }
            }
        } else {
            VStack {
                Spacer()
                if vm.isBusy {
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
        alarms: String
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
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 8))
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

    private func formatSpan(_ seconds: TimeInterval) -> String {
        let totalHours = Int(seconds / 3600)
        let days = totalHours / 24
        let hours = totalHours % 24
        if days > 0 { return "\(days)d \(hours)h" }
        let mins = Int((seconds.truncatingRemainder(dividingBy: 3600)) / 60)
        return "\(hours)h \(mins)m"
    }
}
