import OneWireCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var vm: OneWireViewModel

    var body: some View {
        VStack(spacing: 0) {
            if let err = vm.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(err)
                        .font(.caption)
                    Spacer()
                    if !vm.isSimulatorMode {
                        Button("Enable Simulator Mode") {
                            vm.isSimulatorMode = true
                        }
                        .font(.caption)
                    }
                    Button("Dismiss") { vm.errorMessage = nil }
                        .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.red.opacity(0.15))
            }

            HSplitView {
                // Section A — Device List + Search Mode
                DeviceListSidebar(vm: vm)

                // Section B — Selected Device Tabs
                VStack(spacing: 0) {
                    if let rom = vm.selectedROM {
                        Picker("Device Tab", selection: $vm.selectedMainTab) {
                            ForEach(availableTabs(for: rom)) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(10)

                        Divider()

                        Group {
                            switch vm.selectedMainTab {
                            case .description:
                                DescriptionTabView(rom: rom)
                            case .realTime:
                                RealTimeTabView(vm: vm)
                            case .clock:
                                ClockTabView(vm: vm)
                            case .memory:
                                MemoryTabView(vm: vm)
                            case .mission:
                                MissionTabView(vm: vm)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView(
                            "No 1-Wire Device Selected",
                            systemImage: "cable.connector.slash",
                            description: Text("Connect your DS9490R# + DS1923-F5 iButton, or enable Simulator Mode under Tools.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }

            if let banner = vm.statusBanner {
                Divider()
                HStack {
                    Text(banner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
        }
        .frame(minWidth: 960, minHeight: 620)
        .navigationTitle("OneWireViewer — \(vm.selectedROM?.hexString ?? vm.adapterStatusText)")
    }

    private func availableTabs(for rom: ROMAddress) -> [OneWireViewModel.MainTab] {
        if rom.familyCode == 0x41 {
            return OneWireViewModel.MainTab.allCases
        }
        return [.description]
    }
}
