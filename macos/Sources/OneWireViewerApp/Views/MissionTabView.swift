import AppKit
import OneWireCore
import SwiftUI

struct MissionTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var vm: OneWireViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Unified Sensor Header Card: Row 1 (Identity + Actions), Row 2 (RTC Strip), Optional Stopped Footer
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        sensorIdentityHeader
                        Spacer(minLength: 12)
                        actionButtonsBar
                    }

                    Divider()

                    ClockControlBar(vm: vm)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if let status = vm.missionData?.status {
                    Divider()
                    missionStateFooter(status: status)
                }
            }
            .background(AppTheme.card(colorScheme))
            .overlay(alignment: .bottom) {
                if vm.isDownloadingMission {
                    ProgressView(value: vm.downloadProgress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                }
            }
            .clipShape(.rect(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppTheme.border(colorScheme), lineWidth: 0.75)
            )
            .shadow(color: AppTheme.cardShadow(colorScheme), radius: 8, y: 3)

            // 3 KPI Summary Cards
            if let summary = vm.missionSummary, let status = vm.missionData?.status {
                MissionKPIRowView(
                    summary: summary,
                    status: status,
                    unit: vm.temperatureUnit
                )
                qcWarningBannerIfNeeded(summary: summary, status: status)
            }

            // Main Chart Canvas
            combinedChartView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.card(colorScheme), in: RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(AppTheme.border(colorScheme), lineWidth: 0.75)
                )
                .shadow(color: AppTheme.cardShadow(colorScheme), radius: 8, y: 3)
        }
        .padding(16)
        .inspector(isPresented: $vm.showInspector) {
            MissionInspectorView(
                status: vm.missionData?.status,
                summary: vm.missionSummary,
                battery: vm.batteryEstimate,
                unit: vm.temperatureUnit,
                isDownloading: vm.isDownloadingMission,
                limitSaturationDrift: vm.limitSaturationDrift
            )
            .inspectorColumnWidth(min: 280, ideal: 310, max: 360)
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

    private func missionStateFooter(status: DS1923Status) -> some View {
        let isActive = status.isMissionActive
        let accent: Color = isActive ? .green : .orange
        let iconName = isActive ? "record.circle.fill" : "pause.circle.fill"
        let titleText = isActive
            ? "Logging Active — Recording Live"
            : (status.sampleCount > 0 ? "Mission Stopped — Viewing Stored Data" : "No Active Mission — Sensor Idle")
        let detailText = isActive
            ? "· Sampling every \(status.sampleRateSeconds)s · Click Refresh for latest readings."
            : "· This DS1923 is not currently recording new measurements."

        return HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.subheadline)
                .foregroundStyle(accent)

            Text(titleText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)

            Text(detailText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(
            accent.opacity(colorScheme == .dark ? 0.14 : 0.10),
            in: UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 14,
                bottomTrailingRadius: 14,
                topTrailingRadius: 0
            )
        )
    }

    @ViewBuilder
    private var sensorIdentityHeader: some View {
        if let rom = vm.selectedROM {
            HStack(spacing: 10) {
                Text(vm.displayName(for: rom))
                    .font(.title3.weight(.bold))
                    .lineLimit(1)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rom.hexString, forType: .string)
                    vm.showStatus("Copied ROM \(rom.hexString)")
                } label: {
                    HStack(spacing: 5) {
                        Text(rom.hexString)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Image(systemName: "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppTheme.elevated(colorScheme), in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Click to copy full ROM: \(rom.hexString)")
            }
        }
    }

    private var actionButtonsBar: some View {
        HStack(spacing: 10) {
            if vm.canDownloadAndRestart {
                Button {
                    vm.showTurnaroundSheet = true
                } label: {
                    Label("Download & Restart…", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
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
                .help("Stop the currently active mission")
                .fixedSize()
            }
        }
        .controlSize(.regular)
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
