import AppKit
import OneWireCore
import SwiftUI

struct DownloadAndRestartSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: OneWireViewModel

    @State private var folderPath: String = ""
    @State private var participantID: String = ""
    @State private var partNumber: Int = 1
    @State private var usePartNumber: Bool = true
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

    private var previewFilename: String {
        guard let data = vm.missionData else {
            let id = participantID.trimmingCharacters(in: .whitespacesAndNewlines)
            return id.isEmpty ? "DS1923_<ROM>_combined.csv" : "\(id)_ibutton_COMBINED_part\(partNumber)_YYYYMMDD_to_YYYYMMDD.csv"
        }
        return CSVExporter.suggestedStudyFilename(
            participantID: participantID,
            partNumber: usePartNumber ? partNumber : nil,
            suffix: includeCombined ? "COMBINED" : (includeTemp ? "TEMP" : "HUM"),
            data: data
        )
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

            sectionCard(icon: "folder", title: "1. Export Destination & Filename", tint: .blue) {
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

                    HStack(spacing: 12) {
                        HStack {
                            Text("Participant ID:")
                                .font(.subheadline)
                            TextField("e.g. HA07", text: $participantID)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 120)
                        }
                        Toggle("Part #", isOn: $usePartNumber)
                        Stepper("\(partNumber)", value: $partNumber, in: 1...99)
                            .disabled(!usePartNumber)
                            .frame(width: 110)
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

                    Text("Preview: \(previewFilename)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            sectionCard(icon: "gearshape", title: "2. Next Mission Settings", tint: .secondary) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Study Preset:")
                            .font(.subheadline)
                        Picker("Preset", selection: $selectedPresetID) {
                            Text("Custom / Current").tag(UUID?.none)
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
                    }

                    HStack(spacing: 16) {
                        Label("\(newConfig.maxSamples) samples", systemImage: "internaldrive")
                        Label(newConfig.formattedMaxDuration, systemImage: "clock")
                        Text("Ends ~ \(newConfig.estimatedEndDate().formatted(date: .abbreviated, time: .shortened))")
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
                    stepRow(step: 1, title: "Download readings from DS1923")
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
                    .disabled(isRunning || folderPath.isEmpty || (!includeTemp && !includeHum && !includeCombined && !includeTemplateXLSX))
                } else {
                    Button("Prepare Next Sensor") {
                        prepareNextSensor()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(20)
        .frame(width: 630)
        .onAppear {
            folderPath = vm.lastExportFolderPath
            if !vm.lastParticipantID.isEmpty {
                participantID = vm.lastParticipantID
            } else if let rom = vm.selectedROM, let alias = vm.alias(for: rom) {
                participantID = DS1923AliasSanitizer.sanitizeForFilename(alias)
            }
            partNumber = max(1, vm.lastPartNumber)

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
        if usePartNumber {
            partNumber = min(99, partNumber + 1)
        }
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
                    partNumber: usePartNumber ? partNumber : nil,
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
