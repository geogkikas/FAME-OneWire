import SwiftUI

struct MemoryTabView: View {
    @ObservedObject var vm: OneWireViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Memory Bank", selection: $vm.selectedMemoryRegion) {
                    ForEach(OneWireViewModel.MemoryRegion.allCases) { region in
                        Text(region.rawValue).tag(region)
                    }
                }
                .onChange(of: vm.selectedMemoryRegion) { _, _ in
                    Task { await vm.loadMemoryRegion() }
                }

                Button("Read Pages") {
                    Task { await vm.loadMemoryRegion() }
                }
                .disabled(vm.isBusy)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(vm.memoryPages, id: \.page) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: "Page %02d (0x%04X)", entry.page, entry.page * 32))
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            Text(hexDump(entry.bytes))
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .padding()
    }

    private func hexDump(_ bytes: [UInt8]) -> String {
        let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        let ascii = bytes.map { ($0 >= 32 && $0 <= 126) ? String(UnicodeScalar($0)) : "." }.joined()
        return "\(hex)   |\(ascii)|"
    }
}
