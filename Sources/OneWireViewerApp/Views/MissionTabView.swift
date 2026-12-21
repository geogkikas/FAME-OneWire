import OneWireCore
import SwiftUI

struct MissionTabView: View {
    @ObservedObject var vm: OneWireViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Section C — Command Bar
            GroupBox("Command") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Button("Refresh Mission Results") {
                            Task { await vm.refreshMissionResults() }
                        }
                        Button("Start New Mission") {
                            vm.requestStartNewMission()
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Disable Mission") {
                            Task { await vm.disableMission() }
                        }
                        .tint(.red)

                        Spacer()

                        Picker("Units", selection: $vm.temperatureUnit) {
                            ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                                Text(unit.label).tag(unit)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 110)
                    }
                    .disabled(vm.isBusy)

                    HStack(spacing: 20) {
                        Toggle("Temperature Compensated Humidity", isOn: $vm.tempCompensatedHumidity)
                        Toggle("Limit Saturation Drift to 100%RH", isOn: $vm.limitSaturationDrift)
                    }
                    .font(.subheadline)
                }
                .padding(8)
            }

            if vm.isBusy {
                ProgressView(value: vm.downloadProgress) {
                    Text("Reading DS1923 mission data (CRC-16 verified)...")
                        .font(.caption)
                }
            }

            // Section D — Status / Temperature Data Log / Humidity Data Log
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
        .padding()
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
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 8) {
                    statusRow("Is Mission Active?", status.isMissionActive ? "True" : "False")
                    statusRow("Mission Start:", status.missionStartDate?.formatted(date: .abbreviated, time: .standard) ?? "—")
                    statusRow("Sample Rate:", "Every \(status.sampleRateSeconds) second(s)")
                    statusRow("Number of Mission Samples:", "\(status.sampleCount)")
                    statusRow("Rollover Enabled:", status.rolloverEnabled ? "Yes" : "No")
                    statusRow("SUTA Enabled:", status.sutaEnabled ? "Yes" : "No")
                    statusRow("Temperature Channel:", status.tempLoggingEnabled ? (status.tempHighResolution ? "Enabled (0.0625 °C)" : "Enabled (0.5 °C)") : "Disabled")
                    statusRow("Humidity Channel:", status.humidityLoggingEnabled ? (status.humidityHighResolution ? "Enabled (0.04 %RH)" : "Enabled (0.6 %RH)") : "Disabled")
                    statusRow("Waiting for Temp Alarm (WFTA):", status.isWaitingForTemperatureAlarm ? "Yes" : "No")
                    statusRow("Real-Time Clock Oscillator:", status.isOscillatorEnabled ? "Running" : "Halted")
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
                .frame(width: 220, alignment: .trailing)
            Text(value)
                .fontWeight(.medium)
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
            let rhs = data.humidityValues(
                tempCompensated: vm.tempCompensatedHumidity,
                limitSaturationDrift: vm.limitSaturationDrift
            )
            return data.samples.enumerated().compactMap { idx, sample in
                guard let rh = rhs[idx] else { return nil }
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
