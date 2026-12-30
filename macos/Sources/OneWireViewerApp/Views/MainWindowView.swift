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
                    .buttonStyle(CapsuleToolbarButtonStyle())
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
                            .disabled(vm.isBusy || vm.selectedDS1923Driver == nil)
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
                        .buttonStyle(CapsuleToolbarButtonStyle(isActive: vm.showInspector && vm.selectedDS1923Driver != nil))
                        .disabled(vm.selectedDS1923Driver == nil)
                        .help(vm.showInspector ? "Hide Mission Inspector" : "Show Mission Inspector")
                    }
                    .fixedSize()
                    .buttonStyle(CapsuleToolbarButtonStyle())
                    .controlSize(.regular)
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
            } else {
                DescriptionTabView(rom: rom)
            }
        } else {
            VStack {
                Spacer()
                VStack(spacing: 18) {
                    ZStack {
                        Circle()
                            .fill(Color.secondary.opacity(colorScheme == .dark ? 0.16 : 0.10))
                            .frame(width: 56, height: 56)
                        Image(systemName: "cable.connector.slash")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 6) {
                        Text("No USB Adapter Connected")
                            .font(.title3.weight(.semibold))
                        Text("Connect your DS9490R# 1-Wire USB adapter to read and configure iButton data loggers.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        emptyStateStepRow(number: "1", text: "Plug the DS9490R# adapter into a USB port")
                        emptyStateStepRow(number: "2", text: "Seat a DS1923, DS1922L/T/E, DS1921G/H/Z, or DS1925 iButton on the probe")
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.elevated(colorScheme), in: RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Listening for USB adapter automatically…")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }

                    HStack(spacing: 10) {
                        Button {
                            Task { await vm.reconnectTransport() }
                        } label: {
                            Label("Retry Connection", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)

                        #if DEBUG
                        if !vm.isSimulatorMode {
                            Button("Enable Simulator Mode") {
                                vm.isSimulatorMode = true
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                        }
                        #endif
                    }
                }
                .padding(28)
                .frame(maxWidth: 460)
                .background(AppTheme.card(colorScheme), in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(AppTheme.border(colorScheme), lineWidth: 0.5)
                )
                .padding(24)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func emptyStateStepRow(number: String, text: String) -> some View {
        HStack(spacing: 10) {
            Text(number)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(Color.secondary.opacity(0.16), in: Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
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

private struct CapsuleToolbarButtonStyle: ButtonStyle {
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        CapsuleToolbarButtonBody(configuration: configuration, isActive: isActive)
    }
}

private struct CapsuleToolbarButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration
    let isActive: Bool

    private var backgroundColor: Color {
        if isActive && isEnabled {
            return Color.accentColor.opacity(configuration.isPressed ? 0.30 : (isHovered ? 0.26 : 0.22))
        }
        if colorScheme == .dark {
            if configuration.isPressed { return Color.white.opacity(0.16) }
            if isHovered && isEnabled { return Color.white.opacity(0.12) }
            return Color.white.opacity(0.07)
        } else {
            if configuration.isPressed { return Color.black.opacity(0.10) }
            if isHovered && isEnabled { return Color.black.opacity(0.07) }
            return Color.black.opacity(0.04)
        }
    }

    private var borderColor: Color {
        if isActive && isEnabled {
            return Color.accentColor.opacity(0.45)
        }
        if colorScheme == .dark {
            return Color.white.opacity(isHovered && isEnabled ? 0.24 : 0.14)
        } else {
            return Color.black.opacity(isHovered && isEnabled ? 0.18 : 0.12)
        }
    }

    var body: some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(backgroundColor))
            .overlay(Capsule().strokeBorder(borderColor, lineWidth: 0.75))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1.0 : 0.42)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}
