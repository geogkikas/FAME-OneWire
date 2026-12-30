import AppKit
import Foundation
import Observation
import OneWireCore
import SwiftUI
import UniformTypeIdentifiers

@Observable
@MainActor
final class OneWireViewModel {
    enum MainTab: String, CaseIterable, Identifiable {
        case description = "Description"
        case realTimeTemperature = "Real-Time Temperature"
        case realTimeHumidity = "Real-Time Humidity"
        case clock = "Clock"
        case memory = "Memory"
        case file = "File"
        case password = "Password"
        case mission = "Mission"
        var id: String { rawValue }
    }

    enum MemoryBank: String, CaseIterable, Identifiable {
        case scratchpad = "Scratchpad with CRC and Password"
        case userData = "User Data Memory"
        case registerControl = "Register control"
        case dataLog = "Data log"
        var id: String { rawValue }

        var startAddressHex: String {
            switch self {
            case .scratchpad: return "N/A"
            case .userData: return "0x0000"
            case .registerControl: return "0x0200"
            case .dataLog: return "0x1000"
            }
        }

        var sizeBytes: Int {
            switch self {
            case .scratchpad: return 32
            case .userData: return 512
            case .registerControl: return 128
            case .dataLog: return 8192
            }
        }

        var isGeneralPurpose: Bool { self == .userData }
        var isNonVolatile: Bool { self != .scratchpad }
        var isReadOnly: Bool { self == .dataLog }
        var isReadWrite: Bool { self == .userData || self == .registerControl || self == .scratchpad }
        var isWriteOnce: Bool { false }

        var pageRange: ClosedRange<Int>? {
            switch self {
            case .scratchpad: return nil
            case .userData: return 0...15
            case .registerControl: return 16...19
            case .dataLog: return 128...143 // First 16 pages (512B preview) for snappy Memory tab display
            }
        }
    }

    private static let minimalModeKey = "OneWireViewer.isMinimalMode"
    private static let presetsKey = "OneWireViewer.studyPresets"
    private static let exportFolderKey = "OneWireViewer.lastExportFolderPath"
    private static let participantIDKey = "OneWireViewer.lastParticipantID"
    private static let partNumberKey = "OneWireViewer.lastPartNumber"
    private static let lastTurnaroundPresetKey = "OneWireViewer.lastTurnaroundPresetID"

    let sensorAliases = SensorAliasStore()

    #if DEBUG
    var isSimulatorMode: Bool = false {
        didSet { Task { await reconnectTransport() } }
    }
    var simulatedModel: ThermochronModel = .ds1923 {
        didSet {
            if isSimulatorMode {
                Task { await reconnectTransport() }
            }
        }
    }
    #else
    let isSimulatorMode: Bool = false
    #endif
    let isMinimalMode: Bool = true
    var searchMode: SearchMode = .normal {
        didSet { Task { await pollDevices() } }
    }
    var pollingIntervalSeconds: Double = 5.0

    var devices: [ROMAddress] = []
    var selectedROM: ROMAddress? {
        didSet {
            if selectedROM != oldValue {
                ensureValidSelectedTab()
                loadDeviceTask?.cancel()
                loadDeviceTask = Task { [weak self] in
                    await self?.loadSelectedDeviceData()
                }
            }
        }
    }
    var adapterStatusText: String = "DS9490 USB1 (Disconnected)"
    var selectedMainTab: MainTab = .description

    var studyPresets: [DS1923StudyPreset] = OneWireViewModel.loadPresets() {
        didSet { savePresets() }
    }
    var lastTurnaroundPresetID: UUID? = {
        guard let raw = UserDefaults.standard.string(forKey: OneWireViewModel.lastTurnaroundPresetKey) else { return nil }
        return UUID(uuidString: raw)
    }() {
        didSet {
            UserDefaults.standard.set(lastTurnaroundPresetID?.uuidString, forKey: Self.lastTurnaroundPresetKey)
        }
    }
    var lastExportFolderPath: String = UserDefaults.standard.string(forKey: OneWireViewModel.exportFolderKey) ?? "" {
        didSet { UserDefaults.standard.set(lastExportFolderPath, forKey: Self.exportFolderKey) }
    }
    var lastParticipantID: String = UserDefaults.standard.string(forKey: OneWireViewModel.participantIDKey) ?? "" {
        didSet { UserDefaults.standard.set(lastParticipantID, forKey: Self.participantIDKey) }
    }
    var lastPartNumber: Int = max(1, UserDefaults.standard.integer(forKey: OneWireViewModel.partNumberKey)) {
        didSet { UserDefaults.standard.set(lastPartNumber, forKey: Self.partNumberKey) }
    }

    // Device state
    var missionData: DS1923MissionData? {
        didSet { rebuildDerivedMissionCache() }
    }
    var realTimeReading: DS1923RealTimeReading?
    var liveTempHistory: [MissionChartPoint] = []
    var liveHumidityHistory: [MissionChartPoint] = []
    var deviceClock: Date?
    var isClockRunning: Bool = true
    var passwordConfig: DS1923PasswordConfig = .default
    var passwordStatus: DS1923PasswordStatus?
    var memoryPages: [(page: Int, bytes: [UInt8])] = []
    var selectedMemoryBank: MemoryBank = .registerControl

    // Mission view controls (matching Windows Section C + DS1923.pdf 3-stage calibration)
    var temperatureUnit: TemperatureUnit = .celsius {
        didSet { rebuildDerivedMissionCache() }
    }
    var factoryHumidityCalibration: Bool = true {
        didSet { rebuildDerivedMissionCache() }
    }
    var tempCompensatedHumidity: Bool = true {
        didSet { rebuildDerivedMissionCache() }
    }
    var saturationDriftCompensated: Bool = true {
        didSet { rebuildDerivedMissionCache() }
    }
    var limitSaturationDrift: Bool = true {
        didSet { rebuildDerivedMissionCache() }
    }

    // Cached derived mission analytics & chart series
    private(set) var missionSummary: DS1923MissionSummary?
    private(set) var cachedTempPoints: [MissionChartPoint] = []
    private(set) var cachedHumidityPoints: [MissionChartPoint] = []

    // UI state
    private(set) var isBusy: Bool = false
    private(set) var isDownloadingMission: Bool = false
    private(set) var deviceClockSyncedAt: Date?
    var isAdapterConnected: Bool = false
    @ObservationIgnored private var busyDepth: Int = 0
    @ObservationIgnored private var isRefreshingClock: Bool = false
    @ObservationIgnored private var statusDismissTask: Task<Void, Never>?
    var downloadProgress: Double = 0
    var errorMessage: String?
    var statusBanner: String?
    var showInspector: Bool = true
    var showLiveCheckPopover: Bool = false
    var showCalibrationPopover: Bool = false
    var showInitializeMissionSheet: Bool = false
    var showOverwriteMissionAlert: Bool = false
    var showTurnaroundSheet: Bool = false

    private func rebuildDerivedMissionCache() {
        guard let data = missionData else {
            missionSummary = nil
            cachedTempPoints = []
            cachedHumidityPoints = []
            return
        }
        missionSummary = DS1923MissionSummary(
            data: data,
            unit: temperatureUnit,
            factoryCalibrated: factoryHumidityCalibration,
            tempCompensated: tempCompensatedHumidity,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )
        cachedTempPoints = data.samples.compactMap { sample in
            guard let tC = sample.calibratedTemperatureC else { return nil }
            return MissionChartPoint(
                id: sample.index,
                date: sample.timestamp,
                value: temperatureUnit.convert(fromCelsius: tC)
            )
        }
        if data.status.deviceModel.supportsHumidity {
            let evals = data.evaluatedHumidityValues(
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            )
            cachedHumidityPoints = data.samples.enumerated().compactMap { idx, sample in
                guard let rh = evals[idx]?.value else { return nil }
                return MissionChartPoint(id: sample.index, date: sample.timestamp, value: rh)
            }
        } else {
            cachedHumidityPoints = []
        }
    }

    var batteryEstimate: DS1923BatteryEstimate? {
        guard let status = missionData?.status else { return nil }
        return DS1923BatteryEstimate(status: status)
    }

    var hasMissionSamples: Bool {
        (missionData?.samples.isEmpty == false) || ((missionData?.status.sampleCount ?? 0) > 0)
    }

    var isMissionActive: Bool {
        missionData?.status.isMissionActive == true
    }

    var canStartNewMission: Bool {
        !isBusy && selectedDS1923Driver != nil && !isMissionActive
    }

    var canStopMission: Bool {
        !isBusy && selectedDS1923Driver != nil && isMissionActive
    }

    var canDownloadAndRestart: Bool {
        !isBusy && selectedDS1923Driver != nil && (isMissionActive || hasMissionSamples)
    }

    var canExportMission: Bool {
        !isBusy && hasMissionSamples
    }

    var canSyncClock: Bool {
        !isBusy && selectedDS1923Driver != nil && !isMissionActive
    }

    var canHaltClock: Bool {
        !isBusy && selectedDS1923Driver != nil && isClockRunning && !isMissionActive
    }

    var supportsHumidity: Bool {
        missionData?.status.deviceModel.supportsHumidity ?? selectedDeviceModel.supportsHumidity
    }

    var selectedDeviceModel: ThermochronModel {
        if let model = missionData?.status.deviceModel {
            return model
        }
        guard let rom = selectedROM else { return .ds1923 }
        switch rom.familyCode {
        case 0x21: return ThermochronModel.fromDS1921ROM(rom)
        case 0x53: return .ds1925
        default: return .ds1923
        }
    }

    @ObservationIgnored private var transport: OneWireTransport
    @ObservationIgnored private var loadDeviceTask: Task<Void, Never>?

    func displayName(for rom: ROMAddress) -> String {
        if let custom = sensorAliases.alias(for: rom.hexString) {
            return custom
        }
        if let data = missionData, data.rom == rom {
            return data.status.deviceModel.displayName
        }
        return sensorAliases.displayName(for: rom)
    }

    func alias(for rom: ROMAddress) -> String? {
        sensorAliases.alias(for: rom.hexString)
    }

    func setAlias(_ alias: String?, for rom: ROMAddress) {
        sensorAliases.setAlias(alias, for: rom.hexString)
    }

    func showStatus(_ message: String, autoDismissAfter seconds: Double = 3.5) {
        statusDismissTask?.cancel()
        statusBanner = message
        statusDismissTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0.5, seconds)))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }

    var availableUpdate: AvailableUpdate?
    var isUpdating: Bool = false
    var updateStatusText: String?

    init() {
        self.transport = DS2490USBTransport()
        if isMinimalMode {
            self.selectedMainTab = .mission
        }
    }

    func runLifecycle() async {
        await reconnectTransport()
        async let updateCheck: Void = checkForUpdatesSilently()
        while !Task.isCancelled {
            let interval = max(1.0, pollingIntervalSeconds)
            do {
                try await Task.sleep(for: .seconds(interval))
            } catch {
                break
            }
            if Task.isCancelled { break }
            await pollDevices()
        }
        await updateCheck
    }

    func availableTabs(for rom: ROMAddress) -> [MainTab] {
        if rom.familyCode == 0x41 || rom.familyCode == 0x21 || rom.familyCode == 0x53 {
            if isMinimalMode {
                return [.mission]
            }
            return rom.familyCode == 0x21 ? [.mission, .clock, .memory, .description] : MainTab.allCases
        }
        return [.description]
    }

    func ensureValidSelectedTab() {
        if let rom = selectedROM {
            let valid = availableTabs(for: rom)
            if !valid.contains(selectedMainTab) {
                selectedMainTab = valid.first ?? .mission
            }
        } else if isMinimalMode {
            selectedMainTab = .mission
        }
    }

    var isDS1921: Bool {
        selectedROM?.familyCode == 0x21
    }

    var isDS1925: Bool {
        selectedROM?.familyCode == 0x53
    }

    var supportsPasswords: Bool {
        selectedDS1923Driver?.supportsPasswords ?? false
    }

    var selectedDS1923OnlyDriver: DS1923Driver? {
        selectedDS1923Driver as? DS1923Driver
    }

    var selectedDS1923Driver: (any ThermochronDriver)? {
        guard let rom = selectedROM else { return nil }
        switch rom.familyCode {
        case 0x41:
            return DS1923Driver(transport: transport, rom: rom, passwords: passwordConfig)
        case 0x21:
            return DS1921Driver(transport: transport, rom: rom)
        case 0x53:
            return DS1925Driver(transport: transport, rom: rom, passwords: passwordConfig)
        default:
            return nil
        }
    }

    func reconnectTransport() async {
        await transport.close()
        #if DEBUG
        transport = isSimulatorMode ? SimulatedThermochronTransport(model: simulatedModel) : DS2490USBTransport()
        #else
        transport = DS2490USBTransport()
        #endif
        missionData = nil
        realTimeReading = nil
        deviceClock = nil
        deviceClockSyncedAt = nil
        memoryPages = []
        selectedROM = nil
        devices = []

        do {
            try await transport.open()
            isAdapterConnected = true
            adapterStatusText = transport.adapterLabel
            errorMessage = nil
            await pollDevices()
        } catch {
            if error is CancellationError { return }
            isAdapterConnected = false
            adapterStatusText = isSimulatorMode ? "Simulator Error" : "DS9490R# Not Connected"
            errorMessage = isSimulatorMode ? error.localizedDescription : nil
        }
    }

    func pollDevices() async {
        guard searchMode != .paused, !isBusy, !isRefreshingClock else { return }
        if !transport.isConnected {
            do {
                try await transport.open()
                isAdapterConnected = true
                adapterStatusText = transport.adapterLabel
                errorMessage = nil
            } catch {
                isAdapterConnected = false
                devices = []
                selectedROM = nil
                adapterStatusText = isSimulatorMode ? "Simulator Error" : "DS9490R# Not Connected"
                return
            }
        }

        do {
            let found = try await transport.searchDevices(alarmingOnly: searchMode == .alarming)
            isAdapterConnected = true
            errorMessage = nil
            devices = found
            let currentIsSupported = selectedROM.map { $0.familyCode == 0x41 || $0.familyCode == 0x21 || $0.familyCode == 0x53 } ?? false
            let preferredLogger = found.first(where: { $0.familyCode == 0x41 || $0.familyCode == 0x21 || $0.familyCode == 0x53 })
            let currentMissing = selectedROM.map { !found.contains($0) } ?? true
            if currentMissing || (!currentIsSupported && preferredLogger != nil) {
                selectedROM = preferredLogger ?? found.first
            }
        } catch {
            await transport.close()
            isAdapterConnected = false
            devices = []
            selectedROM = nil
            missionData = nil
            realTimeReading = nil
            deviceClock = nil
            deviceClockSyncedAt = nil
            memoryPages = []
            adapterStatusText = isSimulatorMode ? "Simulator Error" : "DS9490R# Not Connected"
            errorMessage = isSimulatorMode ? error.localizedDescription : nil
        }
    }

    func withBusy<T>(_ body: () async throws -> T) async rethrows -> T {
        busyDepth += 1
        isBusy = true
        defer {
            busyDepth -= 1
            isBusy = busyDepth > 0
        }
        return try await body()
    }

    func loadSelectedDeviceData() async {
        guard !isBusy, let driver = selectedDS1923Driver else {
            if selectedDS1923Driver == nil {
                missionData = nil
                realTimeReading = nil
                liveTempHistory = []
                liveHumidityHistory = []
                deviceClock = nil
                deviceClockSyncedAt = nil
                isClockRunning = true
                passwordStatus = nil
                memoryPages = []
            }
            return
        }
        await withBusy {
            await refreshMissionResults(driver: driver)
            await refreshClock(driver: driver)
            await refreshPasswordStatus(driver: driver)
            await loadMemoryBank(driver: driver)
        }
    }

    func refreshMissionResults(driver explicitDriver: (any ThermochronDriver)? = nil, silent: Bool = false) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        await withBusy {
            if !silent {
                isDownloadingMission = true
                downloadProgress = 0
            }
            defer {
                if !silent {
                    isDownloadingMission = false
                }
            }
            do {
                let data = try await driver.readMissionData { [weak self] prog in
                    guard !silent else { return }
                    Task { @MainActor in self?.downloadProgress = prog }
                }
                missionData = data
                errorMessage = nil
                if !silent {
                    showStatus("Loaded \(data.samples.count) samples from \(data.rom.hexString)")
                }
            } catch {
                if error is CancellationError { return }
                if !silent {
                    errorMessage = error.localizedDescription
                }
            }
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
        await withBusy {
            do {
                try await driver.startMission(config: config)
                showStatus("Mission started & clock synchronized.")
                errorMessage = nil
                await refreshMissionResults(driver: driver)
                await refreshClock(driver: driver)
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func disableMission() async {
        guard let driver = selectedDS1923Driver else { return }
        await withBusy {
            do {
                try await driver.stopMission()
                // Battery protection: an idle iButton should not keep its RTC oscillator running.
                try await driver.haltClock()
                showStatus("Mission stopped and clock halted to preserve battery.")
                errorMessage = nil
                await refreshMissionResults(driver: driver)
                await refreshClock(driver: driver)
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func performForcedConversion() async {
        guard let driver = selectedDS1923Driver else { return }
        await withBusy {
            do {
                let reading = try await driver.forceConversion()
                realTimeReading = reading
                let nextID = (liveTempHistory.last?.id ?? -1) + 1
                liveTempHistory.append(MissionChartPoint(id: nextID, date: reading.timestamp, value: reading.temperatureC))
                liveHumidityHistory.append(MissionChartPoint(id: nextID, date: reading.timestamp, value: reading.humidityPercent))
                if liveTempHistory.count > 500 {
                    liveTempHistory.removeFirst(liveTempHistory.count - 500)
                }
                if liveHumidityHistory.count > 500 {
                    liveHumidityHistory.removeFirst(liveHumidityHistory.count - 500)
                }
                showStatus("Live reading updated.")
                errorMessage = nil
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func pollRealTimeTemperature() async {
        statusBanner = "Polling Temperature..."
        await performForcedConversion()
    }

    func pollRealTimeHumidity() async {
        statusBanner = "Polling Humidity..."
        await performForcedConversion()
    }

    func displayedDeviceClock(at now: Date) -> Date? {
        guard let clock = deviceClock else { return nil }
        guard isClockRunning, let anchor = deviceClockSyncedAt else { return clock }
        return clock.addingTimeInterval(max(0, now.timeIntervalSince(anchor)))
    }

    func refreshClock(driver explicitDriver: (any ThermochronDriver)? = nil, silent: Bool = false) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        if silent {
            guard !isBusy, !isRefreshingClock else { return }
            isRefreshingClock = true
            defer { isRefreshingClock = false }
            do {
                let state = try await driver.readClockState()
                deviceClock = state.date
                deviceClockSyncedAt = Date()
                isClockRunning = state.isRunning
            } catch {
                // Ignore transient background clock poll errors to avoid banner spam
            }
            return
        }
        await withBusy {
            do {
                let state = try await driver.readClockState()
                deviceClock = state.date
                deviceClockSyncedAt = Date()
                isClockRunning = state.isRunning
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func syncClock() async {
        guard let driver = selectedDS1923Driver else { return }
        await withBusy {
            do {
                try await driver.syncClock(to: Date())
                let state = try await driver.readClockState()
                deviceClock = state.date
                deviceClockSyncedAt = Date()
                isClockRunning = state.isRunning
                showStatus("Real-Time Clock synchronized with Mac system time.")
                errorMessage = nil
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func haltClock() async {
        guard let driver = selectedDS1923Driver else { return }
        await withBusy {
            do {
                try await driver.haltClock()
                deviceClockSyncedAt = Date()
                isClockRunning = false
                showStatus("Real-Time Clock halted (low-power battery preservation mode).")
                await refreshMissionResults(driver: driver)
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func loadMemoryBank(driver explicitDriver: (any ThermochronDriver)? = nil) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        await withBusy {
            do {
                if let range = selectedMemoryBank.pageRange {
                    memoryPages = try await driver.readMemoryPages(range: range)
                } else if let ds1923 = driver as? DS1923Driver {
                    let sp = try await ds1923.readScratchpad()
                    memoryPages = [(page: 0, bytes: sp)]
                } else {
                    memoryPages = []
                }
                errorMessage = nil
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func commitUserMemoryPage(page: Int, bytes: [UInt8]) async {
        guard let driver = selectedDS1923OnlyDriver else { return }
        await withBusy {
            do {
                try await driver.writeUserMemoryPage(page: page, bytes: bytes)
                await loadMemoryBank(driver: driver)
                statusBanner = "Committed page \(page) to User Data Memory."
                errorMessage = nil
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Passwords

    func refreshPasswordStatus(driver explicitDriver: (any ThermochronDriver)? = nil) async {
        guard let driver = (explicitDriver ?? selectedDS1923Driver) as? DS1923Driver else {
            passwordStatus = nil
            return
        }
        await withBusy {
            do {
                passwordStatus = try await driver.readPasswordStatus()
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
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
        guard let driver = selectedDS1923OnlyDriver else { return }
        await withBusy {
            do {
                let ro = try DS1923PasswordConfig.parsePassword(readOnlyText)
                let fa = try DS1923PasswordConfig.parsePassword(fullAccessText)
                try await driver.setDevicePasswords(readOnly: ro, fullAccess: fa)
                passwordConfig = DS1923PasswordConfig(readOnlyPassword: ro, fullAccessPassword: fa)
                await refreshPasswordStatus(driver: driver)
                statusBanner = "Device passwords updated."
                errorMessage = nil
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func setDevicePasswordProtection(enabled: Bool) async {
        guard let driver = selectedDS1923OnlyDriver else { return }
        await withBusy {
            do {
                try await driver.setPasswordProtectionEnabled(enabled)
                await refreshPasswordStatus(driver: driver)
                statusBanner = enabled ? "Device passwords enabled." : "Device passwords disabled."
                errorMessage = nil
            } catch {
                if error is CancellationError { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    func savePreset(name: String, config: DS1923MissionConfig) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        studyPresets.append(DS1923StudyPreset(name: trimmed, config: config))
    }

    func deletePreset(id: UUID) {
        studyPresets.removeAll { $0.id == id }
    }

    private static func loadPresets() -> [DS1923StudyPreset] {
        guard let data = UserDefaults.standard.data(forKey: presetsKey),
              let decoded = try? JSONDecoder().decode([DS1923StudyPreset].self, from: data),
              !decoded.isEmpty else {
            return DS1923StudyPreset.builtInDefaults
        }
        return decoded
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(studyPresets) {
            UserDefaults.standard.set(data, forKey: Self.presetsKey)
        }
    }

    func exportCSVsToFolder(
        folderURL: URL,
        participantID: String,
        partNumber: Int?,
        includeTemp: Bool,
        includeHum: Bool,
        includeCombined: Bool,
        includeTemplateXLSX: Bool = false
    ) throws -> [URL] {
        guard let data = missionData else {
            throw OneWireError.invalidConfiguration("No mission data loaded to export.")
        }
        var targets: [(filename: String, data: Data)] = []
        if includeTemp {
            let content = CSVExporter.exportTemperatureCSV(data: data, unit: temperatureUnit)
            let name = CSVExporter.suggestedStudyFilename(participantID: participantID, partNumber: partNumber, suffix: "TEMP", data: data)
            targets.append((name, Data(content.utf8)))
        }
        if includeHum {
            let content = CSVExporter.exportHumidityCSV(
                data: data,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            )
            let name = CSVExporter.suggestedStudyFilename(participantID: participantID, partNumber: partNumber, suffix: "HUM", data: data)
            targets.append((name, Data(content.utf8)))
        }
        if includeCombined {
            let content = CSVExporter.exportCombinedCSV(
                data: data,
                unit: temperatureUnit,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            )
            let name = CSVExporter.suggestedStudyFilename(participantID: participantID, partNumber: partNumber, suffix: "COMBINED", data: data)
            targets.append((name, Data(content.utf8)))
        }
        if includeTemplateXLSX {
            let xlsxData = XLSXTemplateExporter.exportTemplateWorkbook(
                data: data,
                unit: temperatureUnit,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            )
            let name = XLSXTemplateExporter.suggestedTemplateFilename(participantID: participantID, partNumber: partNumber, data: data)
            targets.append((name, xlsxData))
        }
        guard !targets.isEmpty else {
            throw OneWireError.invalidConfiguration("Select at least one export format.")
        }

        var writtenURLs: [URL] = []
        for target in targets {
            let fileURL = folderURL.appendingPathComponent(target.filename)
            try target.data.write(to: fileURL, options: .atomic)
            let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard FileManager.default.fileExists(atPath: fileURL.path), fileSize > 0 else {
                throw OneWireError.invalidConfiguration("Disk verification failed for \(target.filename).")
            }
            writtenURLs.append(fileURL)
        }
        return writtenURLs
    }

    func downloadAndRestartMission(
        folderURL: URL,
        participantID: String,
        partNumber: Int?,
        includeTemp: Bool,
        includeHum: Bool,
        includeCombined: Bool,
        includeTemplateXLSX: Bool = false,
        newConfig: DS1923MissionConfig,
        onStage: @MainActor (String) -> Void
    ) async throws -> [URL] {
        guard let driver = selectedDS1923Driver else {
            throw OneWireError.invalidConfiguration("No DS1923 device selected.")
        }
        return try await withBusy {
            onStage("1/3 Downloading mission data from DS1923...")
            downloadProgress = 0
            let downloaded = try await driver.readMissionData { [weak self] prog in
                Task { @MainActor in self?.downloadProgress = prog }
            }
            missionData = downloaded

            onStage("2/3 Saving and verifying export files on disk...")
            let urls = try exportCSVsToFolder(
                folderURL: folderURL,
                participantID: participantID,
                partNumber: partNumber,
                includeTemp: includeTemp,
                includeHum: includeHum,
                includeCombined: includeCombined,
                includeTemplateXLSX: includeTemplateXLSX
            )

            onStage("3/3 Syncing clock and starting new mission...")
            try await driver.startMission(config: newConfig)
            await refreshMissionResults(driver: driver)
            await refreshClock(driver: driver)
            lastExportFolderPath = folderURL.path
            lastParticipantID = participantID
            if let partNumber { lastPartNumber = partNumber }
            showStatus("Saved \(urls.count) file(s) & started new mission.")
            errorMessage = nil
            return urls
        }
    }

    // MARK: - CSV & Template Export (NSSavePanel)

    enum ExportKind {
        case temperature
        case humidity
        case combined
        case templateXLSX
    }

    func exportCSV(_ kind: ExportKind) {
        guard let data = missionData else { return }
        let panel = NSSavePanel()
        let suffix: String
        let exportData: Data

        switch kind {
        case .temperature:
            panel.allowedContentTypes = [.commaSeparatedText]
            suffix = "temperature"
            exportData = Data(CSVExporter.exportTemperatureCSV(data: data, unit: temperatureUnit).utf8)
            panel.nameFieldStringValue = "\(data.status.deviceModel.displayName)_\(data.rom.hexString)_\(suffix).csv"
        case .humidity:
            panel.allowedContentTypes = [.commaSeparatedText]
            suffix = "humidity"
            exportData = Data(CSVExporter.exportHumidityCSV(
                data: data,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            ).utf8)
            panel.nameFieldStringValue = "\(data.status.deviceModel.displayName)_\(data.rom.hexString)_\(suffix).csv"
        case .combined:
            panel.allowedContentTypes = [.commaSeparatedText]
            suffix = "combined"
            exportData = Data(CSVExporter.exportCombinedCSV(
                data: data,
                unit: temperatureUnit,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            ).utf8)
            panel.nameFieldStringValue = "\(data.status.deviceModel.displayName)_\(data.rom.hexString)_\(suffix).csv"
        case .templateXLSX:
            panel.allowedContentTypes = [UTType(filenameExtension: "xlsx") ?? .data]
            exportData = XLSXTemplateExporter.exportTemplateWorkbook(
                data: data,
                unit: temperatureUnit,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            )
            panel.nameFieldStringValue = "\(data.status.deviceModel.displayName)_\(data.rom.hexString)_template.xlsx"
        }

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try exportData.write(to: url, options: .atomic)
                showStatus("Exported \(url.lastPathComponent)")
            } catch {
                errorMessage = "Failed to save file: \(error.localizedDescription)"
            }
        }
    }

    func checkForUpdates() async {
        await UpdateChecker.checkForUpdates(
            appName: "FAME OneWire",
            isClassic: false,
            fallbackVersion: "2.0.0"
        )
    }

    func runDiagnostics(
        mode: DiagnosticMode,
        shouldSkipWait: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (DiagnosticCheck) -> Void,
        onCountdown: @escaping @Sendable (Int) -> Void
    ) async -> DiagnosticReport? {
        guard let driver = selectedDS1923Driver else { return nil }
        return await withBusy {
            let appVer = UpdateChecker.currentBundleVersion == "dev" ? "dev" : UpdateChecker.currentBundleVersion
            let report = await HardwareDiagnosticRunner.run(
                driver: driver,
                transportName: isSimulatorMode ? "Simulator" : "libusb (DS9490R#)",
                appVersion: appVer,
                mode: mode,
                shouldSkipWait: shouldSkipWait,
                onProgress: onProgress,
                onCountdown: onCountdown
            )
            if mode == .activeFull {
                await refreshMissionResults(driver: driver)
                await refreshClock(driver: driver)
            }
            return report
        }
    }

    #if DEBUG
    func loadDiagnosticDump(from url: URL) async {
        do {
            let json = try String(contentsOf: url, encoding: .utf8)
            let report = try DiagnosticReport.fromJSON(json)
            let replay = try SimulatedThermochronTransport.fromDiagnosticReport(report)
            await transport.close()
            transport = replay
            try await transport.open()
            isAdapterConnected = true
            adapterStatusText = replay.adapterLabel
            devices = [replay.adapterIDROM, replay.deviceROM]
            selectedROM = replay.deviceROM
            showStatus("Loaded diagnostic dump: \(report.detectedModel) (\(report.os))")
            errorMessage = nil
        } catch {
            errorMessage = "Failed to load diagnostic dump: \(error.localizedDescription)"
        }
    }
    #endif

    func checkForUpdatesSilently() async {
        guard UpdateChecker.currentBundleVersion != "dev" else { return }
        if let update = try? await UpdateChecker.fetchLatestUpdate(isClassic: false, fallbackVersion: "2.0.0") {
            availableUpdate = update
        }
    }

    func installAvailableUpdate() async {
        guard let update = availableUpdate, !isUpdating else { return }
        isUpdating = true
        updateStatusText = "Starting update…"
        do {
            try await UpdateChecker.downloadAndInstall(update) { [weak self] msg in
                self?.updateStatusText = msg
            }
        } catch {
            if error is CancellationError { return }
            errorMessage = "Update failed: \(error.localizedDescription)"
            isUpdating = false
            updateStatusText = nil
        }
    }
}
