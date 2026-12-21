import SwiftUI

struct MemoryTabView: View {
    @ObservedObject var vm: OneWireViewModel

    @State private var editPageNumber: Int = 0
    @State private var editHexString: String = ""
    @State private var showEditSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Banks List (matching Windows Screenshot 5)
            GroupBox("Banks") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(OneWireViewModel.MemoryBank.allCases) { bank in
                        Button {
                            vm.selectedMemoryBank = bank
                            Task { await vm.loadMemoryBank() }
                        } label: {
                            HStack {
                                Text(bank.rawValue)
                                    .font(.body)
                                    .foregroundStyle(vm.selectedMemoryBank == bank ? Color.white : .primary)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(vm.selectedMemoryBank == bank ? Color.accentColor : Color.clear)
                            .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
            }

            HStack(alignment: .top, spacing: 10) {
                // Left Info Table
                GroupBox("Info") {
                    let bank = vm.selectedMemoryBank
                    VStack(spacing: 0) {
                        bankInfoRow("Start Address", bank.startAddressHex)
                        Divider()
                        bankInfoRow("Bank Size", "\(bank.sizeBytes) B")
                        Divider()
                        bankInfoRow("Is General Purpose?", bank.isGeneralPurpose ? "TRUE" : "FALSE")
                        Divider()
                        bankInfoRow("Is Non-Volatile?", bank.isNonVolatile ? "TRUE" : "FALSE")
                        Divider()
                        bankInfoRow("Is Read-Only?", bank.isReadOnly ? "TRUE" : "FALSE")
                        Divider()
                        bankInfoRow("Is Read-Write?", bank.isReadWrite ? "TRUE" : "FALSE")
                        Divider()
                        bankInfoRow("Is Write-Once?", bank.isWriteOnce ? "TRUE" : "FALSE")
                    }
                    .frame(width: 240)
                }

                // Right Contents + Refresh / Commit Changes
                GroupBox("Contents") {
                    VStack(alignment: .leading, spacing: 8) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(vm.memoryPages, id: \.page) { entry in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(String(format: "Page %02d (0x%04X)", entry.page, entry.page * 32))
                                                .font(.caption)
                                                .fontWeight(.semibold)
                                                .foregroundStyle(.secondary)
                                            Spacer()
                                            if vm.selectedMemoryBank == .userData {
                                                Button("Edit") {
                                                    editPageNumber = entry.page
                                                    editHexString = entry.bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
                                                    showEditSheet = true
                                                }
                                                .font(.caption)
                                            }
                                        }
                                        Text(hexDump(entry.bytes))
                                            .font(.system(size: 11, design: .monospaced))
                                            .textSelection(.enabled)
                                    }
                                    .padding(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 4))
                                }
                            }
                        }

                        HStack {
                            Spacer()
                            Button("Refresh") {
                                Task { await vm.loadMemoryBank() }
                            }
                            Button("Commit Changes") {
                                if let first = vm.memoryPages.first {
                                    editPageNumber = first.page
                                    editHexString = first.bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
                                    showEditSheet = true
                                }
                            }
                            .disabled(vm.selectedMemoryBank != .userData)
                        }
                        .disabled(vm.isBusy)
                    }
                    .padding(6)
                }
            }
        }
        .padding(10)
        .sheet(isPresented: $showEditSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Edit User Data Memory — Page \(editPageNumber)")
                    .font(.headline)
                Text("Enter 32 hex bytes separated by spaces:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $editHexString)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 100)
                    .border(Color.secondary.opacity(0.3))
                HStack {
                    Spacer()
                    Button("Cancel") { showEditSheet = false }
                    Button("Commit") {
                        let tokens = editHexString.split { $0.isWhitespace }
                        let parsed = tokens.compactMap { UInt8($0, radix: 16) }
                        if parsed.count == 32 {
                            showEditSheet = false
                            Task { await vm.commitUserMemoryPage(page: editPageNumber, bytes: parsed) }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .frame(width: 480)
        }
    }

    private func bankInfoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func hexDump(_ bytes: [UInt8]) -> String {
        let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        let ascii = bytes.map { ($0 >= 32 && $0 <= 126) ? String(UnicodeScalar($0)) : "." }.joined()
        return "\(hex)   |\(ascii)|"
    }
}
