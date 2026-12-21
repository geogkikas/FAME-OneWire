import OneWireCore
import SwiftUI

struct MissionTabView: View {
    @ObservedObject var vm: OneWireViewModel
    @State private var showBatteryPopover = false

    private static let windowsDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE MMM dd HH:mm:ss zzz yyyy"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Status + Primary Action Bar
            HStack(spacing: 10) {
                statusBadgesBar
                Spacer()
                actionButtonsBar
            }

            // KPI Summary Cards + Battery Health Estimate
            if let summary = vm.missionSummary, let status = vm.missionData?.status {
                kpiSummaryRow(summary: summary, status: status)
                qcWarningBannerIfNeeded(summary: summary, status: status)
            }

            // Compact Calibration Bar
            HStack(spacing: 14) {
                Label("Calibration", systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Toggle("Factory (Page 18)", isOn: $vm.factoryHumidityCalibration)
                Toggle("Temp Comp", isOn: $vm.tempCompensatedHumidity)
                Toggle("Saturation Drift", isOn: $vm.saturationDriftCompensated)
                Toggle("Clamp 0–100%", isOn: $vm.limitSaturationDrift)
                Spacer()
            }
            .toggleStyle(.checkbox)
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))

            if vm.isBusy {
                ProgressView(value: vm.downloadProgress) {
                    Text("Reading DS1923 mission data (CRC-16 verified)...")
                        .font(.caption)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                combinedChartView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(.separator.opacity(0.6), lineWidth: 0.5)
                    )

                missionStatusView
                    .frame(width: 315)
                    .frame(maxHeight: .infinity)
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(.separator.opacity(0.6), lineWidth: 0.5)
                    )
            }
        }
        .padding(12)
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
                Label(status.isMissionActive ? "Active Mission" : "Stopped", systemImage: status.isMissionActive ? "record.circle" : "stop.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(status.isMissionActive ? .green : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((status.isMissionActive ? Color.green : Color.secondary).opacity(0.12), in: Capsule())

                if !vm.isClockRunning {
                    Label("Clock Halted", systemImage: "pause.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.orange.opacity(0.12), in: Capsule())
                } else if let clock = vm.deviceClock {
                    let drift = Int(round(Date().timeIntervalSince(clock)))
                    let driftColor: Color = abs(drift) > 5 ? .orange : .secondary
                    Label("Drift: \(drift >= 0 ? "+" : "")\(drift)s", systemImage: "clock")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(driftColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(driftColor.opacity(0.12), in: Capsule())
                }

                if let bat = vm.batteryEstimate {
                    Button {
                        showBatteryPopover.toggle()
                    } label: {
                        Label("Battery: \(bat.tier.label)", systemImage: batteryIcon(bat.tier))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(batteryColor(bat.tier))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(batteryColor(bat.tier).opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showBatteryPopover) {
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
    }

    private var actionButtonsBar: some View {
        HStack(spacing: 8) {
            Button {
                vm.showTurnaroundSheet = true
            } label: {
                Label("Download & Restart…", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)

            Button {
                Task { await vm.refreshMissionResults() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }

            Button {
                vm.requestStartNewMission()
            } label: {
                Label("New Mission…", systemImage: "play.circle")
            }

            Button(role: .destructive) {
                Task { await vm.disableMission() }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }

            Menu {
                Button("Export Temperature CSV…") { vm.exportCSV(.temperature) }
                Button("Export Humidity CSV…") { vm.exportCSV(.humidity) }
                Button("Export Combined CSV…") { vm.exportCSV(.combined) }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(vm.missionData == nil)
        }
        .controlSize(.regular)
        .disabled(vm.isBusy)
    }

    private func kpiSummaryRow(summary: DS1923MissionSummary, status: DS1923Status) -> some View {
        HStack(spacing: 10) {
            kpiCard(
                title: "Temperature (\(vm.temperatureUnit.label))",
                primary: summary.tempMean.map { String(format: "%.2f%@", $0, vm.temperatureUnit.label) } ?? "—",
                secondary: (summary.tempMin != nil && summary.tempMax != nil)
                    ? String(format: "Min %.2f · Max %.2f", summary.tempMin!, summary.tempMax!)
                    : "No samples",
                tint: .red
            )

            kpiCard(
                title: "Humidity (%RH)",
                primary: summary.rhMean.map { String(format: "%.1f%%", $0) } ?? "—",
                secondary: (summary.rhMin != nil && summary.rhMax != nil)
                    ? String(format: "Min %.1f · Max %.1f", summary.rhMin!, summary.rhMax!)
                    : "No samples",
                tint: .blue
            )

            kpiCard(
                title: "Samples & Span",
                primary: "\(summary.sampleCount)",
                secondary: "Rate \(status.sampleRateSeconds)s · \(formatSpan(summary.durationSeconds))",
                tint: .primary
            )

            if let bat = vm.batteryEstimate {
                kpiCard(
                    title: "Battery Estimate",
                    primary: "\(bat.tier.label) (\(String(format: "%.0f%%", 100.0 - bat.estimatedUsedPercent)))",
                    secondary: bat.idleClockWarning
                        ? "Clock running while idle (Halt to save)"
                        : "\(bat.totalDeviceSamples) lifetime samples",
                    tint: batteryColor(bat.tier)
                )
            }
        }
    }

    private func kpiCard(title: String, primary: String, secondary: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(primary)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
            Text(secondary)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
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
        let tempPoints = temperaturePoints
        let rhPoints = humidityPoints
        CombinedMissionChartView(
            tempPoints: tempPoints,
            rhPoints: rhPoints,
            tempUnit: vm.temperatureUnit,
            onExportCombinedCSV: { vm.exportCSV(.combined) }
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
        let rhs = data.humidityValues(
            factoryCalibrated: vm.factoryHumidityCalibration,
            tempCompensated: vm.tempCompensatedHumidity,
            saturationDriftCompensated: vm.saturationDriftCompensated,
            limitSaturationDrift: vm.limitSaturationDrift
        )
        return data.samples.enumerated().compactMap { idx, sample in
            guard let rh = rhs[idx] else { return nil }
            return MissionChartPoint(id: sample.index, date: sample.timestamp, value: rh)
        }
    }

    @ViewBuilder
    private var missionStatusView: some View {
        if let status = vm.missionData?.status {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label("Mission Status", systemImage: "info.circle")
                        .font(.headline)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider()

                ScrollView {
                    VStack(spacing: 0) {
                        statusRow("Mission in Progress?", status.isMissionActive ? "true" : "false")
                        Divider()
                        statusRow("SUTA Mission?", status.sutaEnabled ? "true" : "false")
                        Divider()
                        statusRow("Waiting for Temp Alarm?", status.isWaitingForTemperatureAlarm ? "true" : "false")
                        Divider()
                        statusRow("Sample Rate", "Every \(status.sampleRateSeconds)s")
                        Divider()
                        statusRow("Mission Start Time", status.missionStartDate.map { Self.windowsDateFormatter.string(from: $0) } ?? "—")
                        Divider()
                        statusRow("Mission Sample Count", "\(status.sampleCount)")
                        Divider()
                        statusRow(
                            "Roll Over Enabled?",
                            status.rolloverEnabled
                                ? (status.rolloverOccurred ? "true (occurred)" : "true (none)")
                                : "false (none)"
                        )
                        Divider()
                        statusRow("First Sample", status.firstSampleTimestamp.map { Self.windowsDateFormatter.string(from: $0) } ?? "—")
                        Divider()
                        statusRow("Total Mission Samples", "\(status.sampleCount)")
                        Divider()
                        statusRow("Total Device Samples", "\(status.totalDeviceSamples)")
                        Divider()
                        statusRow(
                            "Temperature Logging",
                            status.tempLoggingEnabled ? (status.tempHighResolution ? "0.0625 C" : "0.5 C") : "disabled"
                        )
                        Divider()
                        statusRow(
                            "Temp High Alarm",
                            status.tempAlarmHigh.map { String(format: "%.1f %@", vm.temperatureUnit.convert(fromCelsius: $0), vm.temperatureUnit.rawValue) } ?? "disabled"
                        )
                        Divider()
                        statusRow(
                            "Temp Low Alarm",
                            status.tempAlarmLow.map { String(format: "%.1f %@", vm.temperatureUnit.convert(fromCelsius: $0), vm.temperatureUnit.rawValue) } ?? "disabled"
                        )
                        Divider()
                        statusRow(
                            "Humidity Logging",
                            status.humidityLoggingEnabled ? (status.humidityHighResolution ? "0.04 %RH" : "0.6 %RH") : "disabled"
                        )
                        Divider()
                        statusRow(
                            "Humidity High Alarm",
                            status.humidityAlarmHigh.map { String(format: "%.1f %%RH", $0) } ?? "disabled"
                        )
                        Divider()
                        statusRow(
                            "Humidity Low Alarm",
                            status.humidityAlarmLow.map { String(format: "%.1f %%RH", $0) } ?? "disabled"
                        )
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
            }
        } else {
            ContentUnavailableView("No Mission Status", systemImage: "info.circle", description: Text("Click Refresh to read the DS1923."))
        }
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption.monospaced())
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 5)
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
