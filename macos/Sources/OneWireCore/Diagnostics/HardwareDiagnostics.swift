import Foundation

public enum DiagnosticMode: String, Codable, Sendable {
    case readOnly
    case activeFull
}

public enum DiagnosticCheckStatus: String, Codable, Sendable {
    case pass
    case warn
    case fail
    case skipped
}

public struct DiagnosticCheck: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let status: DiagnosticCheckStatus
    public let durationMs: Int
    public let detail: String
    public let rawHex: String?

    public init(
        id: String,
        title: String,
        status: DiagnosticCheckStatus,
        durationMs: Int,
        detail: String,
        rawHex: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.durationMs = durationMs
        self.detail = detail
        self.rawHex = rawHex
    }
}

public struct DiagnosticSnapshot: Codable, Sendable, Equatable {
    public let rawPages: [String: String]
    public let decodedModel: String
    public let modelEvidence: String
    public let isMissionActive: Bool
    public let isOscillatorEnabled: Bool
    public let isMemoryCleared: Bool
    public let isWaitingForTempAlarm: Bool
    public let sampleRateSeconds: Int
    public let sampleCount: Int
    public let totalDeviceSamples: Int
    public let clockDateUtc: String?
    public let driftSeconds: Int?
    public let calibrationSummary: String?
    public let samplePreview: [String]

    public init(
        rawPages: [String: String],
        decodedModel: String,
        modelEvidence: String,
        isMissionActive: Bool,
        isOscillatorEnabled: Bool,
        isMemoryCleared: Bool,
        isWaitingForTempAlarm: Bool,
        sampleRateSeconds: Int,
        sampleCount: Int,
        totalDeviceSamples: Int,
        clockDateUtc: String?,
        driftSeconds: Int?,
        calibrationSummary: String?,
        samplePreview: [String]
    ) {
        self.rawPages = rawPages
        self.decodedModel = decodedModel
        self.modelEvidence = modelEvidence
        self.isMissionActive = isMissionActive
        self.isOscillatorEnabled = isOscillatorEnabled
        self.isMemoryCleared = isMemoryCleared
        self.isWaitingForTempAlarm = isWaitingForTempAlarm
        self.sampleRateSeconds = sampleRateSeconds
        self.sampleCount = sampleCount
        self.totalDeviceSamples = totalDeviceSamples
        self.clockDateUtc = clockDateUtc
        self.driftSeconds = driftSeconds
        self.calibrationSummary = calibrationSummary
        self.samplePreview = samplePreview
    }
}

public struct DiagnosticReport: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let timestampUtc: String
    public let appVersion: String
    public let os: String
    public let transport: String
    public let mode: DiagnosticMode
    public let romHex: String
    public let romWireBytesHex: String
    public let familyCodeHex: String
    public let detectedModel: String
    public let modelEvidence: String
    public let preSnapshot: DiagnosticSnapshot?
    public let postSnapshot: DiagnosticSnapshot?
    public let checks: [DiagnosticCheck]

    public init(
        schemaVersion: Int = 1,
        timestampUtc: String,
        appVersion: String,
        os: String = "macOS",
        transport: String,
        mode: DiagnosticMode,
        romHex: String,
        romWireBytesHex: String,
        familyCodeHex: String,
        detectedModel: String,
        modelEvidence: String,
        preSnapshot: DiagnosticSnapshot?,
        postSnapshot: DiagnosticSnapshot?,
        checks: [DiagnosticCheck]
    ) {
        self.schemaVersion = schemaVersion
        self.timestampUtc = timestampUtc
        self.appVersion = appVersion
        self.os = os
        self.transport = transport
        self.mode = mode
        self.romHex = romHex
        self.romWireBytesHex = romWireBytesHex
        self.familyCodeHex = familyCodeHex
        self.detectedModel = detectedModel
        self.modelEvidence = modelEvidence
        self.preSnapshot = preSnapshot
        self.postSnapshot = postSnapshot
        self.checks = checks
    }

    public func toPrettyJSON() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }

    public static func fromJSON(_ json: String) throws -> DiagnosticReport {
        let decoder = JSONDecoder()
        return try decoder.decode(DiagnosticReport.self, from: Data(json.utf8))
    }

    public func summaryText() -> String {
        var lines: [String] = [
            "FAME OneWire Diagnostic Report (v\(schemaVersion))",
            "OS: \(os) | App: \(appVersion) | Transport: \(transport)",
            "Mode: \(mode.rawValue) | Timestamp: \(timestampUtc)",
            "Device: \(detectedModel) | ROM: \(romHex) | Family: \(familyCodeHex) | Evidence: \(modelEvidence)",
            ""
        ]
        for c in checks {
            let tag: String
            switch c.status {
            case .pass: tag = "[PASS]"
            case .warn: tag = "[WARN]"
            case .fail: tag = "[FAIL]"
            case .skipped: tag = "[SKIP]"
            }
            lines.append("\(tag) \(c.title) (\(c.durationMs) ms) — \(c.detail)")
        }
        return lines.joined(separator: "\n")
    }
}

public enum HardwareDiagnosticRunner {
    private static func isoNow(_ date: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }

    private static func elapsedMs(since start: Date) -> Int {
        max(0, Int((Date().timeIntervalSince(start) * 1000.0).rounded()))
    }

    private static func captureSnapshot(
        driver: any ThermochronDriver,
        emit: (DiagnosticCheck) -> Void
    ) async -> (snapshot: DiagnosticSnapshot, model: ThermochronModel, evidence: String) {
        let rom = driver.rom
        let family = rom.familyCode

        // 1. ROM Identity
        let tRom = Date()
        let crcValid = rom.wireBytes.count == 8 && OneWireCRC.crc8(Array(rom.wireBytes.prefix(7))) == rom.wireBytes[7]
        let familyHex = String(format: "0x%02X", family)
        let supportedFamily = (family == 0x41 || family == 0x21 || family == 0x53)
        emit(DiagnosticCheck(
            id: "rom_identity",
            title: "ROM & Bus Discovery",
            status: (crcValid && supportedFamily) ? .pass : .fail,
            durationMs: elapsedMs(since: tRom),
            detail: "Family \(familyHex), CRC-8 \(crcValid ? "valid" : "INVALID"), ROM \(rom.hexString)",
            rawHex: hex(Array(rom.wireBytes))
        ))

        // 2. Raw Pages Capture
        let tPages = Date()
        var rawPages: [String: String] = [:]
        var pageErrors: [String] = []
        let pageRanges: [ClosedRange<Int>]
        switch family {
        case 0x41:
            pageRanges = [16...18, 128...135, 256...263]
        case 0x21:
            pageRanges = [16...16, 128...135]
        case 0x53:
            pageRanges = [16...18, 128...135]
        default:
            pageRanges = [16...16]
        }

        for range in pageRanges {
            for p in range {
                do {
                    let result = try await driver.readMemoryPages(range: p...p)
                    if let first = result.first {
                        rawPages[String(p)] = hex(first.bytes)
                    }
                } catch {
                    pageErrors.append("p\(p): \(error.localizedDescription)")
                }
            }
        }
        let pageStatus: DiagnosticCheckStatus = pageErrors.isEmpty ? .pass : (rawPages.isEmpty ? .fail : .warn)
        emit(DiagnosticCheck(
            id: "raw_pages",
            title: "Raw Memory Page Dump",
            status: pageStatus,
            durationMs: elapsedMs(since: tPages),
            detail: pageErrors.isEmpty
                ? "Read \(rawPages.count) page(s) cleanly with CRC-16 verification."
                : "Read \(rawPages.count) page(s), \(pageErrors.count) error(s): \(pageErrors.prefix(3).joined(separator: "; "))"
        ))

        // 3. Status & Model Identification
        let tStatus = Date()
        var model: ThermochronModel = {
            switch family {
            case 0x21: return ThermochronModel.fromDS1921ROM(rom)
            case 0x53: return .ds1925
            default: return .ds1923
            }
        }()
        var evidence = "family=\(familyHex)"
        var statusObj: DS1923Status?
        do {
            let st = try await driver.readStatus()
            statusObj = st
            model = st.deviceModel
            if family == 0x41, let p17Hex = rawPages["17"], p17Hex.count >= 14 {
                let start = p17Hex.index(p17Hex.startIndex, offsetBy: 12)
                let end = p17Hex.index(start, offsetBy: 2)
                evidence = "reg_0x0226=0x\(p17Hex[start..<end])"
            } else if family == 0x21 {
                let code = (UInt16(rom.wireBytes[6]) << 4) | (UInt16(rom.wireBytes[5]) >> 4)
                evidence = String(format: "DS1921_rom_code=0x%03X", code)
            } else if family == 0x53 {
                evidence = "family=0x53 (DS1925)"
            }

            var flags: [String] = []
            flags.append("MIP=\(st.isMissionActive ? 1 : 0)")
            flags.append("EOSC=\(st.isOscillatorEnabled ? 1 : 0)")
            flags.append("MEMCLR=\(st.isMemoryCleared ? 1 : 0)")
            flags.append("WFTA=\(st.isWaitingForTemperatureAlarm ? 1 : 0)")
            var borWarning = false
            if (family == 0x41 || family == 0x53), let p16Hex = rawPages["16"], p16Hex.count >= 42 {
                let start = p16Hex.index(p16Hex.startIndex, offsetBy: 40)
                let end = p16Hex.index(start, offsetBy: 2)
                if let alarmByte = UInt8(p16Hex[start..<end], radix: 16), (alarmByte & 0x80) != 0 {
                    borWarning = true
                    flags.append("BOR=1!")
                }
            }
            emit(DiagnosticCheck(
                id: "status_and_model",
                title: "Status & Model Identification",
                status: borWarning ? .warn : .pass,
                durationMs: elapsedMs(since: tStatus),
                detail: "\(model.displayName) (\(evidence)) | \(flags.joined(separator: " ")) | Samples \(st.sampleCount) / Rate \(st.sampleRateSeconds)s"
            ))
        } catch {
            emit(DiagnosticCheck(
                id: "status_and_model",
                title: "Status & Model Identification",
                status: .fail,
                durationMs: elapsedMs(since: tStatus),
                detail: error.localizedDescription
            ))
        }

        // 4. Clock State
        let tClock = Date()
        var clockIso: String?
        var driftSec: Int?
        do {
            let (dt, running) = try await driver.readClockState()
            clockIso = isoNow(dt)
            let d = Int(dt.timeIntervalSince(Date()).rounded())
            driftSec = d
            emit(DiagnosticCheck(
                id: "clock_state",
                title: "Real-Time Clock State",
                status: (running && abs(d) > 60) ? .warn : .pass,
                durationMs: elapsedMs(since: tClock),
                detail: running ? "Running (drift \(d >= 0 ? "+\(d)" : "\(d)")s)" : "Halted (Low-Power Mode)"
            ))
        } catch {
            emit(DiagnosticCheck(
                id: "clock_state",
                title: "Real-Time Clock State",
                status: .fail,
                durationMs: elapsedMs(since: tClock),
                detail: error.localizedDescription
            ))
        }

        // 5. Calibration & Data Sanity
        let tCal = Date()
        var calSummary: String?
        var preview: [String] = []
        do {
            let cal = try await driver.readCalibration(model: model)
            calSummary = String(format: "coeffA=%.6f coeffB=%.6f coeffC=%.6f", cal.coeffA, cal.coeffB, cal.coeffC)
            let mission = try await driver.readMissionData(progress: nil)
            let temps = mission.samples.compactMap(\.calibratedTemperatureC)
            let rhs = model.supportsHumidity ? mission.samples.compactMap(\.rawHumidityPercent) : []
            let badTemp = temps.contains { $0 < -45.0 || $0 > 145.0 || $0.isNaN }
            let badRh = rhs.contains { $0 < -5.0 || $0 > 110.0 || $0.isNaN }

            let head = mission.samples.prefix(5)
            let tail = mission.samples.count > 5 ? mission.samples.suffix(5) : []
            for s in head + tail {
                let tStr = s.calibratedTemperatureC.map { String(format: "%.2f°C", $0) } ?? "nil"
                let hStr = model.supportsHumidity ? (s.rawHumidityPercent.map { String(format: " %.1f%%", $0) } ?? " nil") : ""
                preview.append("#\(s.index) \(isoNow(s.timestamp)) \(tStr)\(hStr)")
            }

            let detail: String
            if mission.samples.isEmpty {
                detail = "No stored samples (calibration loaded)."
            } else {
                let tMin = temps.min() ?? 0
                let tMax = temps.max() ?? 0
                detail = String(format: "%d sample(s) decoded | Temp [%.2f, %.2f]°C%@", mission.samples.count, tMin, tMax, badTemp || badRh ? " — OUT OF RANGE!" : "")
            }
            emit(DiagnosticCheck(
                id: "calibration_and_data",
                title: "Calibration & Sample Sanity",
                status: (badTemp || badRh) ? .warn : .pass,
                durationMs: elapsedMs(since: tCal),
                detail: detail
            ))
        } catch {
            emit(DiagnosticCheck(
                id: "calibration_and_data",
                title: "Calibration & Sample Sanity",
                status: .fail,
                durationMs: elapsedMs(since: tCal),
                detail: error.localizedDescription
            ))
        }

        let snap = DiagnosticSnapshot(
            rawPages: rawPages,
            decodedModel: model.displayName,
            modelEvidence: evidence,
            isMissionActive: statusObj?.isMissionActive ?? false,
            isOscillatorEnabled: statusObj?.isOscillatorEnabled ?? false,
            isMemoryCleared: statusObj?.isMemoryCleared ?? false,
            isWaitingForTempAlarm: statusObj?.isWaitingForTemperatureAlarm ?? false,
            sampleRateSeconds: statusObj?.sampleRateSeconds ?? 0,
            sampleCount: statusObj?.sampleCount ?? 0,
            totalDeviceSamples: statusObj?.totalDeviceSamples ?? 0,
            clockDateUtc: clockIso,
            driftSeconds: driftSec,
            calibrationSummary: calSummary,
            samplePreview: preview
        )
        return (snap, model, evidence)
    }

    public static func run(
        driver: any ThermochronDriver,
        transportName: String,
        appVersion: String,
        mode: DiagnosticMode,
        waitOverrideSeconds: Int? = nil,
        shouldSkipWait: @escaping @Sendable () -> Bool = { false },
        onProgress: @escaping @Sendable (DiagnosticCheck) -> Void = { _ in },
        onCountdown: @escaping @Sendable (Int) -> Void = { _ in }
    ) async -> DiagnosticReport {
        var checks: [DiagnosticCheck] = []
        let emit: (DiagnosticCheck) -> Void = { c in
            checks.append(c)
            onProgress(c)
        }

        let pre = await captureSnapshot(driver: driver, emit: emit)
        var postSnapshot: DiagnosticSnapshot?

        if mode == .activeFull {
            let model = pre.model
            let isDS1921 = model.isDS1921

            // Active 1: Stop & Halt
            let tStop = Date()
            do {
                try await driver.stopMission()
                try await driver.haltClock()
                let st = try await driver.readStatus()
                let ok = !st.isMissionActive && !st.isOscillatorEnabled
                emit(DiagnosticCheck(
                    id: "active_stop_halt",
                    title: "Active: Stop Mission & Halt RTC",
                    status: ok ? .pass : .fail,
                    durationMs: elapsedMs(since: tStop),
                    detail: ok ? "MIP=0, EOSC=0 verified." : "Unexpected state: MIP=\(st.isMissionActive ? 1 : 0), EOSC=\(st.isOscillatorEnabled ? 1 : 0)"
                ))
            } catch {
                emit(DiagnosticCheck(id: "active_stop_halt", title: "Active: Stop Mission & Halt RTC", status: .fail, durationMs: elapsedMs(since: tStop), detail: error.localizedDescription))
            }

            // Active 2: Sync Clock
            let tSync = Date()
            do {
                let target = Date()
                try await driver.syncClock(to: target)
                let (dt, running) = try await driver.readClockState()
                let drift = Int(dt.timeIntervalSince(Date()).rounded())
                let ok = running && abs(drift) <= 3
                emit(DiagnosticCheck(
                    id: "active_sync_clock",
                    title: "Active: Sync Clock",
                    status: ok ? .pass : .warn,
                    durationMs: elapsedMs(since: tSync),
                    detail: "EOSC=\(running ? 1 : 0), drift \(drift >= 0 ? "+\(drift)" : "\(drift)")s"
                ))
            } catch {
                emit(DiagnosticCheck(id: "active_sync_clock", title: "Active: Sync Clock", status: .fail, durationMs: elapsedMs(since: tSync), detail: error.localizedDescription))
            }

            // Active 3: Clear Memory
            let tClear = Date()
            do {
                try await driver.clearMemory()
                let st = try await driver.readStatus()
                let ok = st.isMemoryCleared && st.sampleCount == 0
                emit(DiagnosticCheck(
                    id: "active_clear_memory",
                    title: "Active: Clear Memory",
                    status: ok ? .pass : .fail,
                    durationMs: elapsedMs(since: tClear),
                    detail: ok ? "MEMCLR=1, sampleCount=0 verified." : "MEMCLR=\(st.isMemoryCleared ? 1 : 0), sampleCount=\(st.sampleCount)"
                ))
            } catch {
                emit(DiagnosticCheck(id: "active_clear_memory", title: "Active: Clear Memory", status: .fail, durationMs: elapsedMs(since: tClear), detail: error.localizedDescription))
            }

            // Active 4: Force Conversion
            let tForce = Date()
            do {
                let reading = try await driver.forceConversion()
                let tempOk = reading.temperatureC >= -45.0 && reading.temperatureC <= 145.0
                let rhOk = !model.supportsHumidity || (reading.humidityPercent >= -5.0 && reading.humidityPercent <= 110.0)
                emit(DiagnosticCheck(
                    id: "active_force_conversion",
                    title: "Active: Forced Conversion",
                    status: (tempOk && rhOk) ? .pass : .warn,
                    durationMs: elapsedMs(since: tForce),
                    detail: model.supportsHumidity
                        ? String(format: "%.2f°C, %.1f%%RH", reading.temperatureC, reading.humidityPercent)
                        : String(format: "%.2f°C", reading.temperatureC)
                ))
            } catch {
                emit(DiagnosticCheck(id: "active_force_conversion", title: "Active: Forced Conversion", status: .fail, durationMs: elapsedMs(since: tForce), detail: error.localizedDescription))
            }

            // Active 5: Start Test Mission & Wait
            let tStart = Date()
            let waitSec = waitOverrideSeconds ?? (isDS1921 ? 65 : 4)
            var skippedWait = false
            do {
                var cfg = DS1923MissionConfig()
                cfg.sampleRateSeconds = isDS1921 ? 60 : 1
                cfg.startDelayMinutes = 0
                cfg.enableTemperature = true
                cfg.enableHumidity = model.supportsHumidity
                cfg.temperatureResolution = .high11Or12Bit
                cfg.humidityResolution = .high11Or12Bit
                cfg.enableRollover = false
                cfg.useOneSecondTest = !isDS1921
                try await driver.startMission(config: cfg)
                for remaining in stride(from: waitSec, through: 1, by: -1) {
                    if shouldSkipWait() {
                        skippedWait = true
                        break
                    }
                    onCountdown(remaining)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                onCountdown(0)
                emit(DiagnosticCheck(
                    id: "active_start_mission",
                    title: "Active: Start Test Mission",
                    status: .pass,
                    durationMs: elapsedMs(since: tStart),
                    detail: skippedWait
                        ? "Started (\(isDS1921 ? "60s" : "1s") rate). Wait skipped by user."
                        : "Started (\(isDS1921 ? "60s" : "1s") rate) and waited \(waitSec)s."
                ))
            } catch {
                onCountdown(0)
                emit(DiagnosticCheck(id: "active_start_mission", title: "Active: Start Test Mission", status: .fail, durationMs: elapsedMs(since: tStart), detail: error.localizedDescription))
            }

            // Active 6: Readback Verification
            let tRead = Date()
            do {
                let mission = try await driver.readMissionData(progress: nil)
                let count = mission.samples.count
                let status: DiagnosticCheckStatus
                if !mission.status.isMissionActive {
                    status = .fail
                } else if count >= 1 {
                    status = .pass
                } else {
                    status = .warn
                }
                emit(DiagnosticCheck(
                    id: "active_readback",
                    title: "Active: Readback Verification",
                    status: status,
                    durationMs: elapsedMs(since: tRead),
                    detail: "MIP=\(mission.status.isMissionActive ? 1 : 0), read \(count) sample(s)."
                ))
            } catch {
                emit(DiagnosticCheck(id: "active_readback", title: "Active: Readback Verification", status: .fail, durationMs: elapsedMs(since: tRead), detail: error.localizedDescription))
            }

            // Active 7: Cleanup (Stop & Halt) + Post-Snapshot
            let tClean = Date()
            do {
                try await driver.stopMission()
                try await driver.haltClock()
                emit(DiagnosticCheck(
                    id: "active_cleanup",
                    title: "Active: Cleanup (Stop & Halt)",
                    status: .pass,
                    durationMs: elapsedMs(since: tClean),
                    detail: "Stopped mission and halted RTC to preserve battery."
                ))
            } catch {
                emit(DiagnosticCheck(id: "active_cleanup", title: "Active: Cleanup (Stop & Halt)", status: .fail, durationMs: elapsedMs(since: tClean), detail: error.localizedDescription))
            }

            let post = await captureSnapshot(driver: driver, emit: { _ in })
            postSnapshot = post.snapshot
        }

        return DiagnosticReport(
            timestampUtc: isoNow(),
            appVersion: appVersion,
            os: "macOS",
            transport: transportName,
            mode: mode,
            romHex: driver.rom.hexString,
            romWireBytesHex: hex(Array(driver.rom.wireBytes)),
            familyCodeHex: String(format: "0x%02X", driver.rom.familyCode),
            detectedModel: pre.model.displayName,
            modelEvidence: pre.evidence,
            preSnapshot: pre.snapshot,
            postSnapshot: postSnapshot,
            checks: checks
        )
    }
}
