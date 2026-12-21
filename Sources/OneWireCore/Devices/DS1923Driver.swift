import Foundation

/// High-level driver for the DS1923-F5# Hygrochron (family 0x41).
/// Every 32-byte page read uses `0x69` (Read Memory with Password & CRC) and verifies CRC-16/ARC,
/// retrying up to `maxPageRetries` times before aborting cleanly with `OneWireError.contactLost(page:)`.
public final class DS1923Driver: Sendable {
    public let transport: OneWireTransport
    public let rom: ROMAddress
    public let maxPageRetries: Int

    public init(transport: OneWireTransport, rom: ROMAddress, maxPageRetries: Int = 3) {
        self.transport = transport
        self.rom = rom
        self.maxPageRetries = maxPageRetries
    }

    // MARK: - Strictly Read-Only Operations

    public func readMemoryPage(page: Int) async throws -> [UInt8] {
        let addr = UInt16(page * 32)
        let ta1 = UInt8(addr & 0xFF)
        let ta2 = UInt8((addr >> 8) & 0xFF)
        let defaultPassword = [UInt8](repeating: 0xFF, count: 8)

        for attempt in 1...maxPageRetries {
            do {
                try await transport.matchROM(rom)
                let header: [UInt8] = [0x69, ta1, ta2]
                try await transport.writeBytes(header + defaultPassword)
                let response = try await transport.readBytes(count: 34)
                guard response.count == 34 else {
                    throw OneWireError.crcMismatch(page: page, attempt: attempt)
                }
                let data = Array(response[0..<32])
                let crcBytes = Array(response[32..<34])
                if OneWireCRC.verifyInvertedCRC16(data: header + data, crcBytes: crcBytes) {
                    return data
                }
            } catch {
                if attempt == maxPageRetries {
                    throw OneWireError.contactLost(page: page)
                }
            }
        }
        throw OneWireError.contactLost(page: page)
    }

    public func readStatus() async throws -> DS1923Status {
        let page16 = try await readMemoryPage(page: 16)
        let page17 = try await readMemoryPage(page: 17)
        let regs = page16 + page17 // 0x0200..0x023F

        let sampleRate = Int(regs[0x10]) | (Int(regs[0x11]) << 8)
        let ctrl1 = regs[0x12]
        let missionCtrl = regs[0x13]
        let statusReg = regs[0x14]
        let status2Reg = regs[0x15]
        let startDelay = Int(regs[0x1C]) | (Int(regs[0x1D]) << 8)

        let sampleCount = Int(regs[0x20]) | (Int(regs[0x21]) << 8) | (Int(regs[0x22]) << 16)
        let missionStart = decodeBCDDate(Array(regs[0x16..<0x1C]))

        return DS1923Status(
            isMissionActive: (statusReg & 0x02) != 0,
            isWaitingForTemperatureAlarm: (statusReg & 0x04) != 0,
            isOscillatorEnabled: (ctrl1 & 0x80) != 0,
            isMemoryCleared: (status2Reg & 0x01) != 0,
            rolloverEnabled: (missionCtrl & 0x10) != 0,
            sutaEnabled: (missionCtrl & 0x20) != 0,
            tempLoggingEnabled: (missionCtrl & 0x01) != 0,
            humidityLoggingEnabled: (missionCtrl & 0x02) != 0,
            tempHighResolution: (missionCtrl & 0x04) != 0,
            humidityHighResolution: (missionCtrl & 0x08) != 0,
            sampleRateSeconds: max(1, sampleRate),
            startDelayMinutes: startDelay,
            missionStartDate: missionStart,
            sampleCount: sampleCount,
            tempAlarmLow: nil,
            tempAlarmHigh: nil,
            humidityAlarmLow: nil,
            humidityAlarmHigh: nil
        )
    }

    public func readClock() async throws -> Date {
        let page16 = try await readMemoryPage(page: 16)
        return decodeBCDDate([
            page16[0x00], page16[0x01], page16[0x02],
            page16[0x04], page16[0x05], page16[0x06]
        ]) ?? Date()
    }

    public func readCalibration() async throws -> DS1923CalibrationData {
        let page18 = try await readMemoryPage(page: 18)
        return DS1923CalibrationData(page18: page18)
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

    public func readMissionData(progress: (@Sendable (Double) -> Void)? = nil) async throws -> DS1923MissionData {
        let status = try await readStatus()
        let calibration = try await readCalibration()

        let bytesPerSample =
            (status.tempLoggingEnabled ? (status.tempHighResolution ? 2 : 1) : 0) +
            (status.humidityLoggingEnabled ? (status.humidityHighResolution ? 2 : 1) : 0)

        guard bytesPerSample > 0, status.sampleCount > 0 else {
            progress?(1.0)
            return DS1923MissionData(rom: rom, status: status, calibration: calibration, samples: [])
        }

        let maxLogBytes = 256 * 32
        let totalLogBytes = min(maxLogBytes, status.sampleCount * bytesPerSample)
        let pageCount = max(1, (totalLogBytes + 31) / 32)

        var logBuffer: [UInt8] = []
        logBuffer.reserveCapacity(pageCount * 32)

        for idx in 0..<pageCount {
            let pageBytes = try await readMemoryPage(page: 128 + idx)
            logBuffer.append(contentsOf: pageBytes)
            progress?(Double(idx + 1) / Double(pageCount))
        }

        let startDate = status.missionStartDate ?? Date()
        let actualCount = min(status.sampleCount, logBuffer.count / bytesPerSample)
        var samples: [DS1923Sample] = []
        samples.reserveCapacity(actualCount)

        var cursor = 0
        for i in 0..<actualCount {
            var rawTemp: Double?
            var calTemp: Double?
            var rawRH: Double?

            if status.tempLoggingEnabled {
                if status.tempHighResolution {
                    let t = DS1923Calibration.rawTemperatureCelsius(
                        lowByte: logBuffer[cursor],
                        highByte: logBuffer[cursor + 1],
                        highResolution: true
                    )
                    rawTemp = t
                    calTemp = calibration.correctTemperature(t)
                    cursor += 2
                } else {
                    let t = DS1923Calibration.rawTemperatureCelsius(
                        lowByte: 0,
                        highByte: logBuffer[cursor],
                        highResolution: false
                    )
                    rawTemp = t
                    calTemp = calibration.correctTemperature(t)
                    cursor += 1
                }
            }

            if status.humidityLoggingEnabled {
                if status.humidityHighResolution {
                    rawRH = DS1923Calibration.rawHumidityPercent(
                        lowByte: logBuffer[cursor],
                        highByte: logBuffer[cursor + 1],
                        highResolution: true
                    )
                    cursor += 2
                } else {
                    rawRH = DS1923Calibration.rawHumidityPercent(
                        lowByte: 0,
                        highByte: logBuffer[cursor],
                        highResolution: false
                    )
                    cursor += 1
                }
            }

            let timestamp = startDate.addingTimeInterval(Double(i * status.sampleRateSeconds))
            samples.append(DS1923Sample(
                index: i,
                timestamp: timestamp,
                rawTemperatureC: rawTemp,
                calibratedTemperatureC: calTemp,
                rawHumidityPercent: rawRH
            ))
        }

        return DS1923MissionData(rom: rom, status: status, calibration: calibration, samples: samples)
    }

    // MARK: - Control / Write Operations

    public func forceConversion() async throws -> DS1923RealTimeReading {
        let status = try await readStatus()
        if status.isMissionActive {
            throw OneWireError.missionActiveCannotForceConversion
        }
        let calibration = try await readCalibration()
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x55])
        try await transport.strongPullup(milliseconds: 750)

        let page16 = try await readMemoryPage(page: 16)
        let rawT = DS1923Calibration.rawTemperatureCelsius(lowByte: page16[0x0C], highByte: page16[0x0D], highResolution: true)
        let calT = calibration.correctTemperature(rawT)
        let rawRH = DS1923Calibration.rawHumidityPercent(lowByte: page16[0x0E], highByte: page16[0x0F], highResolution: true)
        return DS1923RealTimeReading(timestamp: Date(), temperatureC: calT, humidityPercent: rawRH)
    }

    public func syncClock(to date: Date = Date()) async throws {
        var page16 = try await readMemoryPage(page: 16)
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.second, .minute, .hour, .weekday, .day, .month, .year], from: date)
        func toBCD(_ v: Int) -> UInt8 { UInt8(((v / 10) << 4) | (v % 10)) }
        page16[0x00] = toBCD(c.second ?? 0)
        page16[0x01] = toBCD(c.minute ?? 0)
        page16[0x02] = toBCD(c.hour ?? 0)
        page16[0x03] = UInt8(c.weekday ?? 1)
        page16[0x04] = toBCD(c.day ?? 1)
        page16[0x05] = toBCD(c.month ?? 1)
        page16[0x06] = toBCD((c.year ?? 2026) % 100)
        page16[0x12] |= 0x80 // Ensure EOSC=1
        try await writeRegisterPage(page: 16, bytes: page16)
    }

    public func haltClock() async throws {
        var page16 = try await readMemoryPage(page: 16)
        page16[0x12] &= ~0x80 // EOSC=0
        try await writeRegisterPage(page: 16, bytes: page16)
    }

    public func stopMission() async throws {
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x66] + [UInt8](repeating: 0xFF, count: 8))
    }

    public func clearMemory() async throws {
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x3C] + [UInt8](repeating: 0xFF, count: 8))
        try await transport.strongPullup(milliseconds: 100)
    }

    public func startMission(config: DS1923MissionConfig) async throws {
        guard config.enableTemperature || config.enableHumidity else {
            throw OneWireError.invalidConfiguration("At least one channel (Temperature or Humidity) must be enabled.")
        }
        guard config.sampleRateSeconds >= 1 && config.sampleRateSeconds <= 65535 else {
            throw OneWireError.invalidConfiguration("Sample rate must be between 1 and 65535 seconds.")
        }

        try await stopMission()
        try await clearMemory()

        if config.synchronizeClock {
            try await syncClock(to: Date())
        }

        var page16 = try await readMemoryPage(page: 16)
        page16[0x10] = UInt8(config.sampleRateSeconds & 0xFF)
        page16[0x11] = UInt8((config.sampleRateSeconds >> 8) & 0xFF)
        page16[0x12] |= 0x80 // EOSC = 1

        var missionCtrl: UInt8 = 0
        if config.enableTemperature { missionCtrl |= 0x01 }
        if config.enableHumidity { missionCtrl |= 0x02 }
        if config.temperatureResolution == .high11Or12Bit { missionCtrl |= 0x04 }
        if config.humidityResolution == .high11Or12Bit { missionCtrl |= 0x08 }
        if config.enableRollover { missionCtrl |= 0x10 }
        if config.enableSUTA { missionCtrl |= 0x20 }
        page16[0x13] = missionCtrl

        page16[0x1C] = UInt8(config.startDelayMinutes & 0xFF)
        page16[0x1D] = UInt8((config.startDelayMinutes >> 8) & 0xFF)

        try await writeRegisterPage(page: 16, bytes: page16)

        try await transport.matchROM(rom)
        try await transport.writeBytes([0xCC] + [UInt8](repeating: 0xFF, count: 8))
    }

    // MARK: - Helpers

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
        try await transport.writeBytes([0x99, ta1, ta2, es] + [UInt8](repeating: 0xFF, count: 8))
        try await transport.strongPullup(milliseconds: 50)
    }

    private func decodeBCDDate(_ bytes: [UInt8]) -> Date? {
        guard bytes.count >= 6 else { return nil }
        func fromBCD(_ b: UInt8) -> Int { Int((b >> 4) * 10 + (b & 0x0F)) }
        var comps = DateComponents()
        comps.second = fromBCD(bytes[0] & 0x7F)
        comps.minute = fromBCD(bytes[1] & 0x7F)
        comps.hour = fromBCD(bytes[2] & 0x3F)
        comps.day = fromBCD(bytes[3] & 0x3F)
        comps.month = fromBCD(bytes[4] & 0x1F)
        comps.year = 2000 + fromBCD(bytes[5])
        return Calendar(identifier: .gregorian).date(from: comps)
    }
}
