import OneWireCore
import SwiftUI

struct InitializeNewMissionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let presets: [DS1923StudyPreset]
    var supportsHumidity: Bool = true
    var isDS1921: Bool = false
    var deviceModel: ThermochronModel = .ds1923
    let onSavePreset: (String, DS1923MissionConfig) -> Void
    let onDeletePreset: (UUID) -> Void
    let onConfirm: (DS1923MissionConfig) -> Void

    @State private var config = DS1923MissionConfig()
    @State private var selectedPresetID: UUID?
    @State private var showSavePresetPrompt = false
    @State private var newPresetName = ""

    private let quickRates: [(label: String, seconds: Int)] = [
        ("30s", 30),
        ("1m", 60),
        ("5m", 300),
        ("10m", 600),
        ("15m", 900),
        ("30m", 1800)
    ]

    private var selectedPreset: DS1923StudyPreset? {
        guard let id = selectedPresetID else { return nil }
        return presets.first { $0.id == id }
    }

    private var isPresetModified: Bool {
        guard let preset = selectedPreset else { return false }
        return preset.config != config
    }

    private var validationErrors: [String] {
        var errors: [String] = []
        let humEnabled = supportsHumidity && config.enableHumidity
        if !config.enableTemperature && !humEnabled {
            errors.append(supportsHumidity ? "Enable at least one channel (Temperature or Humidity)." : "Temperature channel must be enabled.")
        }
        if isDS1921 {
            if config.sampleRateSeconds < 60 || config.sampleRateSeconds > 255 * 60 {
                errors.append("DS1921 sampling rate must be between 60s (1m) and 15300s (255m).")
            }
        } else if !config.useOneSecondTest && config.sampleRateSeconds < 1 {
            errors.append("Sampling rate must be at least 1 second.")
        }
        if config.startDelayMinutes < 0 {
            errors.append("Start delay cannot be negative.")
        }
        if config.enableTemperature && config.enableTempAlarms && config.tempLowAlarmC >= config.tempHighAlarmC {
            errors.append("Temperature Low alarm must be less than High alarm.")
        }
        if humEnabled && config.enableHumidityAlarms && config.humidityLowAlarmRH >= config.humidityHighAlarmRH {
            errors.append("Humidity Low alarm must be less than High alarm.")
        }
        return errors
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header + Presets
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("New Mission")
                        .font(.title2.weight(.semibold))
                    Text("Configure logging parameters for DS1923")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    if isPresetModified {
                        Text("Modified")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }

                    Picker("Preset", selection: $selectedPresetID) {
                        Text("Custom").tag(UUID?.none)
                        ForEach(presets) { preset in
                            Text(preset.name).tag(UUID?.some(preset.id))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                    .onChange(of: selectedPresetID) { _, newID in
                        if let id = newID, let preset = presets.first(where: { $0.id == id }) {
                            config = preset.config
                        }
                    }

                    Button(isPresetModified ? "Save New…" : "Save…") {
                        newPresetName = ""
                        showSavePresetPrompt = true
                    }
                    .fixedSize()

                    if let id = selectedPresetID, presets.count > 1 {
                        Button {
                            onDeletePreset(id)
                            selectedPresetID = nil
                        } label: {
                            Image(systemName: "trash")
                        }
                        .help("Delete selected preset")
                    }
                }
            }

            // Hero Capacity & Duration Card + Rollover Safety Hint
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    capacityStat(
                        icon: "internaldrive",
                        title: "Max Capacity",
                        value: "\(config.maxSamples(for: deviceModel)) readings"
                    )
                    Divider().frame(height: 30)
                    capacityStat(
                        icon: "clock",
                        title: "Max Duration",
                        value: config.formattedMaxDuration
                    )
                    Divider().frame(height: 30)
                    capacityStat(
                        icon: "calendar",
                        title: "Estimated End Date",
                        value: config.estimatedEndDate().formatted(date: .abbreviated, time: .shortened)
                    )
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(.separator.opacity(0.45), lineWidth: 0.5)
                )

                Label(
                    config.enableRollover
                        ? "Memory will overwrite oldest readings after \(config.formattedMaxDuration)."
                        : "Logging will stop automatically when memory fills after \(config.formattedMaxDuration).",
                    systemImage: config.enableRollover ? "arrow.triangle.2.circlepath" : "lock.shield"
                )
                .font(.caption2)
                .foregroundStyle(config.enableRollover ? .orange : .secondary)
            }

            // General Settings Card
            sectionCard(icon: "gearshape", title: "General", tint: .secondary) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text("Sampling Rate (s)")
                            .font(.subheadline)
                            .frame(width: 130, alignment: .leading)
                        TextField("600", value: $config.sampleRateSeconds, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 72)
                            .disabled(config.useOneSecondTest)

                        HStack(spacing: 4) {
                            ForEach(quickRates.filter { !isDS1921 || $0.seconds >= 60 }, id: \.seconds) { item in
                                Button(item.label) {
                                    config.useOneSecondTest = false
                                    config.sampleRateSeconds = item.seconds
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(!config.useOneSecondTest && config.sampleRateSeconds == item.seconds ? .accentColor : .secondary)
                            }
                        }
                        Spacer()
                    }

                    HStack(spacing: 10) {
                        Text("Start Delay (min)")
                            .font(.subheadline)
                            .frame(width: 130, alignment: .leading)
                        TextField("0", value: $config.startDelayMinutes, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 72)
                        Spacer()
                        Text("Effective rate: \(config.effectiveSampleRateSeconds)s")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    HStack(spacing: 18) {
                        Toggle("Memory Rollover", isOn: $config.enableRollover)
                        if !isDS1921 {
                            Toggle("1-Second Test", isOn: $config.useOneSecondTest)
                        }
                        Spacer()
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.subheadline)

                    Label("Clock is automatically synced to Mac time on start", systemImage: "clock.badge.checkmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Temperature Channel Card
            sectionCard(icon: "thermometer.medium", title: "Temperature Channel", tint: .red) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Resolution")
                            .font(.subheadline)
                            .frame(width: 130, alignment: .leading)
                        if isDS1921 {
                            Text("Fixed 8-bit (0.5 °C on G / 0.125 °C on H & Z)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Picker("Temp Resolution", selection: $config.temperatureResolution) {
                                Text("0.5 °C (8-bit)").tag(DS1923Resolution.low8Bit)
                                Text(deviceModel == .ds1925 ? "0.0625 °C (16-bit)" : "0.0625 °C (11-bit)").tag(DS1923Resolution.high11Or12Bit)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 280)
                            .disabled(!config.enableTemperature)
                        }
                        Spacer()
                        if !isDS1921 {
                            Toggle("Enable", isOn: $config.enableTemperature)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                    }

                    HStack(spacing: 12) {
                        Toggle("Alarms", isOn: $config.enableTempAlarms)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        HStack(spacing: 6) {
                            Text("Low (°C):")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("-10", value: $config.tempLowAlarmC, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 60)
                                .disabled(!config.enableTempAlarms)
                            Text("High (°C):")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("40", value: $config.tempHighAlarmC, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 60)
                                .disabled(!config.enableTempAlarms)
                        }
                        Spacer()
                        if !isDS1921 {
                            Toggle("SUTA", isOn: $config.enableSUTA)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .help("Start Upon Temperature Alarm")
                        }
                    }
                    .disabled(!config.enableTemperature)
                }
            }

            if supportsHumidity {
                // Humidity Channel Card
                sectionCard(icon: "humidity.fill", title: "Humidity Channel", tint: .blue) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Resolution")
                                .font(.subheadline)
                                .frame(width: 130, alignment: .leading)
                            Picker("Humidity Resolution", selection: $config.humidityResolution) {
                                Text("0.6 %RH (8-bit)").tag(DS1923Resolution.low8Bit)
                                Text("0.04 %RH (12-bit)").tag(DS1923Resolution.high11Or12Bit)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 280)
                            .disabled(!config.enableHumidity)
                            Spacer()
                            Toggle("Enable", isOn: $config.enableHumidity)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }

                        HStack(spacing: 12) {
                            Toggle("Alarms", isOn: $config.enableHumidityAlarms)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            HStack(spacing: 6) {
                                Text("Low (%RH):")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("20", value: $config.humidityLowAlarmRH, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 60)
                                    .disabled(!config.enableHumidityAlarms)
                                Text("High (%RH):")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("80", value: $config.humidityHighAlarmRH, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 60)
                                    .disabled(!config.enableHumidityAlarms)
                            }
                            Spacer()
                        }
                        .disabled(!config.enableHumidity)
                    }
                }
            }

            // Footer
            HStack {
                if let firstError = validationErrors.first {
                    Label(firstError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Start Mission") {
                    onConfirm(config)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!validationErrors.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 650)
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

    private func capacityStat(icon: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionCard<Content: View>(
        icon: String,
        title: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(.separator.opacity(0.45), lineWidth: 0.5)
        )
    }
}
