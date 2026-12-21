import OneWireCore
import SwiftUI

struct DeviceListSidebar: View {
    @ObservedObject var vm: OneWireViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Device List")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            Divider()

            List(vm.devices, selection: $vm.selectedROM) { rom in
                HStack(spacing: 6) {
                    Text("\(rom.hexString)  \(rom.partName)")
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                }
                .tag(rom)
            }
            .listStyle(.sidebar)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(vm.devices.count) Device\(vm.devices.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(vm.isSimulatorMode ? "(Simulator)" : "(DS9490) USB1")
                        .font(.caption)
                        .foregroundStyle(vm.isSimulatorMode ? .orange : .secondary)
                        .lineLimit(1)
                }

                GroupBox("1-Wire Search Mode") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(SearchMode.allCases, id: \.self) { mode in
                            Button {
                                vm.searchMode = mode
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: vm.searchMode == mode ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(vm.searchMode == mode ? Color.accentColor : .secondary)
                                    Text(mode.rawValue)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
            }
            .padding(10)
        }
        .frame(minWidth: 235, idealWidth: 255, maxWidth: 300)
    }
}
