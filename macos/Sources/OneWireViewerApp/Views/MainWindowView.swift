import AppKit
import OneWireCore
import SwiftUI

struct MainWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var vm: OneWireViewModel

    @State private var showDevicePopover = false
    @State private var showDiagnosticsSheet = false
    @State private var renamingROM: ROMAddress?
    @State private var draftAlias: String = ""

    private var connectionColor: Color {
        if vm.isSimulatorMode { return .orange }
        if !vm.isAdapterConnected { return .red }
        return vm.devices.contains(where: { $0.familyCode == 0x41 || $0.familyCode == 0x21 || $0.familyCode == 0x53 }) ? .green : .yellow
    }

    private var adapterTitle: String {
        if vm.isSimulatorMode { return "Simulator Mode" }
        if !vm.isAdapterConnected { return "No USB Adapter" }
        return vm.devices.contains(where: { $0.familyCode == 0x41 || $0.familyCode == 0x21 || $0.familyCode == 0x53 }) ? "DS9490R# Ready" : "Waiting for iButton"
    }

    private var toolbarDeviceLabel: String {
        guard let rom = vm.selectedROM else { return "No Adapter" }
        if rom.familyCode == 0x01 || rom.familyCode == 0x81 { return "No Sensor" }
        return vm.displayName(for: rom)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let update = vm.availableUpdate {
                updateBanner(update)
            }
            detailContent
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.canvas(colorScheme))
            .overlay(alignment: .bottom) {
                transientStatusOverlay
            }
            .animation(statusAnimation, value: vm.errorMessage)
            .animation(statusAnimation, value: vm.statusBanner)
            .task {
                await vm.runLifecycle()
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
                            Text(toolbarDeviceLabel)
                                .font(.system(size: 12.5, weight: .medium))
                            if vm.devices.count > 1 {
                                Text("\(vm.devices.count)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 0)
                                    .background(.quaternary, in: Capsule())
                            }
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6)
                    }
                    .fixedSize()
                    .accessibilityLabel("\(toolbarDeviceLabel), \(adapterTitle)")
                    #if DEBUG
                    .help("Select 1-Wire sensor, rename alias, or toggle Simulator Mode")
                    #else
                    .help("Select 1-Wire sensor or rename alias")
                    #endif
                    .popover(isPresented: $showDevicePopover, arrowEdge: .bottom) {
                        deviceSwitcherPopover
                    }
                }

                ToolbarItemGroup(placement: .automatic) {
                    Button {
                        Task {
                            await vm.refreshMissionResults()
                            await vm.refreshClock()
                        }
                    } label: {
                        toolbarLabel("Refresh", systemImage: "arrow.clockwise")
                    }
                    .fixedSize()
                    .disabled(vm.isBusy || vm.selectedDS1923Driver == nil)
                    .help("Refresh Mission & Clock")

                    if vm.supportsHumidity {
                        Button {
                            vm.showCalibrationPopover.toggle()
                        } label: {
                            toolbarLabel("Calibration", systemImage: "slider.horizontal.3")
                        }
                        .fixedSize()
                        .disabled(vm.isBusy || vm.selectedDS1923Driver == nil)
                        .help("Humidity Calibration Settings")
                        .popover(isPresented: $vm.showCalibrationPopover, arrowEdge: .bottom) {
                            calibrationPopoverContent
                        }
                    }

                    Button {
                        vm.showLiveCheckPopover.toggle()
                    } label: {
                        toolbarLabel("Live Check", systemImage: "thermometer.and.ellipsis")
                    }
                    .fixedSize()
                    .disabled(vm.isBusy || vm.selectedDS1923Driver == nil)
                    .help("Take an instant spot-check Temperature & Humidity reading")
                    .popover(isPresented: $vm.showLiveCheckPopover, arrowEdge: .bottom) {
                        liveCheckPopoverContent
                    }
                }

                ToolbarItem(placement: .automatic) {
                    Button {
                        withAnimation(statusAnimation) {
                            vm.showInspector.toggle()
                        }
                    } label: {
                        toolbarLabel("Inspector", systemImage: "sidebar.right")
                    }
                    .fixedSize()
                    .disabled(vm.selectedDS1923Driver == nil)
                    .help(vm.showInspector ? "Hide Mission Inspector" : "Show Mission Inspector")
                }
            }
            .sheet(isPresented: $showDiagnosticsSheet) {
                HardwareDiagnosticsSheet(vm: vm)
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

    private func toolbarLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 15, height: 15, alignment: .center)
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
        }
        .padding(.horizontal, 6)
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

            #if DEBUG
            if vm.isSimulatorMode {
                HStack {
                    Text("Simulated Sensor")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Simulated Sensor", selection: $vm.simulatedModel) {
                        ForEach(ThermochronModel.allCases, id: \.self) { model in
                            Text(model.displayName).tag(model)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
            }
            #endif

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
                                Image(systemName: (rom.familyCode == 0x41 || rom.familyCode == 0x21 || rom.familyCode == 0x53) ? "thermometer.medium" : "cable.connector")
                                    .foregroundStyle((rom.familyCode == 0x41 || rom.familyCode == 0x21 || rom.familyCode == 0x53) ? Color.accentColor : .secondary)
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
                        .buttonStyle(TactilePressButtonStyle())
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

            Divider()

            VStack(spacing: 6) {
                Button {
                    showDevicePopover = false
                    showDiagnosticsSheet = true
                } label: {
                    Label("Hardware Diagnostics…", systemImage: "stethoscope")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .controlSize(.small)
                .disabled(vm.selectedDS1923Driver == nil)

                #if DEBUG
                Button {
                    showDevicePopover = false
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    if panel.runModal() == .OK, let url = panel.url {
                        Task { await vm.loadDiagnosticDump(from: url) }
                    }
                } label: {
                    Label("Load Diagnostic Dump…", systemImage: "doc.badge.gearshape")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .controlSize(.small)
                #endif
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    @ViewBuilder
    private var detailContent: some View {
        if let rom = vm.selectedROM {
            if rom.familyCode == 0x41 || rom.familyCode == 0x21 || rom.familyCode == 0x53 {
                MissionTabView(vm: vm)
            } else if rom.familyCode == 0x81 || rom.familyCode == 0x01 {
                OnboardingSetupView(vm: vm, adapterROM: rom)
            } else {
                DescriptionTabView(rom: rom)
            }
        } else {
            OnboardingSetupView(vm: vm, adapterROM: nil)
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
                .accessibilityLabel("Refresh live spot-check reading")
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
        AppTheme.fluidSpring(reduceMotion: reduceMotion, duration: 0.30)
    }

    private var statusTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    private func updateBanner(_ update: AvailableUpdate) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.white)
            Text(vm.isUpdating ? (vm.updateStatusText ?? "Updating…") : "Update Available: FAME OneWire v\(update.version)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
            Spacer()
            if vm.isUpdating {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            } else {
                Button("Update & Restart") {
                    Task { await vm.installAvailableUpdate() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.blue)
                .controlSize(.small)

                Button("Later") {
                    vm.availableUpdate = nil
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.white.opacity(0.9))
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor)
    }

    private var windowTitle: String {
        if let rom = vm.selectedROM {
            return "FAME OneWire - \(vm.displayName(for: rom)) (\(rom.hexString))"
        }
        return "FAME OneWire - \(vm.adapterStatusText)"
    }
}
