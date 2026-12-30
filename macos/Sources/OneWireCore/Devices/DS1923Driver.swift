import Foundation

/// High-level driver for the DS1923-F5# Hygrochron (family 0x41).
/// Every 32-byte page read uses `0x69` (Read Memory with Password & CRC) and verifies CRC-16/ARC,
/// retrying up to `maxPageRetries` times before aborting cleanly with `OneWireError.contactLost(page:)`.
public final class DS1923Driver: ThermochronDriver, Sendable {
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

    // MARK: - Strictly Read-Only Operations

    public func readMemoryPage(page: Int) async throws -> [UInt8] {
        let addr = UInt16(page * 32)
        let ta1 = UInt8(addr & 0xFF)
        let ta2 = UInt8((addr >> 8) & 0xFF)
        let readPw = passwords.effectiveReadOnlyBytes

        let retryBackoffsMs: [UInt64] = [150, 250, 350, 500]
        let isSim = transport is SimulatedThermochronTransport

        for attempt in 1...maxPageRetries {
            do {
                try await transport.matchROM(rom)
                let header: [UInt8] = [0x69, ta1, ta2]
                try await transport.writeBytes(header + readPw)
                let response = try await transport.readBytes(count: 34)
                guard response.count == 34 else {
                    throw OneWireError.crcMismatch(page: page, attempt: attempt)
                }
                let data = Array(response[0..<32])
                let crcBytes = Array(response[32..<34])
                if OneWireCRC.verifyInvertedCRC16(data: header + data, crcBytes: crcBytes) {
                    return data
                }
                throw OneWireError.crcMismatch(page: page, attempt: attempt)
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

    public func readStatus() async throws -> DS1923Status {
        let page16 = try await readMemoryPage(page: 16)
        let page17 = try await readMemoryPage(page: 17)
        let regs = page16 + page17 // 0x0200..0x023F

        let rawRate = Int(regs[0x06]) | (Int(regs[0x07] & 0x3F) << 8)
        let tempAlarmCtrl = regs[0x10] // 0210h: b0=ETLA, b1=ETHA
        let rhAlarmCtrl = regs[0x11]   // 0211h: b0=EHLA, b1=EHHA
        let ctrl1 = regs[0x12]
        let missionCtrl = regs[0x13]
        let statusReg = regs[0x15]
        let ehss = (ctrl1 & 0x02) != 0
        let sampleRateSeconds = max(1, ehss ? rawRate : rawRate * 60)

        let deviceModel = ThermochronModel.fromDeviceConfigByte(regs[0x26])
        let tempLoggingEnabled = (missionCtrl & 0x01) != 0
        let humidityLoggingEnabled = deviceModel.supportsHumidity && (missionCtrl & 0x02) != 0
        let tempHighResolution = (missionCtrl & 0x04) != 0
        let humidityHighResolution = (missionCtrl & 0x08) != 0
        let rolloverEnabled = (missionCtrl & 0x10) != 0

        let startDelay = Int(regs[0x16]) | (Int(regs[0x17]) << 8) | (Int(regs[0x18]) << 16)
        let missionStart = decodeBCDDate(Array(regs[0x19..<0x1F]))
        let sampleCount = Int(regs[0x20]) | (Int(regs[0x21]) << 8) | (Int(regs[0x22]) << 16)
        let totalDeviceSamples = Int(regs[0x23]) | (Int(regs[0x24]) << 8) | (Int(regs[0x25]) << 16)

        let capacitySamples = DS1923DataLogLayout(
            tempEnabled: tempLoggingEnabled,
            humidityEnabled: humidityLoggingEnabled,
            tempHighRes: tempHighResolution,
            humidityHighRes: humidityHighResolution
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
            ? DS1923Calibration.rawTemperatureCelsius(lowByte: 0, highByte: regs[0x08], highResolution: false, offset: deviceModel.tempOffsetC)
            : nil
        let tempHighAlarm: Double? = (tempAlarmCtrl & 0x02) != 0
            ? DS1923Calibration.rawTemperatureCelsius(lowByte: 0, highByte: regs[0x09], highResolution: false, offset: deviceModel.tempOffsetC)
            : nil
        let rhLowAlarm: Double? = (deviceModel.supportsHumidity && (rhAlarmCtrl & 0x01) != 0)
            ? DS1923Calibration.rawHumidityPercent(lowByte: 0, highByte: regs[0x0A], highResolution: false)
            : nil
        let rhHighAlarm: Double? = (deviceModel.supportsHumidity && (rhAlarmCtrl & 0x02) != 0)
            ? DS1923Calibration.rawHumidityPercent(lowByte: 0, highByte: regs[0x0B], highResolution: false)
            : nil

        return DS1923Status(
            deviceModel: deviceModel,
            isMissionActive: (statusReg & 0x02) != 0,
            isWaitingForTemperatureAlarm: (statusReg & 0x10) != 0,
            isOscillatorEnabled: (ctrl1 & 0x01) != 0,
            isMemoryCleared: (statusReg & 0x08) != 0,
            rolloverEnabled: rolloverEnabled,
            sutaEnabled: (missionCtrl & 0x20) != 0,
            tempLoggingEnabled: tempLoggingEnabled,
            humidityLoggingEnabled: humidityLoggingEnabled,
            tempHighResolution: tempHighResolution,
            humidityHighResolution: humidityHighResolution,
            sampleRateSeconds: sampleRateSeconds,
            startDelayMinutes: startDelay,
            missionStartDate: missionStart,
            firstSampleTimestamp: firstSampleTimestamp,
            sampleCount: sampleCount,
            totalDeviceSamples: totalDeviceSamples,
            rolloverOccurred: rolloverOccurred,
            tempAlarmLow: tempLowAlarm,
            tempAlarmHigh: tempHighAlarm,
            humidityAlarmLow: rhLowAlarm,
            humidityAlarmHigh: rhHighAlarm
        )
    }

    public func readClockState() async throws -> (date: Date, isRunning: Bool) {
        let page16 = try await readMemoryPage(page: 16)
        let date = decodeBCDDate(Array(page16[0x00..<0x06])) ?? Date()
        let isRunning = (page16[0x12] & 0x01) != 0
        return (date, isRunning)
    }

    public func readClock() async throws -> Date {
        try await readClockState().date
    }

    public func readCalibration(model: ThermochronModel = .ds1923) async throws -> DS1923CalibrationData {
        let page18 = try await readMemoryPage(page: 18)
        return DS1923CalibrationData(page18: page18, offset: model.tempOffsetC, tr1: model.tempTr1)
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
        let calibration = try await readCalibration(model: status.deviceModel)

        let layout = DS1923DataLogLayout(
            tempEnabled: status.tempLoggingEnabled,
            humidityEnabled: status.humidityLoggingEnabled,
            tempHighRes: status.tempHighResolution,
            humidityHighRes: status.humidityHighResolution
        )
        let tempBytesPerSample = layout.tempBytesPerSample
        let rhBytesPerSample = layout.rhBytesPerSample

        guard (tempBytesPerSample + rhBytesPerSample) > 0, status.sampleCount > 0 else {
            progress?(1.0)
            return DS1923MissionData(rom: rom, status: status, calibration: calibration, samples: [])
        }

        let tempStartPage = layout.tempStartPage
        let rhStartPage = layout.rhStartPage
        let tempPartitionBytes = layout.tempPartitionBytes
        let rhPartitionBytes = layout.rhPartitionBytes

        let totalTempPages = status.tempLoggingEnabled ? min(tempPartitionBytes / 32, max(1, (status.sampleCount * tempBytesPerSample + 31) / 32)) : 0
        let totalRHPages = status.humidityLoggingEnabled ? min(rhPartitionBytes / 32, max(1, (status.sampleCount * rhBytesPerSample + 31) / 32)) : 0
        let totalPagesToRead = max(1, totalTempPages + totalRHPages)
        var pagesRead = 0

        var tempBuffer: [UInt8] = []
        if status.tempLoggingEnabled {
            tempBuffer.reserveCapacity(totalTempPages * 32)
            for idx in 0..<totalTempPages {
                let pageBytes = try await readMemoryPage(page: tempStartPage + idx)
                tempBuffer.append(contentsOf: pageBytes)
                pagesRead += 1
                progress?(Double(pagesRead) / Double(totalPagesToRead))
            }
        }

        var rhBuffer: [UInt8] = []
        if status.humidityLoggingEnabled {
            rhBuffer.reserveCapacity(totalRHPages * 32)
            for idx in 0..<totalRHPages {
                let pageBytes = try await readMemoryPage(page: rhStartPage + idx)
                rhBuffer.append(contentsOf: pageBytes)
                pagesRead += 1
                progress?(Double(pagesRead) / Double(totalPagesToRead))
            }
        }

        let capacitySamples = layout.capacitySamples

        let isRolledOver = status.rolloverEnabled && status.sampleCount > capacitySamples
        let actualCount = isRolledOver ? capacitySamples : min(status.sampleCount, capacitySamples)
        let baseDate = status.missionStartDate ?? Date()
        let firstSampleIndex = isRolledOver ? (status.sampleCount - capacitySamples) : 0

        func reorderRolledBuffer(_ buf: [UInt8], bytesPerSample: Int) -> [UInt8] {
            guard isRolledOver, !buf.isEmpty else { return buf }
            let startOffset = (status.sampleCount % capacitySamples) * bytesPerSample
            guard startOffset > 0 && startOffset < buf.count else { return buf }
            return Array(buf[startOffset...]) + Array(buf[..<startOffset])
        }

        let orderedTemp = reorderRolledBuffer(tempBuffer, bytesPerSample: tempBytesPerSample)
        let orderedRH = reorderRolledBuffer(rhBuffer, bytesPerSample: rhBytesPerSample)

        var samples: [DS1923Sample] = []
        samples.reserveCapacity(actualCount)

        for i in 0..<actualCount {
            var rawTemp: Double?
            var calTemp: Double?
            var rawRH: Double?

            if status.tempLoggingEnabled {
                let tOff = i * tempBytesPerSample
                if status.tempHighResolution, tOff + 1 < orderedTemp.count {
                    // Data-log memory stores 16-bit samples in Big-Endian [MSB, LSB] order
                    let t = DS1923Calibration.rawTemperatureCelsius(
                        lowByte: orderedTemp[tOff + 1],
                        highByte: orderedTemp[tOff],
                        highResolution: true,
                        offset: status.deviceModel.tempOffsetC
                    )
                    rawTemp = t
                    calTemp = calibration.correctTemperature(t)
                } else if !status.tempHighResolution, tOff < orderedTemp.count {
                    let t = DS1923Calibration.rawTemperatureCelsius(
                        lowByte: 0,
                        highByte: orderedTemp[tOff],
                        highResolution: false,
                        offset: status.deviceModel.tempOffsetC
                    )
                    rawTemp = t
                    calTemp = calibration.correctTemperature(t)
                }
            }

            if status.humidityLoggingEnabled {
                let hOff = i * rhBytesPerSample
                if status.humidityHighResolution, hOff + 1 < orderedRH.count {
                    rawRH = DS1923Calibration.rawHumidityPercent(
                        lowByte: orderedRH[hOff + 1],
                        highByte: orderedRH[hOff],
                        highResolution: true
                    )
                } else if !status.humidityHighResolution, hOff < orderedRH.count {
                    rawRH = DS1923Calibration.rawHumidityPercent(
                        lowByte: 0,
                        highByte: orderedRH[hOff],
                        highResolution: false
                    )
                }
            }

            let timestamp = baseDate.addingTimeInterval(Double((firstSampleIndex + i) * status.sampleRateSeconds))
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
        // Datasheet p.19/p.34: a conversion with the RTC oscillator stopped leaves the DS1923 in an unrecoverable state.
        if !status.isOscillatorEnabled {
            throw OneWireError.unsupportedOperation(
                "The iButton clock is halted. Use Sync Clock first — a conversion with the oscillator stopped can permanently lock the DS1923 (datasheet p.19)."
            )
        }
        let calibration = try await readCalibration(model: status.deviceModel)
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x55, 0xFF])
        try await transport.strongPullup(milliseconds: 750)

        let page16 = try await readMemoryPage(page: 16)
        let rawT = DS1923Calibration.rawTemperatureCelsius(
            lowByte: page16[0x0C],
            highByte: page16[0x0D],
            highResolution: true,
            offset: status.deviceModel.tempOffsetC
        )
        let calT = calibration.correctTemperature(rawT)
        let calRH: Double
        if status.deviceModel.supportsHumidity {
            let rawRH = DS1923Calibration.rawHumidityPercent(lowByte: page16[0x0E], highByte: page16[0x0F], highResolution: true)
            calRH = calibration.correctHumidity(rawRH)
        } else {
            calRH = 0.0
        }
        return DS1923RealTimeReading(timestamp: Date(), temperatureC: calT, humidityPercent: calRH)
    }

    public func syncClock(to date: Date = Date()) async throws {
        var page16 = try await readMemoryPage(page: 16)
        if (page16[0x15] & 0x02) != 0 {
            throw OneWireError.unsupportedOperation(
                "Cannot modify the Real-Time Clock while a mission is active. Stop the mission first (DS1923 register pages are write-protected during a mission)."
            )
        }
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.second, .minute, .hour, .day, .month, .year], from: date)
        func toBCD(_ v: Int) -> UInt8 { UInt8(((v / 10) << 4) | (v % 10)) }
        page16[0x00] = toBCD(c.second ?? 0)
        page16[0x01] = toBCD(c.minute ?? 0)
        page16[0x02] = toBCD(c.hour ?? 0)
        page16[0x03] = toBCD(c.day ?? 1)
        let year = c.year ?? 2026
        page16[0x04] = toBCD(c.month ?? 1) | (year >= 2100 ? 0x80 : 0x00)
        page16[0x05] = toBCD(year % 100)
        page16[0x12] |= 0x01
        try await writeRegisterPage(page: 16, bytes: page16)

        // Verify the iButton really accepted the write (Copy Scratchpad gives no direct error).
        let state = try await readClockState()
        guard state.isRunning else {
            throw OneWireError.unsupportedOperation(
                "The iButton did not accept the clock synchronization (oscillator is still halted). Re-seat the iButton on the probe and try again."
            )
        }
    }

    public func haltClock() async throws {
        var page16 = try await readMemoryPage(page: 16)
        if (page16[0x15] & 0x02) != 0 {
            throw OneWireError.unsupportedOperation(
                "Cannot modify the Real-Time Clock while a mission is active. Stop the mission first (DS1923 register pages are write-protected during a mission)."
            )
        }
        page16[0x12] &= ~0x01
        try await writeRegisterPage(page: 16, bytes: page16)
    }

    public func readPasswordStatus() async throws -> DS1923PasswordStatus {
        let page17 = try await readMemoryPage(page: 17)
        // Register 0x0227 (page 17 offset 0x07): EPW == 0xAA enables both RO and FA password checking
        let epwEnabled = page17[0x07] == 0xAA
        return DS1923PasswordStatus(
            hasReadOnlyPassword: epwEnabled,
            hasFullAccessPassword: epwEnabled,
            isSoftwareReadOnlySet: passwords.isSoftwareReadOnlySet,
            isSoftwareFullAccessSet: passwords.isSoftwareFullAccessSet,
            isPasswordProtectionEnabled: epwEnabled
        )
    }

    public func setDevicePasswords(readOnly: [UInt8], fullAccess: [UInt8]) async throws {
        guard readOnly.count == 8, fullAccess.count == 8 else {
            throw OneWireError.invalidConfiguration("Passwords must be exactly 8 bytes each.")
        }
        var page17 = try await readMemoryPage(page: 17)
        // 0x0228..0x022F (page 17 offsets 0x08..0x0F): Read-Only Password
        // 0x0230..0x0237 (page 17 offsets 0x10..0x17): Full-Access Password
        for i in 0..<8 {
            page17[0x08 + i] = readOnly[i]
            page17[0x10 + i] = fullAccess[i]
        }
        try await writeRegisterPage(page: 17, bytes: page17)
    }

    public func setPasswordProtectionEnabled(_ enabled: Bool) async throws {
        var page17 = try await readMemoryPage(page: 17)
        // Register 0x0227 (page 17 offset 0x07): 0xAA = enabled, any other value (0x00) = disabled
        page17[0x07] = enabled ? 0xAA : 0x00
        try await writeRegisterPage(page: 17, bytes: page17)
    }

    public func writeUserMemoryPage(page: Int, bytes: [UInt8]) async throws {
        guard (0...15).contains(page) else {
            throw OneWireError.unsupportedOperation("Direct page writes are restricted to User Data Memory (Pages 0–15).")
        }
        guard bytes.count == 32 else {
            throw OneWireError.invalidConfiguration("Expected 32 bytes for page \(page).")
        }
        try await writeRegisterPage(page: page, bytes: bytes)
    }

    public func readScratchpad() async throws -> [UInt8] {
        try await transport.matchROM(rom)
        try await transport.writeBytes([0xAA])
        let raw = try await transport.readBytes(count: 35)
        return Array(raw.dropFirst(3).prefix(32))
    }

    public func stopMission() async throws {
        // Datasheet Table 3: Stop Mission (0x33) can be preempted by internal logging/ADC activity.
        // Verify MIP == 0 after issuing 0x33 and retry with 500ms spacing if still set.
        let isSim = transport is SimulatedThermochronTransport
        for attempt in 1...4 {
            try await transport.matchROM(rom)
            try await transport.writeBytes([0x33] + passwords.effectiveFullAccessBytes + [0xFF])
            if let page16 = try? await readMemoryPage(page: 16), (page16[0x15] & 0x02) == 0 {
                return
            }
            if attempt < 4 && !isSim {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        throw OneWireError.unsupportedOperation("Failed to stop active mission (MIP bit remained set after 4 attempts). Re-seat the iButton and try again.")
    }

    public func clearMemory() async throws {
        try await transport.matchROM(rom)
        try await transport.writeBytes([0x96] + passwords.effectiveFullAccessBytes + [0xFF])
        try await transport.strongPullup(milliseconds: 100)
    }

    public func startMission(config: DS1923MissionConfig) async throws {
        let currentStatus = try await readStatus()
        let model = currentStatus.deviceModel
        let enableHumidity = model.supportsHumidity && config.enableHumidity
        guard config.enableTemperature || enableHumidity else {
            throw OneWireError.invalidConfiguration("At least one channel (Temperature or Humidity) must be enabled.")
        }
        let effectiveRateSeconds = config.useOneSecondTest ? 1 : config.sampleRateSeconds
        guard effectiveRateSeconds >= 1 && effectiveRateSeconds <= 65535 else {
            throw OneWireError.invalidConfiguration("Sample rate must be between 1 and 65535 seconds.")
        }

        try await stopMission()
        try await clearMemory()

        try await syncClock(to: Date())

        var page16 = try await readMemoryPage(page: 16)
        let useSeconds = (effectiveRateSeconds % 60 != 0) || (effectiveRateSeconds < 60)
        let encodedRate = useSeconds ? effectiveRateSeconds : (effectiveRateSeconds / 60)
        page16[0x06] = UInt8(encodedRate & 0xFF)
        page16[0x07] = UInt8((encodedRate >> 8) & 0x3F)
        page16[0x08] = UInt8(clamping: Int(round((config.tempLowAlarmC + model.tempOffsetC) * 2.0)))
        page16[0x09] = UInt8(clamping: Int(round((config.tempHighAlarmC + model.tempOffsetC) * 2.0)))
        page16[0x0A] = UInt8(clamping: Int(round(((config.humidityLowAlarmRH * 0.0307 + 0.958) / 5.02) * 256.0)))
        page16[0x0B] = UInt8(clamping: Int(round(((config.humidityHighAlarmRH * 0.0307 + 0.958) / 5.02) * 256.0)))
        page16[0x10] = (config.enableTemperature && config.enableTempAlarms) ? 0x03 : 0x00
        page16[0x11] = (enableHumidity && config.enableHumidityAlarms) ? 0x03 : 0x00
        page16[0x12] |= 0x01 // EOSC = 1
        if useSeconds {
            page16[0x12] |= 0x02 // EHSS = 1 (seconds)
        } else {
            page16[0x12] &= ~0x02 // EHSS = 0 (minutes)
        }

        var missionCtrl: UInt8 = 0
        if config.enableTemperature { missionCtrl |= 0x01 }
        if enableHumidity { missionCtrl |= 0x02 }
        if config.temperatureResolution == .high11Or12Bit { missionCtrl |= 0x04 }
        if enableHumidity && config.humidityResolution == .high11Or12Bit { missionCtrl |= 0x08 }
        if config.enableRollover { missionCtrl |= 0x10 }
        if config.enableSUTA { missionCtrl |= 0x20 }
        page16[0x13] = missionCtrl

        page16[0x16] = UInt8(config.startDelayMinutes & 0xFF)
        page16[0x17] = UInt8((config.startDelayMinutes >> 8) & 0xFF)
        page16[0x18] = UInt8((config.startDelayMinutes >> 16) & 0xFF)

        try await writeRegisterPage(page: 16, bytes: page16)

        // Verify the configuration landed before arming the mission.
        let check = try await readMemoryPage(page: 16)
        guard (check[0x12] & 0x01) != 0, (check[0x13] & 0x3F) == (missionCtrl & 0x3F) else {
            throw OneWireError.unsupportedOperation(
                "The iButton did not accept the mission configuration or the clock is still halted. The mission was NOT started. Re-seat the iButton and try again."
            )
        }

        try await transport.matchROM(rom)
        try await transport.writeBytes([0xCC] + passwords.effectiveFullAccessBytes + [0xFF])
    }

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
        try await transport.writeBytes([0x99, ta1, ta2, es] + passwords.effectiveFullAccessBytes)
        try await transport.strongPullup(milliseconds: 50)
    }

    private func decodeBCDDate(_ bytes: [UInt8]) -> Date? {
        guard bytes.count >= 6 else { return nil }
        func fromBCD(_ b: UInt8) -> Int { Int((b >> 4) * 10 + (b & 0x0F)) }
        var comps = DateComponents()
        comps.second = fromBCD(bytes[0] & 0x7F)
        comps.minute = fromBCD(bytes[1] & 0x7F)
        let hrByte = bytes[2]
        if (hrByte & 0x40) != 0 {
            // 12-hour mode
            var hr = fromBCD(hrByte & 0x1F)
            let isPM = (hrByte & 0x20) != 0
            if hr == 12 { hr = isPM ? 12 : 0 } else if isPM { hr += 12 }
            comps.hour = hr
        } else {
            comps.hour = fromBCD(hrByte & 0x3F)
        }
        comps.day = fromBCD(bytes[3] & 0x3F)
        let monthByte = bytes[4]
        comps.month = fromBCD(monthByte & 0x1F)
        let centuryBase = (monthByte & 0x80) != 0 ? 2100 : 2000
        comps.year = centuryBase + fromBCD(bytes[5])
        return Calendar(identifier: .gregorian).date(from: comps)
    }
}
