import AppKit
import OneWireCore
import SwiftUI

struct MainWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var vm: OneWireViewModel

    @State private var showDevicePopover = false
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

    var body: some View {
        detailContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.canvas(colorScheme))
            .overlay(alignment: .bottom) {
                transientStatusOverlay
            }
            .frame(minWidth: 1020, minHeight: 650)
            .navigationTitle(windowTitle)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button {
                        showDevicePopover.toggle()
                    } label: {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(connectionColor)
                                .frame(width: 8, height: 8)
                            Text(vm.selectedROM.map { vm.displayName(for: $0) } ?? "No Sensor")
                                .fontWeight(.medium)
                            if vm.devices.count > 1 {
                                Text("\(vm.devices.count)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 0)
                                    .background(.quaternary, in: Capsule())
                            }
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .fixedSize()
                    #if DEBUG
                    .help("Select 1-Wire sensor, rename alias, or toggle Simulator Mode")
                    #else
                    .help("Select 1-Wire sensor or rename alias")
                    #endif
                    .popover(isPresented: $showDevicePopover, arrowEdge: .bottom) {
                        deviceSwitcherPopover
                    }
                }

                ToolbarItem(placement: .automatic) {
                    HStack(spacing: 10) {
                        Button {
                            Task {
                                await vm.refreshMissionResults()
                                await vm.refreshClock()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.clockwise")
                                Text("Refresh")
                            }
                        }
                        .fixedSize()
                        .disabled(vm.isBusy || vm.selectedDS1923Driver == nil)
                        .help("Refresh Mission & Clock")

                        if vm.supportsHumidity {
                            Button {
                                vm.showCalibrationPopover.toggle()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "slider.horizontal.3")
                                    Text("Calibration")
                                }
                            }
                            .fixedSize()
                            .help("Humidity Calibration Settings")
                            .popover(isPresented: $vm.showCalibrationPopover, arrowEdge: .bottom) {
                                calibrationPopoverContent
                            }
                        }

                        Button {
                            vm.showLiveCheckPopover.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "thermometer.and.ellipsis")
                                Text("Live Check")
                            }
                        }
                        .fixedSize()
                        .disabled(vm.isBusy || vm.selectedDS1923Driver == nil)
                        .help("Take an instant spot-check Temperature & Humidity reading")
                        .popover(isPresented: $vm.showLiveCheckPopover, arrowEdge: .bottom) {
                            liveCheckPopoverContent
                        }

                        Divider()
                            .frame(height: 16)
                            .padding(.horizontal, 2)

                        Button {
                            withAnimation(statusAnimation) {
                                vm.showInspector.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "sidebar.right")
                                Text("Inspector")
                            }
                        }
                        .fixedSize()
                        .disabled(vm.selectedDS1923Driver == nil)
                        .help(vm.showInspector ? "Hide Mission Inspector" : "Show Mission Inspector")
                    }
                    .fixedSize()
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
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

    private var deviceSwitcherPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(connectionColor)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(adapterTitle)
                        .font(.subheadline.weight(.semibold))
                    Text(vm.isSimulatorMode ? "Simulated DS1923-F5# bus" : "1-Wire USB Adapter")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                #if DEBUG
                Toggle("Simulator", isOn: $vm.isSimulatorMode)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                #endif
            }

            Divider()

            if vm.devices.isEmpty {
                #if DEBUG
                Text("No 1-Wire devices detected. Seat one DS1923-F5# on the probe or enable Simulator Mode.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #else
                Text("No 1-Wire devices detected. Connect the DS9490R# USB adapter and seat one DS1923-F5# on the probe.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #endif
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Detected Devices (\(vm.devices.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(vm.devices) { rom in
                        let isSelected = rom == vm.selectedROM
                        Button {
                            vm.selectedROM = rom
                            showDevicePopover = false
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: rom.familyCode == 0x41 ? "thermometer.medium" : "cable.connector")
                                    .foregroundStyle(rom.familyCode == 0x41 ? Color.accentColor : .secondary)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(vm.displayName(for: rom))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(rom.hexString)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let selected = vm.selectedROM {
                Divider()
                HStack(spacing: 8) {
                    Button("Rename Sensor…") {
                        draftAlias = vm.alias(for: selected) ?? ""
                        renamingROM = selected
                        showDevicePopover = false
                    }
                    Button("Copy ROM") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(selected.hexString, forType: .string)
                        vm.showStatus("Copied ROM \(selected.hexString)")
                        showDevicePopover = false
                    }
                    if vm.alias(for: selected) != nil {
                        Spacer()
                        Button("Clear Alias", role: .destructive) {
                            vm.setAlias(nil, for: selected)
                        }
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    @ViewBuilder
    private var detailContent: some View {
        if let rom = vm.selectedROM {
            if rom.familyCode == 0x41 {
                MissionTabView(vm: vm)
            } else {
                DescriptionTabView(rom: rom)
            }
        } else {
            ContentUnavailableView {
                Label("No 1-Wire Device Selected", systemImage: "cable.connector.slash")
            } description: {
                #if DEBUG
                Text("Connect your DS9490R# + DS1923-F5# iButton, or enable Simulator Mode.")
                #else
                Text("Connect your DS9490R# USB adapter and seat one DS1923-F5# iButton on the probe.")
                #endif
            } actions: {
                #if DEBUG
                if !vm.isSimulatorMode {
                    Button("Enable Simulator Mode") {
                        vm.isSimulatorMode = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                #endif
            }
        }
    }

    @ViewBuilder
    private var transientStatusOverlay: some View {
        if let err = vm.errorMessage {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(err)
                    .font(.caption)
                    .lineLimit(2)
                #if DEBUG
                if !vm.isSimulatorMode {
                    Button("Enable Simulator Mode") {
                        vm.isSimulatorMode = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                #endif
                Button("Dismiss") {
                    vm.errorMessage = nil
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.red.opacity(0.35), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            .padding(.bottom, 14)
            .transition(statusTransition)
        } else if let status = vm.statusBanner {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(status)
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(AppTheme.border(colorScheme), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            .padding(.bottom, 14)
            .transition(statusTransition)
        }
    }

    private var calibrationPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Humidity Calibration")
                .font(.headline)
            Toggle("Factory Calibration (Page 18)", isOn: $vm.factoryHumidityCalibration)
            Toggle("%RH Temperature Compensation", isOn: $vm.tempCompensatedHumidity)
            Toggle("Saturation Drift Compensation", isOn: $vm.saturationDriftCompensated)
            Toggle("Limit %RH to 0%–100%", isOn: $vm.limitSaturationDrift)
        }
        .toggleStyle(.checkbox)
        .padding(14)
        .frame(width: 265, alignment: .leading)
    }

    private var liveCheckPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Live Spot Check", systemImage: "thermometer.and.ellipsis")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await vm.performForcedConversion() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(vm.isBusy)
                .help("Read instantaneous Temperature & Humidity")
            }

            if let reading = vm.realTimeReading {
                let convertedTemp = vm.temperatureUnit.convert(fromCelsius: reading.temperatureC)
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Temperature")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(convertedTemp, format: .number.precision(.fractionLength(2))) \(vm.temperatureUnit.label)")
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                    if vm.supportsHumidity {
                        Divider().frame(height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Humidity")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(reading.humidityPercent, format: .number.precision(.fractionLength(1))) %RH")
                                .font(.title3.weight(.semibold).monospacedDigit())
                        }
                    }
                }
                Text("Measured at \(reading.timestamp.formatted(date: .omitted, time: .standard))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("Click refresh to take an instantaneous reading without starting a mission.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 280)
        .task {
            if vm.realTimeReading == nil && !vm.isBusy {
                await vm.performForcedConversion()
            }
        }
    }

    private var statusAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 1.0)
    }

    private var statusTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    private var windowTitle: String {
        if let rom = vm.selectedROM {
            return "FAME Hygrochron - \(vm.displayName(for: rom)) (\(rom.hexString))"
        }
        return "FAME Hygrochron - \(vm.adapterStatusText)"
    }
}
