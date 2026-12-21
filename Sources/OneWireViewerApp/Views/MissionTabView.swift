import OneWireCore
import SwiftUI

struct MissionTabView: View {
    @ObservedObject var vm: OneWireViewModel

    private static let windowsDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE MMM dd HH:mm:ss zzz yyyy"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Command Buttons (matching Windows Screenshot 8)
            GroupBox("Command Buttons") {
                HStack(spacing: 12) {
                    Spacer()
                    Button("Refresh Mission Results") {
                        Task { await vm.refreshMissionResults() }
                    }
                    .disabled(vm.isBusy || vm.selectedDS1923Driver == nil)
                    Button("Start New Mission") {
                        vm.requestStartNewMission()
                    }
                    .disabled(!vm.canStartNewMission)
                    .help(vm.canStartNewMission ? "Configure and start a new mission" : "Disable the active mission first")
                    Button("Disable Mission") {
                        Task { await vm.disableMission() }
                    }
                    .disabled(!vm.canStopMission)
                    .help(vm.canStopMission ? "Stop the currently active mission" : "No active mission to disable")
                    Spacer()
                }
                .padding(.vertical, 6)
            }

            // Graph Settings (Temperature + Humidity boxes)
            GroupBox("Graph Settings") {
                HStack(spacing: 16) {
                    Spacer()
                    GroupBox("Temperature") {
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("Fahrenheit", isOn: Binding(
                                get: { vm.temperatureUnit == .fahrenheit },
                                set: { if $0 { vm.temperatureUnit = .fahrenheit } }
                            ))
                            Toggle("Celsius", isOn: Binding(
                                get: { vm.temperatureUnit == .celsius },
                                set: { if $0 { vm.temperatureUnit = .celsius } }
                            ))
                        }
                        .padding(4)
                    }
                    GroupBox("Humidity") {
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("Factory Humidity Calibration (Page 18)", isOn: $vm.factoryHumidityCalibration)
                            Toggle("%RH Temperature Compensation", isOn: $vm.tempCompensatedHumidity)
                            Toggle("Software Saturation Drift Compensation", isOn: $vm.saturationDriftCompensated)
                            Toggle("Limit %RH to 0% and 100%", isOn: $vm.limitSaturationDrift)
                        }
                        .padding(4)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            if vm.isDownloadingMission {
                ProgressView(value: vm.downloadProgress) {
                    Text("Reading DS1923 mission data (CRC-16 verified)...")
                        .font(.caption)
                }
            }

            // Sub-tabs: Status / Temperature Data Log / Humidity Data Log
            Picker("Mission View", selection: $vm.selectedMissionSubTab) {
                ForEach(OneWireViewModel.MissionSubTab.allCases) { sub in
                    Text(sub.rawValue).tag(sub)
                }
            }
            .pickerStyle(.segmented)

            GroupBox {
                switch vm.selectedMissionSubTab {
                case .status:
                    missionStatusView
                case .temperatureLog:
                    temperatureChartView
                case .humidityLog:
                    humidityChartView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
        .sheet(isPresented: $vm.showInitializeMissionSheet) {
            InitializeNewMissionSheet { config in
                Task { await vm.startNewMission(config: config) }
            }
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
    private var missionStatusView: some View {
        if let status = vm.missionData?.status {
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                    statusRow("Mission in Progress?", status.isMissionActive ? "true" : "false")
                    statusRow("SUTA Mission?", status.sutaEnabled ? "true" : "false")
                    statusRow("Waiting for Temperature Alarm?", status.isWaitingForTemperatureAlarm ? "true" : "false")
                    statusRow("Sample Rate:", "Every \(status.sampleRateSeconds) second(s)")
                    statusRow("Mission Start Time:", status.missionStartDate.map { Self.windowsDateFormatter.string(from: $0) } ?? "—")
                    statusRow("Mission Sample Count:", "\(status.sampleCount)")
                    statusRow(
                        "Roll Over Enabled?",
                        status.rolloverEnabled
                            ? (status.rolloverOccurred ? "true (rollover occurred)" : "true (no rollover occurred)")
                            : "false (no rollover occurred)"
                    )
                    statusRow("First Sample Timestamp:", status.firstSampleTimestamp.map { Self.windowsDateFormatter.string(from: $0) } ?? "—")
                    statusRow("Total Mission Samples:", "\(status.sampleCount)")
                    statusRow("Total Device Samples:", "\(status.totalDeviceSamples)")
                    statusRow(
                        "Temperature Logging:",
                        status.tempLoggingEnabled ? (status.tempHighResolution ? "0.0625 C" : "0.5 C") : "disabled"
                    )
                    statusRow(
                        "Temperature High Alarm:",
                        status.tempAlarmHigh.map { String(format: "%.1f %@", vm.temperatureUnit.convert(fromCelsius: $0), vm.temperatureUnit.rawValue) } ?? "disabled"
                    )
                    statusRow(
                        "Temperature Low Alarm:",
                        status.tempAlarmLow.map { String(format: "%.1f %@", vm.temperatureUnit.convert(fromCelsius: $0), vm.temperatureUnit.rawValue) } ?? "disabled"
                    )
                    statusRow(
                        "Data Logging:",
                        status.humidityLoggingEnabled ? (status.humidityHighResolution ? "0.04 %RH" : "0.6 %RH") : "disabled"
                    )
                    statusRow(
                        "Data High Alarm:",
                        status.humidityAlarmHigh.map { String(format: "%.1f %%RH", $0) } ?? "disabled"
                    )
                    statusRow(
                        "Data Low Alarm:",
                        status.humidityAlarmLow.map { String(format: "%.1f %%RH", $0) } ?? "disabled"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        } else {
            ContentUnavailableView("No Mission Status", systemImage: "info.circle", description: Text("Click Refresh Mission Results to read the DS1923."))
        }
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 240, alignment: .trailing)
            Text(value)
                .font(.system(.body, design: .monospaced))
        }
    }

    @ViewBuilder
    private var temperatureChartView: some View {
        let points: [MissionChartPoint] = (vm.missionData?.samples ?? []).compactMap { sample in
            guard let tC = sample.calibratedTemperatureC else { return nil }
            return MissionChartPoint(
                id: sample.index,
                date: sample.timestamp,
                value: vm.temperatureUnit.convert(fromCelsius: tC)
            )
        }
        MissionChartView(
            title: "Temperature Data Log (\(vm.temperatureUnit.label))",
            yAxisLabel: "Temperature (\(vm.temperatureUnit.label))",
            points: points,
            lineColor: .red,
            onExportCSV: { vm.exportCSV(.temperature) },
            onExportCombinedCSV: { vm.exportCSV(.combined) }
        )
    }

    @ViewBuilder
    private var humidityChartView: some View {
        let points: [MissionChartPoint] = {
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
        }()
        MissionChartView(
            title: "Humidity Data Log (%RH)",
            yAxisLabel: "Humidity (%RH)",
            points: points,
            lineColor: .blue,
            onExportCSV: { vm.exportCSV(.humidity) },
            onExportCombinedCSV: { vm.exportCSV(.combined) }
        )
    }
}
