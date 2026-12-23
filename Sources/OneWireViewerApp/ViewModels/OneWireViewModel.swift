import AppKit
import Foundation
import OneWireCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class OneWireViewModel: ObservableObject {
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

    @Published var isSimulatorMode: Bool = false {
        didSet { Task { await reconnectTransport() } }
    }
    let isMinimalMode: Bool = true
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
                ensureValidSelectedTab()
                Task { await loadSelectedDeviceData() }
            }
        }
    }
    @Published var adapterStatusText: String = "DS9490 USB1 (Disconnected)"
    @Published var selectedMainTab: MainTab = .description

    @Published var studyPresets: [DS1923StudyPreset] = OneWireViewModel.loadPresets() {
        didSet { savePresets() }
    }
    @Published var lastExportFolderPath: String = UserDefaults.standard.string(forKey: OneWireViewModel.exportFolderKey) ?? "" {
        didSet { UserDefaults.standard.set(lastExportFolderPath, forKey: Self.exportFolderKey) }
    }
    @Published var lastParticipantID: String = UserDefaults.standard.string(forKey: OneWireViewModel.participantIDKey) ?? "" {
        didSet { UserDefaults.standard.set(lastParticipantID, forKey: Self.participantIDKey) }
    }
    @Published var lastPartNumber: Int = max(1, UserDefaults.standard.integer(forKey: OneWireViewModel.partNumberKey)) {
        didSet { UserDefaults.standard.set(lastPartNumber, forKey: Self.partNumberKey) }
    }

    // Device state
    @Published var missionData: DS1923MissionData?
    @Published var realTimeReading: DS1923RealTimeReading?
    @Published var liveTempHistory: [MissionChartPoint] = []
    @Published var liveHumidityHistory: [MissionChartPoint] = []
    @Published var deviceClock: Date?
    @Published var isClockRunning: Bool = true
    @Published var passwordConfig: DS1923PasswordConfig = .default
    @Published var passwordStatus: DS1923PasswordStatus?
    @Published var memoryPages: [(page: Int, bytes: [UInt8])] = []
    @Published var selectedMemoryBank: MemoryBank = .registerControl

    // Mission view controls (matching Windows Section C + DS1923.pdf 3-stage calibration)
    @Published var temperatureUnit: TemperatureUnit = .celsius
    @Published var factoryHumidityCalibration: Bool = true
    @Published var tempCompensatedHumidity: Bool = true
    @Published var saturationDriftCompensated: Bool = true
    @Published var limitSaturationDrift: Bool = true

    // UI state
    @Published private(set) var isBusy: Bool = false
    @Published private(set) var isDownloadingMission: Bool = false
    @Published private(set) var deviceClockSyncedAt: Date?
    private var busyDepth: Int = 0
    private var isRefreshingClock: Bool = false
    @Published var downloadProgress: Double = 0
    @Published var errorMessage: String?
    @Published var statusBanner: String?
    @Published var showInitializeMissionSheet: Bool = false
    @Published var showOverwriteMissionAlert: Bool = false
    @Published var showTurnaroundSheet: Bool = false

    var missionSummary: DS1923MissionSummary? {
        guard let data = missionData else { return nil }
        return DS1923MissionSummary(
            data: data,
            unit: temperatureUnit,
            factoryCalibrated: factoryHumidityCalibration,
            tempCompensated: tempCompensatedHumidity,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )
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

    private var transport: OneWireTransport
    private var pollingTask: Task<Void, Never>?

    init() {
        self.transport = DS2490USBTransport()
        if isMinimalMode {
            self.selectedMainTab = .mission
        }
        Task {
            await reconnectTransport()
        }
        restartPollingTimer()
    }

    func availableTabs(for rom: ROMAddress) -> [MainTab] {
        if rom.familyCode == 0x41 {
            if isMinimalMode {
                return [.mission]
            }
            return MainTab.allCases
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
        deviceClockSyncedAt = nil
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
        guard searchMode != .paused, !isBusy, !isRefreshingClock else { return }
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

    func refreshMissionResults(driver explicitDriver: DS1923Driver? = nil) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        await withBusy {
            isDownloadingMission = true
            defer { isDownloadingMission = false }
            downloadProgress = 0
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
                statusBanner = "Mission started & clock synchronized."
                errorMessage = nil
                await refreshMissionResults(driver: driver)
                await refreshClock(driver: driver)
            } catch {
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
                statusBanner = "Mission stopped and clock halted to preserve battery."
                errorMessage = nil
                await refreshMissionResults(driver: driver)
                await refreshClock(driver: driver)
            } catch {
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
                statusBanner = "Done polling."
                errorMessage = nil
            } catch {
                statusBanner = "Error reading device: \(error.localizedDescription)"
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

    func refreshClock(driver explicitDriver: DS1923Driver? = nil, silent: Bool = false) async {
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
                statusBanner = "Real-Time Clock synchronized with Mac system time."
                errorMessage = nil
            } catch {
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
                statusBanner = "Real-Time Clock halted (low-power battery preservation mode)."
                await refreshMissionResults(driver: driver)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func loadMemoryBank(driver explicitDriver: DS1923Driver? = nil) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        await withBusy {
            do {
                if let range = selectedMemoryBank.pageRange {
                    memoryPages = try await driver.readMemoryPages(range: range)
                } else {
                    let sp = try await driver.readScratchpad()
                    memoryPages = [(page: 0, bytes: sp)]
                }
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func commitUserMemoryPage(page: Int, bytes: [UInt8]) async {
        guard let driver = selectedDS1923Driver else { return }
        await withBusy {
            do {
                try await driver.writeUserMemoryPage(page: page, bytes: bytes)
                await loadMemoryBank(driver: driver)
                statusBanner = "Committed page \(page) to User Data Memory."
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Passwords

    func refreshPasswordStatus(driver explicitDriver: DS1923Driver? = nil) async {
        guard let driver = explicitDriver ?? selectedDS1923Driver else { return }
        await withBusy {
            do {
                passwordStatus = try await driver.readPasswordStatus()
            } catch {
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
        guard let driver = selectedDS1923Driver else { return }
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
                errorMessage = error.localizedDescription
            }
        }
    }

    func setDevicePasswordProtection(enabled: Bool) async {
        guard let driver = selectedDS1923Driver else { return }
        await withBusy {
            do {
                try await driver.setPasswordProtectionEnabled(enabled)
                await refreshPasswordStatus(driver: driver)
                statusBanner = enabled ? "Device passwords enabled." : "Device passwords disabled."
                errorMessage = nil
            } catch {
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
        includeCombined: Bool
    ) throws -> [URL] {
        guard let data = missionData else {
            throw OneWireError.invalidConfiguration("No mission data loaded to export.")
        }
        var targets: [(suffix: String, content: String)] = []
        if includeTemp {
            targets.append(("TEMP", CSVExporter.exportTemperatureCSV(data: data, unit: temperatureUnit)))
        }
        if includeHum {
            targets.append(("HUM", CSVExporter.exportHumidityCSV(
                data: data,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            )))
        }
        if includeCombined {
            targets.append(("COMBINED", CSVExporter.exportCombinedCSV(
                data: data,
                unit: temperatureUnit,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            )))
        }
        guard !targets.isEmpty else {
            throw OneWireError.invalidConfiguration("Select at least one CSV export format.")
        }

        var writtenURLs: [URL] = []
        for target in targets {
            let filename = CSVExporter.suggestedStudyFilename(
                participantID: participantID,
                partNumber: partNumber,
                suffix: target.suffix,
                data: data
            )
            let fileURL = folderURL.appendingPathComponent(filename)
            try target.content.write(to: fileURL, atomically: true, encoding: .utf8)
            let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard FileManager.default.fileExists(atPath: fileURL.path), fileSize > 0 else {
                throw OneWireError.invalidConfiguration("Disk verification failed for \(filename).")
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

            onStage("2/3 Saving and verifying CSV files on disk...")
            let urls = try exportCSVsToFolder(
                folderURL: folderURL,
                participantID: participantID,
                partNumber: partNumber,
                includeTemp: includeTemp,
                includeHum: includeHum,
                includeCombined: includeCombined
            )

            onStage("3/3 Syncing clock and starting new mission...")
            try await driver.startMission(config: newConfig)
            await refreshMissionResults(driver: driver)
            await refreshClock(driver: driver)
            lastExportFolderPath = folderURL.path
            lastParticipantID = participantID
            if let partNumber { lastPartNumber = partNumber }
            statusBanner = "Saved \(urls.count) CSV(s) & started new mission."
            errorMessage = nil
            return urls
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
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift
            )
        case .combined:
            suffix = "combined"
            csvContent = CSVExporter.exportCombinedCSV(
                data: data,
                unit: temperatureUnit,
                factoryCalibrated: factoryHumidityCalibration,
                tempCompensated: tempCompensatedHumidity,
                saturationDriftCompensated: saturationDriftCompensated,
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

    func checkForUpdates() async {
        await UpdateChecker.checkForUpdates(
            appName: "FAME Hygrochron",
            isClassic: false,
            fallbackVersion: "2.0.0"
        )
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
