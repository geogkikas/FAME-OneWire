import Foundation

/// High-level driver for DS1921G / DS1921H / DS1921Z Thermochron iButtons (family `0x21`).
/// Uses standard 1-Wire memory commands (`0xF0` Read Memory, `0x0F` Write Scratchpad,
/// `0xAA` Read Scratchpad, `0x55` Copy Scratchpad, `0x3C` Clear Memory, `0x44` Convert T).
public final class DS1921Driver: ThermochronDriver, Sendable {
    public let transport: OneWireTransport
    public let rom: ROMAddress
    public let model: ThermochronModel
    public let maxPageRetries: Int

    public var supportsPasswords: Bool { false }
    public var sampleRateUnitIsMinutes: Bool { true }

    public init(
        transport: OneWireTransport,
        rom: ROMAddress,
        maxPageRetries: Int = 3
    ) {
        self.transport = transport
        self.rom = rom
        self.model = ThermochronModel.fromDS1921ROM(rom)
        self.maxPageRetries = maxPageRetries
    }

    // MARK: - Memory & Register Access

    public func readMemoryPage(page: Int) async throws -> [UInt8] {
        let addr = UInt16(page * 32)
        let ta1 = UInt8(addr & 0xFF)
        let ta2 = UInt8((addr >> 8) & 0xFF)

        for attempt in 1...maxPageRetries {
            do {
                try await transport.matchROM(rom)
                try await transport.writeBytes([0xF0, ta1, ta2])
                let data = try await transport.readBytes(count: 32)
                guard data.count == 32 else {
                    throw OneWireError.contactLost(page: page)
                }
                return data
            } catch {
                if attempt == maxPageRetries {
                    throw OneWireError.contactLost(page: page)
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
        let regs = try await readMemoryPage(page: 16) // 0x0200..0x021F

        let sampleRateMinutes = Int(regs[0x0D])
        let sampleRateSeconds = max(60, sampleRateMinutes * 60)

        let ctrl = regs[0x0E]
        // DS1921 EOSC (bit 7): 0 = oscillator running, 1 = halted
        let isOscillatorEnabled = (ctrl & 0x80) == 0
        let rolloverEnabled = (ctrl & 0x08) != 0
        let tempLowAlarmEnabled = (ctrl & 0x04) != 0
        let tempHighAlarmEnabled = (ctrl & 0x02) != 0

        let statusReg = regs[0x14]
        let isMemoryCleared = (statusReg & 0x40) != 0
        let isMissionActive = (statusReg & 0x20) != 0

        let startDelay = Int(regs[0x12]) | (Int(regs[0x13]) << 8)
        let missionStart = decodeMissionStartBCD(Array(regs[0x15..<0x1A]))
        let sampleCount = Int(regs[0x1A]) | (Int(regs[0x1B]) << 8) | (Int(regs[0x1C]) << 16)
        let totalDeviceSamples = Int(regs[0x1D]) | (Int(regs[0x1E]) << 8) | (Int(regs[0x1F]) << 16)

        let capacitySamples = 2048
        let rolloverOccurred = rolloverEnabled && sampleCount > capacitySamples
        let firstSampleTimestamp: Date? = {
            guard let missionStart else { return nil }
            if rolloverOccurred {
                return missionStart.addingTimeInterval(Double((sampleCount - capacitySamples) * sampleRateSeconds))
            }
            return missionStart
        }()

        let tempLowAlarm: Double? = tempLowAlarmEnabled ? model.decodeDS1921Temperature(regs[0x0B]) : nil
        let tempHighAlarm: Double? = tempHighAlarmEnabled ? model.decodeDS1921Temperature(regs[0x0C]) : nil

        return DS1923Status(
            deviceModel: model,
            isMissionActive: isMissionActive,
            isWaitingForTemperatureAlarm: false,
            isOscillatorEnabled: isOscillatorEnabled,
            isMemoryCleared: isMemoryCleared,
            rolloverEnabled: rolloverEnabled,
            sutaEnabled: false,
            tempLoggingEnabled: true,
            humidityLoggingEnabled: false,
            tempHighResolution: model != .ds1921G,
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
        let date = decodeRTCDatetime(Array(page16[0x00..<0x07])) ?? Date()
        let isRunning = (page16[0x0E] & 0x80) == 0
        return (date, isRunning)
    }

    public func readClock() async throws -> Date {
        try await readClockState().date
    }

    public func readCalibration(model: ThermochronModel = .ds1921G) async throws -> DS1923CalibrationData {
        // DS1921 family uses fixed linear scaling with no Page 18 polynomial calibration.
        .identity
    }

    // MARK: - Mission Data Download

    public func readMissionData(progress: (@Sendable (Double) -> Void)? = nil) async throws -> DS1923MissionData {
        let status = try await readStatus()
        let capacitySamples = 2048

        guard status.sampleCount > 0 else {
            progress?(1.0)
            return DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: [])
        }

        let isRolledOver = status.rolloverEnabled && status.sampleCount > capacitySamples
        let actualCount = isRolledOver ? capacitySamples : min(status.sampleCount, capacitySamples)
        let totalPages = min(64, max(1, (actualCount + 31) / 32))

        var rawBuffer: [UInt8] = []
        rawBuffer.reserveCapacity(totalPages * 32)
        for idx in 0..<totalPages {
            let pageBytes = try await readMemoryPage(page: 128 + idx) // 0x1000..0x17FF
            rawBuffer.append(contentsOf: pageBytes)
            progress?(Double(idx + 1) / Double(totalPages))
        }

        let orderedBytes: [UInt8] = {
            let slice = Array(rawBuffer.prefix(capacitySamples))
            guard isRolledOver else { return Array(slice.prefix(actualCount)) }
            let startOffset = status.sampleCount % capacitySamples
            guard startOffset > 0 && startOffset < slice.count else { return slice }
            return Array(slice[startOffset...]) + Array(slice[..<startOffset])
        }()

        let baseDate = status.missionStartDate ?? Date()
        let firstSampleIndex = isRolledOver ? (status.sampleCount - capacitySamples) : 0
        var samples: [DS1923Sample] = []
        samples.reserveCapacity(actualCount)

        for i in 0..<min(actualCount, orderedBytes.count) {
            let tempC = model.decodeDS1921Temperature(orderedBytes[i])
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
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x44])
        try await transport.strongPullup(milliseconds: 1000)

        let page16 = try await readMemoryPage(page: 16)
        let tempC = model.decodeDS1921Temperature(page16[0x11])
        return DS1923RealTimeReading(timestamp: Date(), temperatureC: tempC, humidityPercent: 0.0)
    }

    public func syncClock(to date: Date = Date()) async throws {
        var page16 = try await readMemoryPage(page: 16)
        if (page16[0x14] & 0x20) != 0 {
            throw OneWireError.unsupportedOperation(
                "Cannot sync the clock while a DS1921 mission is active. Stop the mission first."
            )
        }
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.second, .minute, .hour, .weekday, .day, .month, .year], from: date)
        func toBCD(_ v: Int) -> UInt8 { UInt8(((v / 10) << 4) | (v % 10)) }

        let year = c.year ?? 2026
        page16[0x00] = toBCD(c.second ?? 0)
        page16[0x01] = toBCD(c.minute ?? 0)
        page16[0x02] = toBCD(c.hour ?? 0)
        page16[0x03] = toBCD(c.weekday ?? 1)
        page16[0x04] = toBCD(c.day ?? 1)
        page16[0x05] = toBCD(c.month ?? 1) | (year >= 2100 ? 0x80 : 0x00)
        page16[0x06] = toBCD(year % 100)
        page16[0x0E] &= ~0x80 // EOSC = 0 (oscillator running)

        try await writeRegisterPage(bytes: page16)
    }

    public func haltClock() async throws {
        var page16 = try await readMemoryPage(page: 16)
        if (page16[0x14] & 0x20) != 0 {
            throw OneWireError.unsupportedOperation("Stop the active mission before halting the clock.")
        }
        page16[0x0E] |= 0x80 // EOSC = 1 (oscillator stopped)
        try await writeRegisterPage(bytes: page16)
    }

    public func stopMission() async throws {
        var page16 = try await readMemoryPage(page: 16)
        page16[0x0D] = 0x00 // Clear sample rate
        page16[0x0E] |= 0x10 // Disable mission (EM = 1)
        try await writeRegisterPage(bytes: page16)
    }

    public func clearMemory() async throws {
        try await stopMission()
        var page16 = try await readMemoryPage(page: 16)
        page16[0x0E] |= 0x40 // EMCLR = 1
        try await writeRegisterPage(bytes: page16)

        try await transport.matchROM(rom)
        try await transport.writeBytes([0x3C])
        try await transport.strongPullup(milliseconds: 25)
    }

    public func startMission(config: DS1923MissionConfig) async throws {
        let rateMinutes = max(1, min(255, Int(round(Double(config.sampleRateSeconds) / 60.0))))

        try await stopMission()
        try await clearMemory()
        try await syncClock(to: Date())

        var page16 = try await readMemoryPage(page: 16)
        page16[0x0B] = model.encodeDS1921Temperature(config.tempLowAlarmC)
        page16[0x0C] = model.encodeDS1921Temperature(config.tempHighAlarmC)
        page16[0x12] = UInt8(config.startDelayMinutes & 0xFF)
        page16[0x13] = UInt8((config.startDelayMinutes >> 8) & 0xFF)

        var ctrl: UInt8 = 0x00 // EOSC = 0 (running), EM = 0 (enabled)
        if config.enableRollover { ctrl |= 0x08 }
        if config.enableTempAlarms {
            ctrl |= 0x04 // TL
            ctrl |= 0x02 // TH
        }
        page16[0x0E] = ctrl
        page16[0x0D] = UInt8(rateMinutes) // Writing non-zero rate arms mission

        try await writeRegisterPage(bytes: page16)

        let verify = try await readMemoryPage(page: 16)
        guard verify[0x0D] == UInt8(rateMinutes), (verify[0x0E] & 0x80) == 0 else {
            throw OneWireError.unsupportedOperation(
                "The DS1921 did not accept the mission configuration. Re-seat the iButton and try again."
            )
        }
    }

    // MARK: - Helpers

    private func writeRegisterPage(bytes: [UInt8]) async throws {
        let ta1: UInt8 = 0x00
        let ta2: UInt8 = 0x02 // Page 16 = 0x0200
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x0F, ta1, ta2] + Array(bytes.prefix(32)))

        try await transport.matchROM(rom)
        try await transport.writeBytes([0xAA])
        let verify = try await transport.readBytes(count: 35)
        let es = verify.count >= 3 ? verify[2] : 0x1F

        try await transport.matchROM(rom)
        try await transport.writeBytes([0x55, ta1, ta2, es])
        try await transport.strongPullup(milliseconds: 50)
    }

    private func decodeRTCDatetime(_ bytes: [UInt8]) -> Date? {
        guard bytes.count >= 7 else { return nil }
        func fromBCD(_ b: UInt8) -> Int { Int((b >> 4) * 10 + (b & 0x0F)) }
        var comps = DateComponents()
        comps.second = fromBCD(bytes[0] & 0x7F)
        comps.minute = fromBCD(bytes[1] & 0x7F)
        let hrByte = bytes[2]
        if (hrByte & 0x40) != 0 {
            var hr = fromBCD(hrByte & 0x1F)
            let isPM = (hrByte & 0x20) != 0
            if hr == 12 { hr = isPM ? 12 : 0 } else if isPM { hr += 12 }
            comps.hour = hr
        } else {
            comps.hour = fromBCD(hrByte & 0x3F)
        }
        comps.day = fromBCD(bytes[4] & 0x3F)
        let monthByte = bytes[5]
        comps.month = fromBCD(monthByte & 0x1F)
        let centuryBase = (monthByte & 0x80) != 0 ? 2100 : 2000
        comps.year = centuryBase + fromBCD(bytes[6])
        return Calendar(identifier: .gregorian).date(from: comps)
    }

    private func decodeMissionStartBCD(_ bytes: [UInt8]) -> Date? {
        guard bytes.count >= 5 else { return nil }
        // If all zero, no mission has started yet
        if bytes.allSatisfy({ $0 == 0 }) { return nil }
        func fromBCD(_ b: UInt8) -> Int { Int((b >> 4) * 10 + (b & 0x0F)) }
        var comps = DateComponents()
        comps.second = 0
        comps.minute = fromBCD(bytes[0] & 0x7F)
        let hrByte = bytes[1]
        if (hrByte & 0x40) != 0 {
            var hr = fromBCD(hrByte & 0x1F)
            let isPM = (hrByte & 0x20) != 0
            if hr == 12 { hr = isPM ? 12 : 0 } else if isPM { hr += 12 }
            comps.hour = hr
        } else {
            comps.hour = fromBCD(hrByte & 0x3F)
        }
        comps.day = fromBCD(bytes[2] & 0x3F)
        let monthByte = bytes[3]
        comps.month = fromBCD(monthByte & 0x1F)
        let centuryBase = (monthByte & 0x80) != 0 ? 2100 : 2000
        comps.year = centuryBase + fromBCD(bytes[4])
        return Calendar(identifier: .gregorian).date(from: comps)
    }
}
