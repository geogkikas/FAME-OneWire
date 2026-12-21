import OneWireCore
import SwiftUI

struct InitializeNewMissionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let presets: [DS1923StudyPreset]
    let onSavePreset: (String, DS1923MissionConfig) -> Void
    let onDeletePreset: (UUID) -> Void
    let onConfirm: (DS1923MissionConfig) -> Void

    @State private var config = DS1923MissionConfig()
    @State private var selectedPresetID: UUID?
    @State private var showSavePresetPrompt = false
    @State private var newPresetName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Initialize New Mission")
                    .font(.title2.weight(.semibold))
                Spacer()
                HStack(spacing: 6) {
                    Picker("Preset", selection: $selectedPresetID) {
                        Text("Custom").tag(UUID?.none)
                        ForEach(presets) { preset in
                            Text(preset.name).tag(UUID?.some(preset.id))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .onChange(of: selectedPresetID) { _, newID in
                        if let id = newID, let preset = presets.first(where: { $0.id == id }) {
                            config = preset.config
                        }
                    }

                    Button("Save Preset…") {
                        newPresetName = ""
                        showSavePresetPrompt = true
                    }
                    .controlSize(.small)

                    if let id = selectedPresetID, presets.count > 1 {
                        Button {
                            onDeletePreset(id)
                            selectedPresetID = nil
                        } label: {
                            Image(systemName: "trash")
                        }
                        .controlSize(.small)
                        .help("Delete selected preset")
                    }
                }
            }

            // Live Capacity & Duration Estimate Banner
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Max Capacity")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(config.maxSamples) readings")
                        .font(.headline.monospacedDigit())
                }
                Divider().frame(height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Max Duration")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(config.formattedMaxDuration)
                        .font(.headline.monospacedDigit())
                }
                Divider().frame(height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Estimated End Date")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(config.estimatedEndDate().formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline.monospacedDigit())
                }
                Spacer()
            }
            .padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))

            GroupBox("Mission General") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Toggle("Synchronize Clock?", isOn: $config.synchronizeClock)
                        HStack {
                            Text("Sampling Rate (seconds):")
                            TextField("600", value: $config.sampleRateSeconds, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                                .disabled(config.useOneSecondTest)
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
                        Text("Effective rate: \(config.effectiveSampleRateSeconds)s")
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
                Button("Start Mission") {
                    onConfirm(config)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!config.enableTemperature && !config.enableHumidity)
            }
        }
        .padding(20)
        .frame(width: 660)
        .alert("Save Study Preset", isPresented: $showSavePresetPrompt) {
            TextField("Preset Name", text: $newPresetName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                onSavePreset(newPresetName, config)
            }
        } message: {
            Text("Enter a name for these mission settings.")
        }
    }
}
