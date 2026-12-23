import AppKit
import OneWireCore
import SwiftUI

struct DeviceListSidebar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var vm: OneWireViewModel

    @State private var renamingROM: ROMAddress?
    @State private var draftAlias: String = ""

    private var connectionColor: Color {
        if vm.isSimulatorMode { return .orange }
        return vm.devices.isEmpty ? .red : .green
    }

    private var adapterTitle: String {
        if vm.isSimulatorMode { return "Simulator Mode" }
        return vm.devices.isEmpty ? "Adapter / Probe Idle" : "DS9490R# Ready"
    }

    private var adapterSubtitle: String {
        if vm.isSimulatorMode { return "Simulated DS1923-F5# bus" }
        return vm.devices.isEmpty ? "Connect DS9490R# & seat 1 iButton" : "1-Wire bus connected"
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
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            List(vm.devices, selection: $vm.selectedROM) { rom in
                let customAlias = vm.alias(for: rom)
                HStack(spacing: 10) {
                    Image(systemName: (rom.familyCode == 0x41 || rom.familyCode == 0x21 || rom.familyCode == 0x53) ? "thermometer.medium" : "cable.connector")
                        .font(.body)
                        .foregroundStyle((rom.familyCode == 0x41 || rom.familyCode == 0x21 || rom.familyCode == 0x53) ? Color.accentColor : .secondary)
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.displayName(for: rom))
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)

                        Text(customAlias != nil ? "...\(rom.hexString.suffix(8))" : rom.hexString)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        if rom == vm.selectedROM, (rom.familyCode == 0x41 || rom.familyCode == 0x21 || rom.familyCode == 0x53), let status = vm.missionData?.status {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(status.isMissionActive ? Color.green : Color.secondary.opacity(0.6))
                                    .frame(width: 6, height: 6)
                                Text(status.isMissionActive ? "Active · \(status.sampleCount) pts" : "Stopped · \(status.sampleCount) pts")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(status.isMissionActive ? .green : .secondary)
                            }
                            .padding(.top, 1)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .padding(.vertical, 4)
                .tag(rom)
                .contextMenu {
                    Button("Rename Sensor…") {
                        draftAlias = vm.alias(for: rom) ?? ""
                        renamingROM = rom
                    }
                    Button("Copy ROM Address") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(rom.hexString, forType: .string)
                        vm.showStatus("Copied ROM \(rom.hexString)")
                    }
                    if customAlias != nil {
                        Divider()
                        Button("Clear Alias", role: .destructive) {
                            vm.setAlias(nil, for: rom)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(connectionColor)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(adapterTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(vm.isSimulatorMode ? .orange : .primary)
                        Text(adapterSubtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                #if DEBUG
                if !vm.isSimulatorMode && vm.devices.isEmpty {
                    Button("Enable Simulator Mode") {
                        vm.isSimulatorMode = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                #endif
            }
            .padding(12)
            .background(AppTheme.elevated(colorScheme).opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(AppTheme.border(colorScheme), lineWidth: 0.5)
            )
            .padding(12)
        }
        .alert("Rename Sensor", isPresented: Binding(
            get: { renamingROM != nil },
            set: { if !$0 { renamingROM = nil } }
        )) {
            TextField("e.g. Lab Fridge A", text: $draftAlias)
            Button("Cancel", role: .cancel) { renamingROM = nil }
            Button("Save") {
                if let rom = renamingROM {
                    vm.setAlias(draftAlias, for: rom)
                }
                renamingROM = nil
            }
        } message: {
            if let rom = renamingROM {
                Text("Set a custom label for \(rom.hexString).")
            }
        }
    }
}
