import AppKit
import Foundation
import OneWireCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class OneWireViewModel: ObservableObject {
    enum MainTab: String, CaseIterable, Identifiable {
        case description = "Description"
        case realTime = "Real-Time Temp/Humidity"
        case clock = "Clock"
        case memory = "Memory"
        case mission = "Mission"
        var id: String { rawValue }
    }

    enum MissionSubTab: String, CaseIterable, Identifiable {
        case status = "Status"
        case temperatureLog = "Temperature Data Log"
        case humidityLog = "Humidity Data Log"
        var id: String { rawValue }
    }

    enum MemoryRegion: String, CaseIterable, Identifiable {
        case sram = "General Purpose SRAM (Pages 0–15)"
        case registers = "RTC & Mission Registers (Pages 16–17)"
        case calibration = "Calibration Memory (Pages 18–19)"
        var id: String { rawValue }

        var pageRange: ClosedRange<Int> {
            switch self {
            case .sram: return 0...15
            case .registers: return 16...17
            case .calibration: return 18...19
            }
        }
    }

    @Published var isSimulatorMode: Bool = false {
        didSet { Task { await reconnectTransport() } }
    }
    @Published var searchMode: SearchMode = .normal {
        didSet { Task { await pollDevices() } }
    }
    @Published var pollingIntervalSeconds: Double = 10.0 {
        didSet { restartPollingTimer() }
    }

    @Published var devices: [ROMAddress] = []
    @Published var selectedROM: ROMAddress? {
        didSet {
            if selectedROM != oldValue {
                Task { await loadSelectedDeviceData() }
            }
        }
    }
    @Published var adapterStatusText: String = "DS9490 USB1 (Disconnected)"
    @Published var selectedMainTab: MainTab = .description
    @Published var selectedMissionSubTab: MissionSubTab = .status

    // Device state
    @Published var missionData: DS1923MissionData?
    @Published var realTimeReading: DS1923RealTimeReading?
    @Published var deviceClock: Date?
    @Published var passwordConfig: DS1923PasswordConfig = .default
    @Published var passwordStatus: DS1923PasswordStatus?
    @Published var memoryPages: [(page: Int, bytes: [UInt8])] = []
    @Published var selectedMemoryRegion: MemoryRegion = .registers

    // Mission view controls (matching Windows Section C)
    @Published var temperatureUnit: TemperatureUnit = .celsius
    @Published var tempCompensatedHumidity: Bool = true
    @Published var limitSaturationDrift: Bool = true

    // UI state
    @Published var isBusy: Bool = false
    @Published var downloadProgress: Double = 0
    @Published var errorMessage: String?
    @Published var statusBanner: String?
    @Published var showInitializeMissionSheet: Bool = false
    @Published var showOverwriteMissionAlert: Bool = false

    private var transport: OneWireTransport
    private var pollingTask: Task<Void, Never>?

    init() {
        self.transport = DS2490USBTransport()
        Task {
            await reconnectTransport()
        }
        restartPollingTimer()
    }

    var selectedDS1923Driver: DS1923Driver? {
        guard let rom = selectedROM, rom.familyCode == 0x41 else { return nil }
        return DS1923Driver(transport: transport, rom: rom, passwords: passwordConfig)
    }

    func reconnectTransport() async {
        await transport.close()
        transport = isSimulatorMode ? SimulatedDS1923Transport() : DS2490USBTransport()
        missionData = nil
        realTimeReading = nil
        deviceClock = nil
        memoryPages = []
        selectedROM = nil
        devices = []

        do {
            try await transport.open()
            adapterStatusText = transport.adapterLabel
            errorMessage = nil
            await pollDevices()
        } catch {
            adapterStatusText = isSimulatorMode ? "Simulator Error" : "DS9490 USB1 (Not Connected)"
            errorMessage = error.localizedDescription
        }
    }

    func pollDevices() async {
        guard searchMode != .paused, !isBusy else { return }
        if !transport.isConnected {
            do {
                try await transport.open()
                adapterStatusText = transport.adapterLabel
                errorMessage = nil
            } catch {
                devices = []
                adapterStatusText = isSimulatorMode ? "Simulator Error" : "DS9490 USB1 (Not Connected)"
                return
            }
        }

        do {
            let found = try await transport.searchDevices(alarmingOnly: searchMode == .alarming)
            devices = found
            if let current = selectedROM, !found.contains(current) {
                selectedROM = found.first(where: { $0.familyCode == 0x41 }) ?? found.first
            } else if selectedROM == nil {
                selectedROM = found.first(where: { $0.familyCode == 0x41 }) ?? found.first
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadSelectedDeviceData() async {
        guard !isBusy, let driver = selectedDS1923Driver else {
            if selectedDS1923Driver == nil {
                missionData = nil
                realTimeReading = nil
                deviceClock = nil
                memoryPages = []
            }
            return
        }
        await refreshMissionResults(driver: driver)
        await refreshClock(driver: driver)
        await loadMemoryRegion(driver: driver)
    }

    func refreshMissionResults(driver explicitDriver: DS1923Driver? = nil) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        isBusy = true
        downloadProgress = 0
        defer { isBusy = false }

        do {
            let data = try await driver.readMissionData { [weak self] prog in
                Task { @MainActor in self?.downloadProgress = prog }
            }
            missionData = data
            errorMessage = nil
            statusBanner = "Loaded \(data.samples.count) samples from \(data.rom.hexString)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestStartNewMission() {
        if missionData?.status.isMissionActive == true || (missionData?.status.sampleCount ?? 0) > 0 {
            showOverwriteMissionAlert = true
        } else {
            showInitializeMissionSheet = true
        }
    }

    func startNewMission(config: DS1923MissionConfig) async {
        guard let driver = selectedDS1923Driver else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await driver.startMission(config: config)
            statusBanner = "Mission started."
            errorMessage = nil
            await refreshMissionResults(driver: driver)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func disableMission() async {
        guard let driver = selectedDS1923Driver else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await driver.stopMission()
            statusBanner = "Mission disabled."
            errorMessage = nil
            await refreshMissionResults(driver: driver)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func performForcedConversion() async {
        guard let driver = selectedDS1923Driver else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            realTimeReading = try await driver.forceConversion()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshClock(driver explicitDriver: DS1923Driver? = nil) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        do {
            deviceClock = try await driver.readClock()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func syncClock() async {
        guard let driver = selectedDS1923Driver else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await driver.syncClock(to: Date())
            deviceClock = try await driver.readClock()
            statusBanner = "Real-Time Clock synchronized with Mac system time."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func haltClock() async {
        guard let driver = selectedDS1923Driver else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await driver.haltClock()
            statusBanner = "Real-Time Clock halted (low-power battery preservation mode)."
            await refreshMissionResults(driver: driver)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMemoryRegion(driver explicitDriver: DS1923Driver? = nil) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            memoryPages = try await driver.readMemoryPages(range: selectedMemoryRegion.pageRange)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Passwords

    func refreshPasswordStatus(driver explicitDriver: DS1923Driver? = nil) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        do {
            passwordStatus = try await driver.readPasswordStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setSoftwarePasswords(readOnlyText: String, fullAccessText: String) {
        do {
            let ro = readOnlyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : try DS1923PasswordConfig.parsePassword(readOnlyText)
            let fa = fullAccessText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : try DS1923PasswordConfig.parsePassword(fullAccessText)
            passwordConfig = DS1923PasswordConfig(readOnlyPassword: ro, fullAccessPassword: fa)
            statusBanner = "Software passwords updated."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setDevicePasswords(readOnlyText: String, fullAccessText: String) async {
        guard let driver = selectedDS1923Driver else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let ro = try DS1923PasswordConfig.parsePassword(readOnlyText)
            let fa = try DS1923PasswordConfig.parsePassword(fullAccessText)
            try await driver.setDevicePasswords(readOnly: ro, fullAccess: fa)
            passwordConfig = DS1923PasswordConfig(readOnlyPassword: ro, fullAccessPassword: fa)
            await refreshPasswordStatus(driver: driver)
            statusBanner = "Device passwords updated."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setDevicePasswordProtection(enabled: Bool) async {
        guard let driver = selectedDS1923Driver else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await driver.setPasswordProtectionEnabled(enabled)
            await refreshPasswordStatus(driver: driver)
            statusBanner = enabled ? "Device passwords enabled." : "Device passwords disabled."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - CSV Export (NSSavePanel)

    enum ExportKind {
        case temperature
        case humidity
        case combined
    }

    func exportCSV(_ kind: ExportKind) {
        guard let data = missionData else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let suffix: String
        let csvContent: String

        switch kind {
        case .temperature:
            suffix = "temperature"
            csvContent = CSVExporter.exportTemperatureCSV(data: data, unit: temperatureUnit)
        case .humidity:
            suffix = "humidity"
            csvContent = CSVExporter.exportHumidityCSV(
                data: data,
                tempCompensated: tempCompensatedHumidity,
                limitSaturationDrift: limitSaturationDrift
            )
        case .combined:
            suffix = "combined"
            csvContent = CSVExporter.exportCombinedCSV(
                data: data,
                unit: temperatureUnit,
                tempCompensated: tempCompensatedHumidity,
                limitSaturationDrift: limitSaturationDrift
            )
        }

        panel.nameFieldStringValue = "\(data.rom.partName)_\(data.rom.hexString)_\(suffix).csv"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try csvContent.write(to: url, atomically: true, encoding: .utf8)
                statusBanner = "Exported \(url.lastPathComponent)"
            } catch {
                errorMessage = "Failed to save CSV: \(error.localizedDescription)"
            }
        }
    }

    private func restartPollingTimer() {
        pollingTask?.cancel()
        let intervalNs = UInt64(max(1.0, pollingIntervalSeconds) * 1_000_000_000)
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNs)
                if Task.isCancelled { break }
                await self?.pollDevices()
            }
        }
    }
}
