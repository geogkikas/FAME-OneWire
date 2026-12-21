import AppKit
import OneWireCore
import SwiftUI

struct DownloadAndRestartSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var vm: OneWireViewModel

    @State private var folderPath: String = ""
    @State private var participantID: String = ""
    @State private var partNumber: Int = 1
    @State private var usePartNumber: Bool = true
    @State private var includeTemp: Bool = true
    @State private var includeHum: Bool = true
    @State private var includeCombined: Bool = true

    @State private var selectedPresetID: UUID?
    @State private var newConfig: DS1923MissionConfig = DS1923MissionConfig()

    @State private var isRunning: Bool = false
    @State private var stageText: String = ""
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
                Label("Download & Restart Mission", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.title2.weight(.semibold))
                Spacer()
            }

            GroupBox("1. Export Destination & Filename") {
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
                            TextField("e.g. HA07", text: $participantID)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 110)
                        }
                        Toggle("Part #", isOn: $usePartNumber)
                        Stepper("\(partNumber)", value: $partNumber, in: 1...99)
                            .disabled(!usePartNumber)
                            .frame(width: 110)
                    }

                    HStack(spacing: 16) {
                        Toggle("Temperature CSV", isOn: $includeTemp)
                        Toggle("Humidity CSV", isOn: $includeHum)
                        Toggle("Combined CSV", isOn: $includeCombined)
                    }

                    Text("Preview: \(previewFilename)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                .padding(8)
            }

            GroupBox("2. Next Mission Settings") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Study Preset:")
                        Picker("Preset", selection: $selectedPresetID) {
                            Text("Custom / Current").tag(UUID?.none)
                            ForEach(vm.studyPresets) { preset in
                                Text(preset.name).tag(UUID?.some(preset.id))
                            }
                        }
                        .labelsHidden()
                        .onChange(of: selectedPresetID) { _, newID in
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
                .padding(8)
            }

            if isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: vm.downloadProgress) {
                        Text(stageText)
                            .font(.caption.weight(.medium))
                    }
                }
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if !completedFiles.isEmpty {
                Label("Saved & verified \(completedFiles.count) file(s), clock synced, and new mission started.", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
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
                    .disabled(isRunning || folderPath.isEmpty || (!includeTemp && !includeHum && !includeCombined))
                }
            }
        }
        .padding(20)
        .frame(width: 600)
        .onAppear {
            folderPath = vm.lastExportFolderPath
            participantID = vm.lastParticipantID
            partNumber = max(1, vm.lastPartNumber)
            if let firstPreset = vm.studyPresets.first {
                selectedPresetID = firstPreset.id
                newConfig = firstPreset.config
            }
        }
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

    private func runTurnaround() {
        guard !folderPath.isEmpty else { return }
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        isRunning = true
        errorText = nil
        completedFiles = []

        Task {
            do {
                let urls = try await vm.downloadAndRestartMission(
                    folderURL: folderURL,
                    participantID: participantID,
                    partNumber: usePartNumber ? partNumber : nil,
                    includeTemp: includeTemp,
                    includeHum: includeHum,
                    includeCombined: includeCombined,
                    newConfig: newConfig
                ) { stage in
                    stageText = stage
                }
                completedFiles = urls
            } catch {
                errorText = error.localizedDescription
            }
            isRunning = false
        }
    }
}
