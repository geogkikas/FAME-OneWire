import Foundation

/// High-level driver for the DS1925 / DS1925L High-Capacity Thermochron iButton (family `0x53`, 122 KB).
/// Uses Extended Protocol Commands (`0x66` XPC wrapper) for memory reads (`0x44`), scratchpad copy (`0x99`),
/// memory clear (`0x3C`), forced conversion (`0x55`), mission start (`0xCC`), and mission stop (`0x33`),
/// plus 32-bit Epoch-seconds RTC (`0x0200..0x0203`) and 24-bit addressing (`0x00000..0x1F9FF`).
public final class DS1925Driver: ThermochronDriver, Sendable {
    public let transport: OneWireTransport
    public let rom: ROMAddress
    public let maxPageRetries: Int
    public let passwords: DS1923PasswordConfig

    public var supportsPasswords: Bool { true }
    public var sampleRateUnitIsMinutes: Bool { false }

    public init(
        transport: OneWireTransport,
        rom: ROMAddress,
        maxPageRetries: Int = 5,
        passwords: DS1923PasswordConfig = .default
    ) {
        self.transport = transport
        self.rom = rom
        self.maxPageRetries = maxPageRetries
        self.passwords = passwords
    }

    // MARK: - Static Conversion & Epoch Helpers

    public static func decodeTemperature(lowByte: UInt8, highByte: UInt8, highResolution: Bool) -> Double {
        if highResolution {
            let signedRaw = Int16(bitPattern: (UInt16(highByte) << 8) | UInt16(lowByte))
            return Double(signedRaw) * 0.0625
        } else {
            return Double(highByte) * 0.5 - 40.0
        }
    }

    public static func encodeAlarmThreshold(_ celsius: Double) -> UInt8 {
        UInt8(clamping: Int(round((celsius + 40.0) * 2.0)))
    }

    public static func decodeEpochDate(_ bytes: [UInt8]) -> Date? {
        guard bytes.count >= 4 else { return nil }
        let seconds = UInt32(bytes[0])
            | (UInt32(bytes[1]) << 8)
            | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
        guard seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    public static func encodeEpochDate(_ date: Date) -> [UInt8] {
        let clamped = max(0.0, date.timeIntervalSince1970)
        let seconds = UInt32(clamped.rounded())
        return [
            UInt8(seconds & 0xFF),
            UInt8((seconds >> 8) & 0xFF),
            UInt8((seconds >> 16) & 0xFF),
            UInt8((seconds >> 24) & 0xFF)
        ]
    }

    // MARK: - XPC Memory & Control Access

    public func readMemoryPage(page: Int) async throws -> [UInt8] {
        let addr = UInt32(page * 32)
        let ta1 = UInt8(addr & 0xFF)
        let ta2 = UInt8((addr >> 8) & 0xFF)
        let ta3 = UInt8((addr >> 16) & 0xFF)
        let readPw = passwords.effectiveReadOnlyBytes

        let retryBackoffsMs: [UInt64] = [150, 250, 350, 500]
        let isSim = transport is SimulatedThermochronTransport

        for attempt in 1...maxPageRetries {
            do {
                try await transport.matchROM(rom)
                // XPC (0x66) + len (0x0C = 12 bytes: cmd + TA1..3 + 8B PW) + 0x44 Read Memory
                let header: [UInt8] = [0x66, 0x0C, 0x44, ta1, ta2, ta3]
                try await transport.writeBytes(header + readPw + [0xFF])
                try await transport.strongPullup(milliseconds: 2)
                let response = try await transport.readBytes(count: 34)
                guard response.count == 34 else {
                    throw OneWireError.contactLost(page: page)
                }
                let data = Array(response.prefix(32))
                let crcBytes = Array(response.suffix(2))
                let crcInput: [UInt8] = [0x44, ta1, ta2, ta3] + data
                guard OneWireCRC.verifyInvertedCRC16(data: crcInput, crcBytes: crcBytes) else {
                    throw OneWireError.crcMismatch(page: page, attempt: attempt)
                }
                return data
            } catch {
                if error is CancellationError { throw error }
                if attempt == maxPageRetries {
                    throw OneWireError.contactLost(page: page)
                }
                if !isSim {
                    let delayMs = retryBackoffsMs[min(attempt - 1, retryBackoffsMs.count - 1)]
                    try await Task.sleep(nanoseconds: delayMs * 1_000_000)
                }
            }
        }
        throw OneWireError.contactLost(page: page)
    }

    public func readMemoryPages(range: ClosedRange<Int>) async throws -> [(page: Int, bytes: [UInt8])] {
        var result: [(page: Int, bytes: [UInt8])] = []
        result.reserveCapacity(range.count)
        for page in range {
            let bytes = try await readMemoryPage(page: page)
            result.append((page: page, bytes: bytes))
        }
        return result
    }

    // MARK: - Status, Clock & Calibration

    public func readStatus() async throws -> DS1923Status {
        let page16 = try await readMemoryPage(page: 16)
        let page17 = try await readMemoryPage(page: 17)
        let regs = page16 + page17 // 0x0200..0x023F

        let rawRate = Int(regs[0x06]) | (Int(regs[0x07] & 0x3F) << 8)
        let tempAlarmCtrl = regs[0x10]
        let ctrl1 = regs[0x12]
        let missionCtrl = regs[0x13]
        let statusReg = regs[0x15]
        let ehss = (ctrl1 & 0x02) != 0
        let sampleRateSeconds = max(1, ehss ? rawRate : rawRate * 60)

        let tempLoggingEnabled = (missionCtrl & 0x01) != 0
        let tempHighResolution = (missionCtrl & 0x04) != 0
        let rolloverEnabled = (missionCtrl & 0x10) != 0

        let startDelay = Int(regs[0x16]) | (Int(regs[0x17]) << 8) | (Int(regs[0x18]) << 16)
        let missionStart = Self.decodeEpochDate(Array(regs[0x19..<0x1D]))
        let sampleCount = Int(regs[0x20]) | (Int(regs[0x21]) << 8) | (Int(regs[0x22]) << 16)
        let totalDeviceSamples = Int(regs[0x23]) | (Int(regs[0x24]) << 8) | (Int(regs[0x25]) << 16)

        let capacitySamples = DS1923DataLogLayout(
            tempEnabled: tempLoggingEnabled,
            humidityEnabled: false,
            tempHighRes: tempHighResolution,
            humidityHighRes: false,
            totalBytes: ThermochronModel.ds1925.dataLogCapacityBytes
        ).capacitySamples
        let rolloverOccurred = rolloverEnabled && capacitySamples > 0 && sampleCount > capacitySamples
        let firstSampleTimestamp: Date? = {
            guard let missionStart else { return nil }
            if rolloverOccurred {
                return missionStart.addingTimeInterval(Double((sampleCount - capacitySamples) * sampleRateSeconds))
            }
            return missionStart
        }()

        let tempLowAlarm: Double? = (tempAlarmCtrl & 0x01) != 0
            ? Self.decodeTemperature(lowByte: 0, highByte: regs[0x08], highResolution: false)
            : nil
        let tempHighAlarm: Double? = (tempAlarmCtrl & 0x02) != 0
            ? Self.decodeTemperature(lowByte: 0, highByte: regs[0x09], highResolution: false)
            : nil

        return DS1923Status(
            deviceModel: .ds1925,
            isMissionActive: (statusReg & 0x02) != 0,
            isWaitingForTemperatureAlarm: (statusReg & 0x10) != 0,
            isOscillatorEnabled: (ctrl1 & 0x01) != 0,
            isMemoryCleared: (statusReg & 0x08) != 0,
            rolloverEnabled: rolloverEnabled,
            sutaEnabled: (missionCtrl & 0x20) != 0,
            tempLoggingEnabled: tempLoggingEnabled,
            humidityLoggingEnabled: false,
            tempHighResolution: tempHighResolution,
            humidityHighResolution: false,
            sampleRateSeconds: sampleRateSeconds,
            startDelayMinutes: startDelay,
            missionStartDate: missionStart,
            firstSampleTimestamp: firstSampleTimestamp,
            sampleCount: sampleCount,
            totalDeviceSamples: totalDeviceSamples,
            rolloverOccurred: rolloverOccurred,
            tempAlarmLow: tempLowAlarm,
            tempAlarmHigh: tempHighAlarm,
            humidityAlarmLow: nil,
            humidityAlarmHigh: nil
        )
    }

    public func readClockState() async throws -> (date: Date, isRunning: Bool) {
        let page16 = try await readMemoryPage(page: 16)
        let date = Self.decodeEpochDate(Array(page16[0x00..<0x04])) ?? Date()
        let isRunning = (page16[0x12] & 0x01) != 0
        return (date, isRunning)
    }

    public func readClock() async throws -> Date {
        try await readClockState().date
    }

    public func readCalibration(model: ThermochronModel = .ds1925) async throws -> DS1923CalibrationData {
        .identity
    }

    // MARK: - Mission Data Download

    public func readMissionData(progress: (@Sendable (Double) -> Void)? = nil) async throws -> DS1923MissionData {
        let status = try await readStatus()
        let layout = DS1923DataLogLayout(
            tempEnabled: status.tempLoggingEnabled,
            humidityEnabled: false,
            tempHighRes: status.tempHighResolution,
            humidityHighRes: false,
            totalBytes: ThermochronModel.ds1925.dataLogCapacityBytes
        )
        let bytesPerSample = layout.tempBytesPerSample
        let capacitySamples = layout.capacitySamples

        guard bytesPerSample > 0, status.sampleCount > 0 else {
            progress?(1.0)
            return DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: [])
        }

        let isRolledOver = status.rolloverEnabled && status.sampleCount > capacitySamples
        let actualCount = isRolledOver ? capacitySamples : min(status.sampleCount, capacitySamples)
        let totalPages = min(layout.tempPartitionBytes / 32, max(1, (actualCount * bytesPerSample + 31) / 32))

        var tempBuffer: [UInt8] = []
        tempBuffer.reserveCapacity(totalPages * 32)
        for idx in 0..<totalPages {
            let pageBytes = try await readMemoryPage(page: layout.tempStartPage + idx)
            tempBuffer.append(contentsOf: pageBytes)
            progress?(Double(idx + 1) / Double(totalPages))
        }

        let orderedTemp: [UInt8] = {
            let capped = Array(tempBuffer.prefix(capacitySamples * bytesPerSample))
            guard isRolledOver, !capped.isEmpty else { return capped }
            let startOffset = (status.sampleCount % capacitySamples) * bytesPerSample
            guard startOffset > 0 && startOffset < capped.count else { return capped }
            return Array(capped[startOffset...]) + Array(capped[..<startOffset])
        }()

        let baseDate = status.missionStartDate ?? Date()
        let firstSampleIndex = isRolledOver ? (status.sampleCount - capacitySamples) : 0

        var samples: [DS1923Sample] = []
        samples.reserveCapacity(actualCount)

        for i in 0..<actualCount {
            let tOff = i * bytesPerSample
            let tempC: Double?
            if status.tempHighResolution, tOff + 1 < orderedTemp.count {
                tempC = Self.decodeTemperature(lowByte: orderedTemp[tOff + 1], highByte: orderedTemp[tOff], highResolution: true)
            } else if !status.tempHighResolution, tOff < orderedTemp.count {
                tempC = Self.decodeTemperature(lowByte: 0, highByte: orderedTemp[tOff], highResolution: false)
            } else {
                tempC = nil
            }
            let ts = baseDate.addingTimeInterval(Double((firstSampleIndex + i) * status.sampleRateSeconds))
            samples.append(DS1923Sample(
                index: firstSampleIndex + i,
                timestamp: ts,
                rawTemperatureC: tempC,
                calibratedTemperatureC: tempC,
                rawHumidityPercent: nil
            ))
        }

        return DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: samples)
    }

    // MARK: - Control / Write Operations

    public func forceConversion() async throws -> DS1923RealTimeReading {
        let status = try await readStatus()
        if status.isMissionActive {
            throw OneWireError.missionActiveCannotForceConversion
        }
        if !status.isOscillatorEnabled {
            throw OneWireError.unsupportedOperation(
                "The DS1925 clock is halted. Use Sync Clock first before forcing a conversion."
            )
        }
        try await sendXPCControl(subcommand: 0x55, pullupMs: 750)

        let page16 = try await readMemoryPage(page: 16)
        let tempC = Self.decodeTemperature(lowByte: page16[0x0C], highByte: page16[0x0D], highResolution: true)
        return DS1923RealTimeReading(timestamp: Date(), temperatureC: tempC, humidityPercent: 0.0)
    }

    public func syncClock(to date: Date = Date()) async throws {
        var page16 = try await readMemoryPage(page: 16)
        if (page16[0x15] & 0x02) != 0 {
            throw OneWireError.unsupportedOperation(
                "Cannot sync the clock while a DS1925 mission is active. Stop the mission first."
            )
        }
        let epochBytes = Self.encodeEpochDate(date)
        for i in 0..<4 { page16[i] = epochBytes[i] }
        page16[0x12] |= 0x01 // EOSC = 1
        try await writeRegisterPage(page: 16, bytes: page16)
    }

    public func haltClock() async throws {
        var page16 = try await readMemoryPage(page: 16)
        if (page16[0x15] & 0x02) != 0 {
            throw OneWireError.unsupportedOperation("Stop the active mission before halting the clock.")
        }
        page16[0x12] &= ~0x01 // EOSC = 0
        try await writeRegisterPage(page: 16, bytes: page16)
    }

    public func stopMission() async throws {
        let isSim = transport is SimulatedThermochronTransport
        for attempt in 1...4 {
            try await sendXPCControl(subcommand: 0x33, pullupMs: 50)
            if let page16 = try? await readMemoryPage(page: 16), (page16[0x15] & 0x02) == 0 {
                return
            }
            if attempt < 4 && !isSim {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        throw OneWireError.unsupportedOperation("Failed to stop active DS1925 mission (MIP bit remained set after 4 attempts).")
    }

    public func clearMemory() async throws {
        try await stopMission()
        try await sendXPCControl(subcommand: 0x3C, pullupMs: 50)
    }

    public func startMission(config: DS1923MissionConfig) async throws {
        guard config.enableTemperature else {
            throw OneWireError.invalidConfiguration("Temperature channel must be enabled for DS1925.")
        }
        let effectiveRateSeconds = config.useOneSecondTest ? 1 : config.sampleRateSeconds
        guard effectiveRateSeconds >= 1 && effectiveRateSeconds <= 65535 else {
            throw OneWireError.invalidConfiguration("Sample rate must be between 1 and 65535 seconds.")
        }

        try await clearMemory()
        try await syncClock(to: Date())

        var page16 = try await readMemoryPage(page: 16)
        let useSeconds = (effectiveRateSeconds % 60 != 0) || (effectiveRateSeconds < 60)
        let encodedRate = useSeconds ? effectiveRateSeconds : (effectiveRateSeconds / 60)
        page16[0x06] = UInt8(encodedRate & 0xFF)
        page16[0x07] = UInt8((encodedRate >> 8) & 0x3F)
        page16[0x08] = Self.encodeAlarmThreshold(config.tempLowAlarmC)
        page16[0x09] = Self.encodeAlarmThreshold(config.tempHighAlarmC)
        page16[0x10] = config.enableTempAlarms ? 0x03 : 0x00
        page16[0x11] = 0x00
        page16[0x12] |= 0x01 // EOSC = 1
        if useSeconds {
            page16[0x12] |= 0x02 // EHSS = 1
        } else {
            page16[0x12] &= ~0x02 // EHSS = 0
        }

        var missionCtrl: UInt8 = 0x01 // Temperature enabled
        if config.temperatureResolution == .high11Or12Bit { missionCtrl |= 0x04 }
        if config.enableRollover { missionCtrl |= 0x10 }
        if config.enableSUTA { missionCtrl |= 0x20 }
        page16[0x13] = missionCtrl

        page16[0x16] = UInt8(config.startDelayMinutes & 0xFF)
        page16[0x17] = UInt8((config.startDelayMinutes >> 8) & 0xFF)
        page16[0x18] = UInt8((config.startDelayMinutes >> 16) & 0xFF)

        try await writeRegisterPage(page: 16, bytes: page16)

        let check = try await readMemoryPage(page: 16)
        guard (check[0x12] & 0x01) != 0, (check[0x13] & 0x35) == (missionCtrl & 0x35) else {
            throw OneWireError.unsupportedOperation(
                "The DS1925 did not accept the mission configuration. Re-seat the iButton and try again."
            )
        }

        try await sendXPCControl(subcommand: 0xCC, pullupMs: 50)
    }

    // MARK: - XPC Helpers

    private func writeRegisterPage(page: Int, bytes: [UInt8]) async throws {
        let addr = UInt16(page * 32)
        let ta1 = UInt8(addr & 0xFF)
        let ta2 = UInt8((addr >> 8) & 0xFF)
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x0F, ta1, ta2] + Array(bytes.prefix(32)))

        try await transport.matchROM(rom)
        try await transport.writeBytes([0xAA])
        let verify = try await transport.readBytes(count: 35)
        let es = verify.count >= 3 ? verify[2] : 0x1F

        try await transport.matchROM(rom)
        try await transport.writeBytes([0x66, 0x0C, 0x99, ta1, ta2, es] + passwords.effectiveFullAccessBytes + [0xFF])
        try await transport.strongPullup(milliseconds: 50)
    }

    private func sendXPCControl(subcommand: UInt8, pullupMs: Int) async throws {
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x66, 0x09, subcommand] + passwords.effectiveFullAccessBytes + [0xFF])
        try await transport.strongPullup(milliseconds: pullupMs)
    }
}
