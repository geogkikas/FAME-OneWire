import OneWireCore
import SwiftUI

@main
struct OneWireViewerApp: App {
    @StateObject private var vm = OneWireViewModel()

    var body: some Scene {
        WindowGroup("FAME Hygrochron Classic") {
            MainWindowView(vm: vm)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    Task { await vm.checkForUpdates() }
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("Export Temperature CSV...") {
                    vm.exportCSV(.temperature)
                }
                .disabled(vm.missionData == nil)

                Button("Export Humidity CSV...") {
                    vm.exportCSV(.humidity)
                }
                .disabled(vm.missionData == nil)

                Button("Export Combined Temp & RH CSV...") {
                    vm.exportCSV(.combined)
                }
                .disabled(vm.missionData == nil)
            }

            CommandMenu("View") {
                Button("Refresh Device List") {
                    Task { await vm.pollDevices() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Refresh Mission Results") {
                    Task { await vm.refreshMissionResults() }
                }
                .disabled(vm.selectedDS1923Driver == nil)

                Divider()

                Picker("Temperature Unit", selection: $vm.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                        Text(unit.label).tag(unit)
                    }
                }

                Divider()

                Toggle("Minimal Mode", isOn: $vm.isMinimalMode)
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }

            CommandMenu("Tools") {
                Toggle("Simulator Mode (No Hardware Needed)", isOn: $vm.isSimulatorMode)

                Picker("Device Polling Rate", selection: $vm.pollingIntervalSeconds) {
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds (Default)").tag(10.0)
                    Text("30 seconds").tag(30.0)
                }
            }
        }
    }
}
