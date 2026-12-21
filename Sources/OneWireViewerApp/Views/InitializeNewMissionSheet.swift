import OneWireCore
import SwiftUI

struct InitializeNewMissionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var config = DS1923MissionConfig()
    let onConfirm: (DS1923MissionConfig) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Initialize New Mission")
                .font(.title2)
                .fontWeight(.semibold)

            GroupBox("Mission General") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Label("Clock auto-syncs on start", systemImage: "clock.badge.checkmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Text("Sampling Rate (seconds):")
                            TextField("600", value: $config.sampleRateSeconds, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                        }
                    }
                    GridRow {
                        Toggle("Enable Rollover?", isOn: $config.enableRollover)
                        HStack {
                            Text("Start Delay (minutes):")
                            TextField("0", value: $config.startDelayMinutes, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                        }
                    }
                    GridRow {
                        Toggle("Use 1-Second Mission Test?", isOn: $config.useOneSecondTest)
                        Text("Max Capacity: \(config.maxSamples) readings")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(8)
            }

            GroupBox("Mission Channel: Temperature") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 16) {
                        Toggle("Enable Sampling?", isOn: $config.enableTemperature)
                        Picker("Resolution:", selection: $config.temperatureResolution) {
                            Text("0.5 °C (Low)").tag(DS1923Resolution.low8Bit)
                            Text("0.0625 °C (High)").tag(DS1923Resolution.high11Or12Bit)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 260)
                        .disabled(!config.enableTemperature)
                    }

                    HStack(spacing: 16) {
                        Toggle("Enable Alarms?", isOn: $config.enableTempAlarms)
                        Text("Low (°C):")
                        TextField("-10", value: $config.tempLowAlarmC, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                            .disabled(!config.enableTempAlarms)
                        Text("High (°C):")
                        TextField("40", value: $config.tempHighAlarmC, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                            .disabled(!config.enableTempAlarms)
                        Toggle("Enable SUTA?", isOn: $config.enableSUTA)
                    }
                    .disabled(!config.enableTemperature)
                }
                .padding(8)
            }

            GroupBox("Mission Channel: Humidity") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 16) {
                        Toggle("Enable Sampling?", isOn: $config.enableHumidity)
                        Picker("Resolution:", selection: $config.humidityResolution) {
                            Text("0.6 %RH (Low)").tag(DS1923Resolution.low8Bit)
                            Text("0.04 %RH (High)").tag(DS1923Resolution.high11Or12Bit)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 260)
                        .disabled(!config.enableHumidity)
                    }

                    HStack(spacing: 16) {
                        Toggle("Enable Alarms?", isOn: $config.enableHumidityAlarms)
                        Text("Low (%RH):")
                        TextField("20", value: $config.humidityLowAlarmRH, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                            .disabled(!config.enableHumidityAlarms)
                        Text("High (%RH):")
                        TextField("80", value: $config.humidityHighAlarmRH, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                            .disabled(!config.enableHumidityAlarms)
                    }
                    .disabled(!config.enableHumidity)
                }
                .padding(8)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("OK") {
                    onConfirm(config)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!config.enableTemperature && !config.enableHumidity)
            }
        }
        .padding(20)
        .frame(width: 640)
    }
}
