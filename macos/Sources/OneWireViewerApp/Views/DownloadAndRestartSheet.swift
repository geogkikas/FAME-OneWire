import AppKit
import OneWireCore
import SwiftUI

struct DownloadAndRestartSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: OneWireViewModel

    @State private var folderPath: String = ""
    @State private var participantID: String = ""
    @State private var includeTemp: Bool = true
    @State private var includeHum: Bool = true
    @State private var includeCombined: Bool = true
    @State private var includeTemplateXLSX: Bool = false

    @State private var selectedPresetID: UUID?
    @State private var newConfig: DS1923MissionConfig = DS1923MissionConfig()

    @State private var isRunning: Bool = false
    @State private var currentStep: Int = 0
    @State private var readyForNextPrompt: Bool = false
    @State private var errorText: String?
    @State private var completedFiles: [URL] = []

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
        return vm.studyPresets.first { $0.id == id }
    }

    private var isExportReady: Bool {
        !folderPath.isEmpty && !previewFilenames.isEmpty
    }

    private var previewFilenames: [String] {
        var names: [String] = []
        let cleanID = participantID.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = vm.selectedDeviceModel.displayName

        func csvName(suffix: String, lower: String) -> String {
            if let data = vm.missionData {
                return CSVExporter.suggestedStudyFilename(
                    participantID: participantID,
                    partNumber: nil,
                    suffix: suffix,
                    data: data
                )
            }
            return cleanID.isEmpty
                ? "\(modelName)_<ROM>_\(lower).csv"
                : "\(cleanID)_ibutton_\(suffix)_YYYYMMDD_to_YYYYMMDD.csv"
        }

        if includeTemp {
            names.append(csvName(suffix: "TEMP", lower: "temperature"))
        }
        if vm.supportsHumidity && includeHum {
            names.append(csvName(suffix: "HUM", lower: "humidity"))
        }
        if vm.supportsHumidity && includeCombined {
            names.append(csvName(suffix: "COMBINED", lower: "combined"))
        }
        if includeTemplateXLSX {
            if let data = vm.missionData {
                names.append(XLSXTemplateExporter.suggestedTemplateFilename(
                    participantID: participantID,
                    partNumber: nil,
                    data: data
                ))
            } else {
                names.append(cleanID.isEmpty
                    ? "\(modelName)_<ROM>_template.xlsx"
                    : "\(cleanID)_ibutton_TEMPLATE_YYYYMMDD_to_YYYYMMDD.xlsx")
            }
        }
        return names
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Download & Restart Mission", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.title2.weight(.semibold))
                    Text("Save verified CSVs before clearing memory and starting the next run")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if readyForNextPrompt {
                Label("Ready for next iButton — seat the next sensor on the probe and click Download, Save & Restart.", systemImage: "sensor.tag.radiowaves.forward")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.blue)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            stepSectionCard(
                stepNumber: 1,
                title: "Export & Verify Existing Data",
                subtitle: "Save verified files before clearing the sensor",
                tint: .blue,
                statusText: isExportReady ? "Ready" : (folderPath.isEmpty ? "Select folder" : "Select format"),
                statusTint: isExportReady ? .green : .orange
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(folderPath.isEmpty ? "No folder selected" : folderPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(folderPath.isEmpty ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose Folder…") {
                            chooseFolder()
                        }
                    }

                    HStack {
                        Text("Participant ID:")
                            .font(.subheadline)
                        TextField("e.g. HA07", text: $participantID)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 140)
                        Spacer()
                    }

                    HStack(spacing: 14) {
                        Toggle("Temperature CSV", isOn: $includeTemp)
                        if vm.supportsHumidity {
                            Toggle("Humidity CSV", isOn: $includeHum)
                            Toggle("Combined CSV", isOn: $includeCombined)
                        }
                        Toggle("Template (.xlsx)", isOn: $includeTemplateXLSX)
                    }
                    .toggleStyle(.checkbox)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Preview:")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        if previewFilenames.isEmpty {
                            Text("No export format selected")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            ForEach(previewFilenames, id: \.self) { name in
                                Text("• \(name)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
            }

            stepSectionCard(
                stepNumber: 2,
                title: "Configure Next Mission",
                subtitle: "Applied automatically after files are verified",
                tint: .green,
                statusText: vm.selectedDeviceModel.displayName,
                statusTint: .secondary
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Study Preset")
                            .font(.subheadline)
                            .frame(width: 110, alignment: .leading)
                        Picker("Preset", selection: $selectedPresetID) {
                            Text("Custom").tag(UUID?.none)
                            ForEach(vm.studyPresets) { preset in
                                Text(preset.name).tag(UUID?.some(preset.id))
                            }
                        }
                        .labelsHidden()
                        .onChange(of: selectedPresetID) { _, newID in
                            vm.lastTurnaroundPresetID = newID
                            if let id = newID, let preset = vm.studyPresets.first(where: { $0.id == id }) {
                                newConfig = preset.config
                            }
                        }
                        .onChange(of: newConfig) { _, updated in
                            if let preset = selectedPreset, preset.config != updated {
                                selectedPresetID = nil
                                vm.lastTurnaroundPresetID = nil
                            }
                        }
                    }

                    Divider()

                    // Sample Rate + Quick Chips + Rollover
                    HStack(spacing: 8) {
                        Text("Sample Rate")
                            .font(.subheadline)
                            .frame(width: 110, alignment: .leading)
                        TextField("600", value: $newConfig.sampleRateSeconds, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                        Text("s")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 4) {
                            ForEach(quickRates.filter { !vm.isDS1921 || $0.seconds >= 60 }, id: \.seconds) { item in
                                Button(item.label) {
                                    newConfig.useOneSecondTest = false
                                    newConfig.sampleRateSeconds = item.seconds
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(newConfig.sampleRateSeconds == item.seconds ? .accentColor : .secondary)
                            }
                        }

                        Spacer()

                        Toggle("Rollover", isOn: $newConfig.enableRollover)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    // Temperature Resolution
                    HStack {
                        Text("Temp Res")
                            .font(.subheadline)
                            .frame(width: 110, alignment: .leading)
                        if vm.isDS1921 {
                            Text("Fixed 8-bit (\(vm.selectedDeviceModel == .ds1921G ? "0.5 °C" : "0.125 °C"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Picker("Temp Resolution", selection: $newConfig.temperatureResolution) {
                                Text("0.5 °C (8-bit)").tag(DS1923Resolution.low8Bit)
                                Text(vm.isDS1925 ? "0.0625 °C (16-bit)" : "0.0625 °C (11-bit)").tag(DS1923Resolution.high11Or12Bit)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 280)
                        }
                        Spacer()
                    }

                    // Humidity Resolution (DS1923 only)
                    if vm.supportsHumidity {
                        HStack {
                            Text("Humidity Res")
                                .font(.subheadline)
                                .frame(width: 110, alignment: .leading)
                            Picker("Humidity Resolution", selection: $newConfig.humidityResolution) {
                                Text("0.6 %RH (8-bit)").tag(DS1923Resolution.low8Bit)
                                Text("0.04 %RH (12-bit)").tag(DS1923Resolution.high11Or12Bit)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 280)
                            Spacer()
                        }
                    }

                    let capacity = newConfig.maxSamples(for: vm.selectedDeviceModel)
                    let maxDurationSeconds = TimeInterval(capacity * max(1, newConfig.effectiveSampleRateSeconds))
                    let totalSeconds = Int(maxDurationSeconds)
                    let days = totalSeconds / 86_400
                    let hours = (totalSeconds % 86_400) / 3_600
                    let mins = (totalSeconds % 3_600) / 60
                    let durationFormatted = days > 0 ? "\(days)d \(hours)h \(mins)m" : (hours > 0 ? "\(hours)h \(mins)m" : "\(mins)m")
                    let estEnd = Date().addingTimeInterval(maxDurationSeconds)

                    HStack(spacing: 14) {
                        Label("\(capacity) samples", systemImage: "internaldrive")
                        Label(durationFormatted, systemImage: "clock")
                        Label(newConfig.enableRollover ? "Rollover On" : "Stop Full", systemImage: newConfig.enableRollover ? "arrow.triangle.2.circlepath" : "lock.shield")
                            .foregroundStyle(newConfig.enableRollover ? .orange : .secondary)
                        Spacer()
                        Text("Ends ~ \(estEnd.formatted(date: .abbreviated, time: .shortened))")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.monospacedDigit())
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))

                    Label("Clock is automatically synced to Mac time on start", systemImage: "clock.badge.checkmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if isRunning || currentStep > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    stepRow(step: 1, title: "Download readings from \(vm.selectedDeviceModel.displayName)")
                    if currentStep == 1 {
                        ProgressView(value: vm.downloadProgress)
                            .progressViewStyle(.linear)
                    }
                    stepRow(step: 2, title: "Write & verify CSV files on disk")
                    stepRow(step: 3, title: "Sync clock & start new mission")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if !completedFiles.isEmpty {
                HStack(spacing: 10) {
                    Label("Saved & verified \(completedFiles.count) file(s), clock synced, and new mission started.", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                    Spacer()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting(completedFiles)
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Text("Safety: iButton is never cleared unless CSV files are verified on disk.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(completedFiles.isEmpty ? "Cancel" : "Done") {
                    dismiss()
                }
                if completedFiles.isEmpty {
                    Button("Download, Save & Restart") {
                        runTurnaround()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRunning || !isExportReady)
                } else {
                    Button("Prepare Next Sensor") {
                        prepareNextSensor()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(20)
        .frame(width: 680)
        .onAppear {
            folderPath = vm.lastExportFolderPath
            if !vm.lastParticipantID.isEmpty {
                participantID = vm.lastParticipantID
            } else if let rom = vm.selectedROM, let alias = vm.alias(for: rom) {
                participantID = DS1923AliasSanitizer.sanitizeForFilename(alias)
            }

            if let savedID = vm.lastTurnaroundPresetID,
               let preset = vm.studyPresets.first(where: { $0.id == savedID }) {
                selectedPresetID = preset.id
                newConfig = preset.config
            } else if let firstPreset = vm.studyPresets.first {
                selectedPresetID = firstPreset.id
                newConfig = firstPreset.config
            }
        }
    }

    private func stepRow(step: Int, title: String) -> some View {
        HStack(spacing: 8) {
            if currentStep > step {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if currentStep == step {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: "circle")
                    .foregroundStyle(.tertiary)
            }
            Text(title)
                .font(.caption.weight(currentStep == step ? .semibold : .regular))
                .foregroundStyle(currentStep >= step ? .primary : .secondary)
        }
    }

    private func stepSectionCard<Content: View>(
        stepNumber: Int,
        title: String,
        subtitle: String,
        tint: Color,
        statusText: String?,
        statusTint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("\(stepNumber)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(tint, in: Circle())

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let statusText {
                    Text(statusText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(statusTint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(statusTint.opacity(0.14), in: Capsule())
                }
            }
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

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Select Export Folder"
        if panel.runModal() == .OK, let url = panel.url {
            folderPath = url.path
        }
    }

    private func prepareNextSensor() {
        completedFiles = []
        currentStep = 0
        errorText = nil
        readyForNextPrompt = true
    }

    private func runTurnaround() {
        guard !folderPath.isEmpty else { return }
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        isRunning = true
        readyForNextPrompt = false
        currentStep = 1
        errorText = nil
        completedFiles = []

        Task {
            do {
                let urls = try await vm.downloadAndRestartMission(
                    folderURL: folderURL,
                    participantID: participantID,
                    partNumber: nil,
                    includeTemp: includeTemp,
                    includeHum: vm.supportsHumidity && includeHum,
                    includeCombined: vm.supportsHumidity && includeCombined,
                    includeTemplateXLSX: includeTemplateXLSX,
                    newConfig: newConfig
                ) { stage in
                    if stage.hasPrefix("1/3") {
                        currentStep = 1
                    } else if stage.hasPrefix("2/3") {
                        currentStep = 2
                    } else if stage.hasPrefix("3/3") {
                        currentStep = 3
                    }
                }
                vm.lastTurnaroundPresetID = selectedPresetID
                currentStep = 4
                completedFiles = urls
            } catch {
                errorText = error.localizedDescription
            }
            isRunning = false
        }
    }
}
