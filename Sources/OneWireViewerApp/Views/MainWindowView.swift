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
                        let tabs = vm.availableTabs(for: rom)
                        if tabs.count > 1 {
                            Picker("Device Tab", selection: $vm.selectedMainTab) {
                                ForEach(tabs) { tab in
                                    Text(tab.rawValue).tag(tab)
                                }
                            }
                            .pickerStyle(.segmented)
                            .padding(8)

                            Divider()
                        }

                        Group {
                            if vm.isMinimalMode && rom.familyCode == 0x41 {
                                VStack(spacing: 0) {
                                    ClockBannerView(vm: vm)
                                        .padding(.horizontal, 10)
                                        .padding(.top, 10)
                                    MissionTabView(vm: vm)
                                }
                            } else {
                                switch vm.selectedMainTab {
                                case .description:
                                    DescriptionTabView(rom: rom)
                                case .realTimeTemperature:
                                    RealTimeTemperatureTabView(vm: vm)
                                case .realTimeHumidity:
                                    RealTimeHumidityTabView(vm: vm)
                                case .clock:
                                    ClockTabView(vm: vm)
                                case .memory:
                                    MemoryTabView(vm: vm)
                                case .file:
                                    FileTabView(vm: vm)
                                case .password:
                                    PasswordTabView(vm: vm)
                                case .mission:
                                    MissionTabView(vm: vm)
                                }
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

            Divider()
            HStack {
                Text(vm.statusBanner ?? "Done polling.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .frame(minWidth: 1020, minHeight: 650)
        .navigationTitle(windowTitle)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Picker("Interface Mode", selection: $vm.isMinimalMode) {
                    Text("Classic").tag(false)
                    Text("Minimal").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .help("Classic: all 8 Windows tabs. Minimal: single-page Clock & Mission view.")
            }
        }
    }

    private var windowTitle: String {
        if let rom = vm.selectedROM {
            return "FAME Hygrochron Classic - \(rom.hexString) \(rom.partName)"
        }
        return "FAME Hygrochron Classic - \(vm.adapterStatusText)"
    }
}
