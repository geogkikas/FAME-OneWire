import AppKit
import OneWireCore
import SwiftUI

struct MissionTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var vm: OneWireViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Row 1: Unified Slim Command & Status Ribbon
            commandRibbon
                .overlay(alignment: .bottom) {
                    if vm.isDownloadingMission {
                        ProgressView(value: vm.downloadProgress)
                            .progressViewStyle(.linear)
                            .tint(.accentColor)
                            .frame(height: 2)
                    } else {
                        Rectangle()
                            .fill(AppTheme.hairline(colorScheme))
                            .frame(height: 1)
                    }
                }

            // Row 2: Flat 3-Column Inline Telemetry Strip with Mini Range Bars
            if let summary = vm.missionSummary, let status = vm.missionData?.status {
                MissionKPIRowView(
                    summary: summary,
                    status: status,
                    unit: vm.temperatureUnit
                )
                Rectangle()
                    .fill(AppTheme.hairline(colorScheme))
                    .frame(height: 1)

                qcWarningBannerIfNeeded(summary: summary, status: status)
            }

            // Row 3: Full-Bleed Hero Scientific Plot
            combinedChartView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.workbenchCanvas(colorScheme))
        }
        .background(AppTheme.workbenchCanvas(colorScheme))
        .inspector(isPresented: $vm.showInspector) {
            let now = Date()
            let drift: (text: String, isWarning: Bool)? = {
                guard vm.isClockRunning, let clock = vm.displayedDeviceClock(at: now) else { return nil }
                let diff = Int(round(now.timeIntervalSince(clock)))
                return ("\(diff >= 0 ? "+" : "")\(diff)s", abs(diff) > 5)
            }()
            MissionInspectorView(
                status: vm.missionData?.status,
                summary: vm.missionSummary,
                battery: vm.batteryEstimate,
                unit: vm.temperatureUnit,
                isDownloading: vm.isDownloadingMission,
                limitSaturationDrift: vm.limitSaturationDrift,
                isClockRunning: vm.isClockRunning,
                rtcDriftText: drift?.text,
                isRtcDriftWarning: drift?.isWarning ?? false
            )
            .inspectorColumnWidth(min: 280, ideal: 300, max: 350)
        }
        .sheet(isPresented: $vm.showInitializeMissionSheet) {
            InitializeNewMissionSheet(
                presets: vm.studyPresets,
                supportsHumidity: vm.supportsHumidity,
                isDS1921: vm.isDS1921,
                deviceModel: vm.selectedDeviceModel,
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

    private var commandRibbon: some View {
        HStack(spacing: 10) {
            sensorIdentityHeader

            inlineStatusPill

            if vm.isMissionActive {
                Label("Clock Locked", systemImage: "lock.fill")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .help("DS1923 clock registers are hardware write-protected during an active mission (datasheet p. 28).")
            } else if vm.selectedDS1923Driver != nil {
                Button {
                    Task { await vm.syncClock() }
                } label: {
                    Text("Sync Clock")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!vm.canSyncClock)
                .fixedSize()
                .help("Synchronize DS1923 RTC to Mac system time")

                if vm.isClockRunning {
                    Button {
                        Task { await vm.haltClock() }
                    } label: {
                        Text("Halt")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!vm.canHaltClock)
                    .fixedSize()
                    .help("Halt Real-Time Clock to save battery")
                }
            }

            Spacer(minLength: 12)

            actionButtonsBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 56)
        .background(AppTheme.workbenchBar(colorScheme))
    }

    @ViewBuilder
    private var inlineStatusPill: some View {
        if let status = vm.missionData?.status {
            let isActive = status.isMissionActive
            let tint: Color = isActive ? .green : (vm.isClockRunning ? .blue : .orange)
            let label: String = {
                if isActive {
                    return "LOGGING · \(status.sampleRateSeconds)s"
                }
                if vm.isClockRunning {
                    return "IDLE · RTC Running"
                }
                return "IDLE · RTC Halted"
            }()

            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(colorScheme == .dark ? 0.16 : 0.12), in: RoundedRectangle(cornerRadius: 6))
            .fixedSize()
        }
    }

    @ViewBuilder
    private var sensorIdentityHeader: some View {
        if let rom = vm.selectedROM {
            HStack(spacing: 8) {
                Text(vm.displayName(for: rom))
                    .font(.system(size: 18, weight: .bold))
                    .lineLimit(1)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rom.hexString, forType: .string)
                    vm.showStatus("Copied ROM \(rom.hexString)")
                } label: {
                    HStack(spacing: 4) {
                        Text(rom.hexString)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(AppTheme.elevated(colorScheme), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Click to copy full ROM: \(rom.hexString)")
            }
        }
    }

    private var actionButtonsBar: some View {
        HStack(spacing: 8) {
            if vm.canDownloadAndRestart {
                Button {
                    vm.showTurnaroundSheet = true
                } label: {
                    Label("Download & Restart…", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.regular)
                .help("Download CSVs, verify on disk, sync clock, and start next mission")
                .fixedSize()
            }

            if vm.canStartNewMission {
                Button {
                    vm.requestStartNewMission()
                } label: {
                    Label("New Mission…", systemImage: "play.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.regular)
                .help("Configure and start a new mission")
                .fixedSize()
            }

            if vm.canStopMission {
                Button {
                    Task { await vm.disableMission() }
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.regular)
                .help("Stop the currently active mission")
                .fixedSize()
            }
        }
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
        if summary.tempAlarmBreachCount > 0 || summary.rhAlarmBreachCount > 0 {
            notes.append("\(summary.tempAlarmBreachCount + summary.rhAlarmBreachCount) alarm threshold breach(es)")
        }
        return notes
    }

    @ViewBuilder
    private func qcWarningBannerIfNeeded(summary: DS1923MissionSummary, status: DS1923Status) -> some View {
        let notes = qcNotes(summary: summary, status: status)
        if !notes.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text("QC Notice: " + notes.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.orange)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.10))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.hairline(colorScheme))
                    .frame(height: 1)
            }
        }
    }

    @ViewBuilder
    private var combinedChartView: some View {
        let status = vm.missionData?.status
        CombinedMissionChartView(
            tempPoints: temperaturePoints,
            rhPoints: vm.supportsHumidity ? humidityPoints : [],
            dewPointPoints: vm.supportsHumidity ? dewPointPoints : [],
            tempUnit: vm.temperatureUnit,
            tempAlarmLow: status?.tempAlarmLow.map { vm.temperatureUnit.convert(fromCelsius: $0) },
            tempAlarmHigh: status?.tempAlarmHigh.map { vm.temperatureUnit.convert(fromCelsius: $0) },
            rhAlarmLow: vm.supportsHumidity ? status?.humidityAlarmLow : nil,
            rhAlarmHigh: vm.supportsHumidity ? status?.humidityAlarmHigh : nil,
            isMissionActive: status?.isMissionActive ?? false,
            isLoading: vm.isDownloadingMission,
            canExport: vm.canExportMission,
            onCopyImage: { vm.showStatus("Copied chart image to clipboard.") },
            onExportTemp: { vm.exportCSV(.temperature) },
            onExportHum: vm.supportsHumidity ? { vm.exportCSV(.humidity) } : nil,
            onExportCombined: vm.supportsHumidity ? { vm.exportCSV(.combined) } : nil,
            onExportTemplateXLSX: { vm.exportCSV(.templateXLSX) }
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

    private var dewPointPoints: [MissionChartPoint] {
        guard let data = vm.missionData else { return [] }
        let evals = data.evaluatedHumidityValues(
            factoryCalibrated: vm.factoryHumidityCalibration,
            tempCompensated: vm.tempCompensatedHumidity,
            saturationDriftCompensated: vm.saturationDriftCompensated,
            limitSaturationDrift: vm.limitSaturationDrift
        )
        return data.samples.enumerated().compactMap { idx, sample in
            guard let tC = sample.calibratedTemperatureC,
                  let rh = evals[idx]?.value,
                  let dpC = DS1923DewPoint.celsius(tempC: tC, rhPercent: rh) else {
                return nil
            }
            return MissionChartPoint(
                id: sample.index,
                date: sample.timestamp,
                value: vm.temperatureUnit.convert(fromCelsius: dpC)
            )
        }
    }
}
