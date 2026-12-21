import OneWireCore
import SwiftUI

struct DeviceListSidebar: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var vm: OneWireViewModel

    private var connectionColor: Color {
        if vm.isSimulatorMode { return .orange }
        return vm.devices.isEmpty ? .red : .green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Devices")
                    .font(.headline)
                Spacer()
                Text("\(vm.devices.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            List(vm.devices, selection: $vm.selectedROM) { rom in
                HStack(spacing: 8) {
                    Image(systemName: rom.familyCode == 0x41 ? "thermometer.medium" : "cable.connector")
                        .foregroundStyle(rom.familyCode == 0x41 ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rom.partName)
                            .font(.caption.weight(.medium))
                        Text(rom.hexString)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if rom == vm.selectedROM && rom.familyCode == 0x41 && vm.missionData?.status.isMissionActive == true {
                        Circle()
                            .fill(.green)
                            .frame(width: 7, height: 7)
                    }
                }
                .padding(.vertical, 2)
                .tag(rom)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(connectionColor)
                        .frame(width: 7, height: 7)
                    Text(vm.isSimulatorMode ? "Simulator" : "DS9490R# USB1")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(vm.isSimulatorMode ? .orange : .secondary)
                        .lineLimit(1)
                    Spacer()
                }

                Picker("Search", selection: $vm.searchMode) {
                    ForEach(SearchMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
            .padding(10)
        }
        .frame(minWidth: 230, idealWidth: 250, maxWidth: 285)
        .background(AppTheme.sidebar(colorScheme))
    }
}
