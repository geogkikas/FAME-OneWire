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
                HStack(spacing: 8) {
                    Image(systemName: rom.familyCode == 0x41 ? "thermometer.medium" : "cable.connector")
                        .foregroundStyle(rom.familyCode == 0x41 ? .blue : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rom.hexString)
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.medium)
                        Text(rom.partName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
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
                    Text(vm.adapterStatusText)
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
        .frame(minWidth: 230, idealWidth: 260, maxWidth: 310)
    }
}
