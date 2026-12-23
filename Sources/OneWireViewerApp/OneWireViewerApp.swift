import OneWireCore
import SwiftUI

@main
struct OneWireViewerApp: App {
    @State private var vm: OneWireViewModel

    init() {
        LegacyDefaultsMigrator.migrateIfNeeded()
        _vm = State(initialValue: OneWireViewModel())
    }

    var body: some Scene {
        WindowGroup("FAME OneWire") {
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
                .disabled(vm.missionData == nil || !vm.supportsHumidity)

                Button("Export Combined Temp & RH CSV...") {
                    vm.exportCSV(.combined)
                }
                .disabled(vm.missionData == nil || !vm.supportsHumidity)

                Divider()

                Button("Export Template Workbook (.xlsx)...") {
                    vm.exportCSV(.templateXLSX)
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

                Picker("Temperature Unit", selection: Binding(get: { vm.temperatureUnit }, set: { vm.temperatureUnit = $0 })) {
                    ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                        Text(unit.label).tag(unit)
                    }
                }
            }

            CommandMenu("Tools") {
                #if DEBUG
                Toggle("Simulator Mode (No Hardware Needed)", isOn: Binding(get: { vm.isSimulatorMode }, set: { vm.isSimulatorMode = $0 }))
                #endif

                Picker("Bus Search Mode", selection: Binding(get: { vm.searchMode }, set: { vm.searchMode = $0 })) {
                    ForEach(SearchMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                Picker("Device Polling Rate", selection: Binding(get: { vm.pollingIntervalSeconds }, set: { vm.pollingIntervalSeconds = $0 })) {
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds (Default)").tag(5.0)
                    Text("10 seconds").tag(10.0)
                    Text("30 seconds").tag(30.0)
                }
            }
        }
    }
}
