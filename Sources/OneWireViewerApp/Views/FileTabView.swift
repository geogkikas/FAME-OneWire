import OneWireCore
import SwiftUI

struct FileTabView: View {
    @ObservedObject var vm: OneWireViewModel

    @State private var entries: [OneWireFileEntry] = []
    @State private var selectedEntryName: String?
    @State private var viewMode: ContentMode = .hex
    @State private var fileText: String = ""
    @State private var showFormatAlert = false
    @State private var showNewDirSheet = false
    @State private var showNewFileSheet = false
    @State private var showResizeSheet = false
    @State private var nameInput = ""
    @State private var resizeInput = "32"

    enum ContentMode: String, CaseIterable, Identifiable {
        case hex = "Hex"
        case ascii = "Ascii"
        var id: String { rawValue }
    }

    private var selectedEntry: OneWireFileEntry? {
        entries.first { $0.name == selectedEntryName }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("File Commands") {
                HStack(spacing: 10) {
                    Button("Format Device") { showFormatAlert = true }
                    Button("Create New Directory") {
                        nameInput = "DIR1"
                        showNewDirSheet = true
                    }
                    Button("Create New File") {
                        nameInput = "FILE.TXT"
                        showNewFileSheet = true
                    }
                    Button("Delete Selected") {
                        if let name = selectedEntryName {
                            Task { await runFS { try await $0.deleteEntry(name: name) } }
                        }
                    }
                    .disabled(selectedEntryName == nil)
                    Spacer()
                }
                .padding(6)
                .disabled(vm.isBusy)
            }

            HStack(spacing: 10) {
                // Left Directory Tree + Read Dir
                VStack(alignment: .leading, spacing: 6) {
                    List(entries, selection: $selectedEntryName) { entry in
                        HStack(spacing: 6) {
                            Image(systemName: entry.isDirectory ? "folder" : "doc.text")
                                .foregroundStyle(entry.isDirectory ? .orange : .blue)
                            Text(entry.name)
                                .font(.system(.body, design: .monospaced))
                            Spacer()
                            if !entry.isDirectory {
                                Text("\(entry.size)B")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(entry.name)
                    }
                    .onChange(of: selectedEntryName) { _, _ in
                        syncEditorFromSelection()
                    }

                    HStack {
                        Spacer()
                        Button("Read Dir") {
                            Task { await refreshDirectory() }
                        }
                        .disabled(vm.isBusy)
                        Spacer()
                    }
                }
                .frame(width: 210)

                // Right Hex / Ascii Editor + Read/Write/Resize File
                VStack(alignment: .leading, spacing: 8) {
                    Picker("View", selection: $viewMode) {
                        ForEach(ContentMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                    .onChange(of: viewMode) { _, _ in syncEditorFromSelection() }

                    TextEditor(text: $fileText)
                        .font(.system(.body, design: .monospaced))
                        .border(Color.secondary.opacity(0.25))

                    HStack {
                        Spacer()
                        Button("Read File") {
                            if let name = selectedEntryName {
                                Task { await readSelectedFile(name: name) }
                            }
                        }
                        .disabled(selectedEntry == nil || selectedEntry?.isDirectory == true)

                        Button("Write File") {
                            if let name = selectedEntryName {
                                Task { await writeSelectedFile(name: name) }
                            }
                        }
                        .disabled(selectedEntry == nil || selectedEntry?.isDirectory == true)

                        Button("Resize File") {
                            resizeInput = "\(selectedEntry?.size ?? 0)"
                            showResizeSheet = true
                        }
                        .disabled(selectedEntry == nil || selectedEntry?.isDirectory == true)
                        Spacer()
                    }
                    .disabled(vm.isBusy)
                }
            }
        }
        .padding(10)
        .alert("Format User Data Memory (Pages 0–15)?", isPresented: $showFormatAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Format", role: .destructive) {
                Task { await runFS { try await $0.format() } }
            }
        } message: {
            Text("This formats only User Data Memory (512 bytes, Pages 0–15). Your mission data and registers are NOT touched.")
        }
        .sheet(isPresented: $showNewDirSheet) {
            namePromptSheet(title: "Create New Directory") { name in
                Task { await runFS { try await $0.createDirectory(name: name) } }
            }
        }
        .sheet(isPresented: $showNewFileSheet) {
            namePromptSheet(title: "Create New File") { name in
                Task { await runFS { try await $0.createFile(name: name, data: []) } }
            }
        }
        .sheet(isPresented: $showResizeSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Resize File").font(.headline)
                TextField("New Size (bytes)", text: $resizeInput)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancel") { showResizeSheet = false }
                    Button("OK") {
                        showResizeSheet = false
                        if let name = selectedEntryName, let sz = Int(resizeInput) {
                            Task { await runFS { try await $0.resizeFile(name: name, newSize: sz) } }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .frame(width: 320)
        }
    }

    private func namePromptSheet(title: String, onOK: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            TextField("Name", text: $nameInput)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") {
                    showNewDirSheet = false
                    showNewFileSheet = false
                }
                Button("OK") {
                    let n = nameInput
                    showNewDirSheet = false
                    showNewFileSheet = false
                    onOK(n)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    private func refreshDirectory() async {
        guard let driver = vm.selectedDS1923Driver else { return }
        vm.isBusy = true
        defer { vm.isBusy = false }
        let fs = OneWireFileSystem(driver: driver)
        do {
            entries = try await fs.readDirectory()
            vm.errorMessage = nil
            vm.statusBanner = "Read \(entries.count) file system entries."
        } catch {
            entries = []
            vm.errorMessage = error.localizedDescription
        }
    }

    private func runFS(_ op: (OneWireFileSystem) async throws -> Void) async {
        guard let driver = vm.selectedDS1923Driver else { return }
        vm.isBusy = true
        defer { vm.isBusy = false }
        let fs = OneWireFileSystem(driver: driver)
        do {
            try await op(fs)
            entries = try await fs.readDirectory()
            syncEditorFromSelection()
            vm.errorMessage = nil
        } catch {
            vm.errorMessage = error.localizedDescription
        }
    }

    private func readSelectedFile(name: String) async {
        guard let driver = vm.selectedDS1923Driver else { return }
        vm.isBusy = true
        defer { vm.isBusy = false }
        let fs = OneWireFileSystem(driver: driver)
        do {
            let data = try await fs.readFile(name: name)
            entries = try await fs.readDirectory()
            fileText = formatBytes(data)
            vm.errorMessage = nil
        } catch {
            vm.errorMessage = error.localizedDescription
        }
    }

    private func writeSelectedFile(name: String) async {
        let bytes: [UInt8]
        switch viewMode {
        case .ascii:
            bytes = Array(fileText.utf8)
        case .hex:
            bytes = fileText.split { $0.isWhitespace }.compactMap { UInt8($0, radix: 16) }
        }
        await runFS { try await $0.writeFile(name: name, data: bytes) }
    }

    private func syncEditorFromSelection() {
        guard let entry = selectedEntry, !entry.isDirectory else {
            fileText = ""
            return
        }
        fileText = formatBytes(entry.data)
    }

    private func formatBytes(_ bytes: [UInt8]) -> String {
        switch viewMode {
        case .hex:
            return bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        case .ascii:
            return String(bytes: bytes, encoding: .utf8) ?? ""
        }
    }
}
