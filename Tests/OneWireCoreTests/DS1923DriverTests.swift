import XCTest
@testable import OneWireCore

final class DS1923DriverTests: XCTestCase {
    func testReadStatusClockCalibrationAndMissionData() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)

        let status = try await driver.readStatus()
        XCTAssertFalse(status.isMissionActive)
        XCTAssertEqual(status.sampleCount, 24)
        XCTAssertEqual(status.totalDeviceSamples, 1240)
        XCTAssertEqual(status.sampleRateSeconds, 600)
        XCTAssertTrue(status.isOscillatorEnabled)
        XCTAssertFalse(status.rolloverOccurred)
        XCTAssertEqual(status.firstSampleTimestamp, status.missionStartDate)

        let clock = try await driver.readClock()
        XCTAssertTrue(abs(clock.timeIntervalSinceNow) < 120)

        let cal = try await driver.readCalibration()
        XCTAssertEqual(cal.tr2, 0.0, accuracy: 0.05)
        XCTAssertEqual(cal.tr3, 50.0, accuracy: 0.05)

        let mission = try await driver.readMissionData()
        XCTAssertEqual(mission.samples.count, 24)
        XCTAssertEqual(mission.rom, sim.ds1923ROM)
    }

    func testTransientCRCFailureRecoversViaRetry() async throws {
        let sim = SimulatedDS1923Transport()
        sim.failReadAttemptsBeforeSuccess = 2
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)

        let mission = try await driver.readMissionData()
        XCTAssertEqual(mission.samples.count, 24)
    }

    func testContactLostMidDownloadAbortsCleanly() async throws {
        let sim = SimulatedDS1923Transport()
        sim.disconnectAtPage = 128
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)

        do {
            _ = try await driver.readMissionData()
            XCTFail("Expected contactLost error when probe disconnects at page 128")
        } catch let error as OneWireError {
            XCTAssertEqual(error, .contactLost(page: 128))
        }
    }

    func testForceConversionBlockedWhileMissionActive() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)

        // Mission initially inactive -> succeeds
        let reading = try await driver.forceConversion()
        XCTAssertEqual(reading.temperatureC, 23.25, accuracy: 0.2)
        XCTAssertEqual(reading.humidityPercent, 48.5, accuracy: 0.5)

        // Start mission -> forceConversion must throw missionActiveCannotForceConversion
        try await driver.startMission(config: DS1923MissionConfig())
        do {
            _ = try await driver.forceConversion()
            XCTFail("Expected missionActiveCannotForceConversion")
        } catch let error as OneWireError {
            XCTAssertEqual(error, .missionActiveCannotForceConversion)
        }

        // Stop mission + halt clock
        try await driver.stopMission()
        let statusAfterStop = try await driver.readStatus()
        XCTAssertFalse(statusAfterStop.isMissionActive)

        try await driver.haltClock()
        let statusAfterHalt = try await driver.readStatus()
        XCTAssertFalse(statusAfterHalt.isOscillatorEnabled)
    }

    func testSampleRateMinutesModeWhenEHSSIsZeroInControl1() async throws {
        let sim = SimulatedDS1923Transport()
        // Mirror live DS1923-F5# settings: rate=5, EHSS=0 (0x0212=0x01), missionCtrl=0xC7
        sim.memory[0x0206] = 0x05
        sim.memory[0x0207] = 0x00
        sim.memory[0x0212] = 0x01 // EOSC=1, EHSS=0 (minutes)
        sim.memory[0x0213] = 0xC7 // ETL=1, EHL=1, TLFS=1, HLFS=0
        // Enable temp low/high alarms in 0x0210 (ETLA=b0, ETHA=b1)
        sim.memory[0x0208] = 0x4E // (78/2 - 41) = -2.0 C
        sim.memory[0x0209] = 0xA2 // (162/2 - 41) = +40.0 C
        sim.memory[0x0210] = 0x03 // Temp Low & High alarms enabled
        sim.memory[0x0211] = 0xFC // Humidity alarms disabled (bits 2..7 always 1)
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)

        let status = try await driver.readStatus()
        XCTAssertEqual(status.sampleRateSeconds, 300)
        XCTAssertEqual(status.tempAlarmLow ?? -999, -2.0, accuracy: 0.01)
        XCTAssertEqual(status.tempAlarmHigh ?? -999, 40.0, accuracy: 0.01)
        XCTAssertNil(status.humidityAlarmLow)
        XCTAssertNil(status.humidityAlarmHigh)
    }

    func testStartMissionWritesAlarmsAndOneSecondTestMode() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)

        var config = DS1923MissionConfig()
        config.useOneSecondTest = true
        config.sampleRateSeconds = 600
        config.enableTempAlarms = true
        config.tempLowAlarmC = -5.0
        config.tempHighAlarmC = 45.0
        config.enableHumidityAlarms = true
        config.humidityLowAlarmRH = 25.0
        config.humidityHighAlarmRH = 85.0

        try await driver.startMission(config: config)
        let status = try await driver.readStatus()

        XCTAssertEqual(status.sampleRateSeconds, 1)
        XCTAssertEqual(status.tempAlarmLow ?? -999, -5.0, accuracy: 0.5)
        XCTAssertEqual(status.tempAlarmHigh ?? -999, 45.0, accuracy: 0.5)
        XCTAssertEqual(status.humidityAlarmLow ?? -999, 25.0, accuracy: 1.0)
        XCTAssertEqual(status.humidityAlarmHigh ?? -999, 85.0, accuracy: 1.0)
    }

    func testForceConversionAppliesFactoryHumidityCalibration() async throws {
        let sim = SimulatedDS1923Transport()
        func encodeRH(_ rh: Double) -> (UInt8, UInt8) {
            let word = Int(round(((rh * 0.0307) + 0.958) * 65536.0 / 5.02))
            return (UInt8((word >> 8) & 0xFF), UInt8(word & 0xFF))
        }
        let pts: [(Double, Double)] = [(20.0, 17.65), (60.0, 56.41), (90.0, 89.57)]
        for (idx, (hr, hc)) in pts.enumerated() {
            let (hrHi, hrLo) = encodeRH(hr)
            let (hcHi, hcLo) = encodeRH(hc)
            let base = 0x0248 + idx * 4
            sim.memory[base] = hrHi
            sim.memory[base + 1] = hrLo
            sim.memory[base + 2] = hcHi
            sim.memory[base + 3] = hcLo
        }
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)
        let cal = try await driver.readCalibration()
        let reading = try await driver.forceConversion()
        let rawRH = DS1923Calibration.rawHumidityPercent(
            lowByte: sim.memory[0x020E],
            highByte: sim.memory[0x020F],
            highResolution: true
        )
        XCTAssertEqual(reading.humidityPercent, cal.correctHumidity(rawRH), accuracy: 0.001)
        XCTAssertGreaterThan(abs(reading.humidityPercent - rawRH), 1.0)
    }

    func testStartMissionAlwaysSyncsClockEvenWhenHaltedAndFlagFalse() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let devices = try await sim.searchDevices(alarmingOnly: false)
        let rom = try XCTUnwrap(devices.first(where: { $0.familyCode == 0x41 }))
        let driver = DS1923Driver(transport: sim, rom: rom)

        try await driver.haltClock()
        sim.memory[0x0205] = 0x20 // Year 2020 (stale)
        let before = try await driver.readClockState()
        XCTAssertFalse(before.isRunning)

        var cfg = DS1923MissionConfig()
        cfg.synchronizeClock = false
        try await driver.startMission(config: cfg)

        let after = try await driver.readClockState()
        XCTAssertTrue(after.isRunning)
        XCTAssertLessThan(abs(after.date.timeIntervalSinceNow), 5.0)
    }

    func testForceConversionBlockedWhileClockHalted() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let devices = try await sim.searchDevices(alarmingOnly: false)
        let rom = try XCTUnwrap(devices.first(where: { $0.familyCode == 0x41 }))
        let driver = DS1923Driver(transport: sim, rom: rom)
        try await driver.stopMission()
        try await driver.haltClock()
        do {
            _ = try await driver.forceConversion()
            XCTFail("Expected forceConversion to throw while the RTC oscillator is halted")
        } catch let error as OneWireError {
            guard case .unsupportedOperation = error else {
                return XCTFail("Unexpected OneWireError: \(error)")
            }
        }
    }

    func testSyncAndHaltClockBlockedWhileMissionActive() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let devices = try await sim.searchDevices(alarmingOnly: false)
        let rom = try XCTUnwrap(devices.first(where: { $0.familyCode == 0x41 }))
        let driver = DS1923Driver(transport: sim, rom: rom)

        try await driver.startMission(config: DS1923MissionConfig())
        let activeStatus = try await driver.readStatus()
        XCTAssertTrue(activeStatus.isMissionActive)

        do {
            try await driver.syncClock(to: Date())
            XCTFail("Expected syncClock to throw while mission is active")
        } catch let error as OneWireError {
            guard case .unsupportedOperation = error else {
                return XCTFail("Unexpected OneWireError: \(error)")
            }
        }

        do {
            try await driver.haltClock()
            XCTFail("Expected haltClock to throw while mission is active")
        } catch let error as OneWireError {
            guard case .unsupportedOperation = error else {
                return XCTFail("Unexpected OneWireError: \(error)")
            }
        }

        try await driver.stopMission()
        try await driver.syncClock(to: Date())
        try await driver.haltClock()
        let afterHalt = try await driver.readClockState()
        XCTAssertFalse(afterHalt.isRunning)
    }

    func testSyncClockClearsCenturyBitFor2000To2099() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let devices = try await sim.searchDevices(alarmingOnly: false)
        let rom = try XCTUnwrap(devices.first(where: { $0.familyCode == 0x41 }))
        let driver = DS1923Driver(transport: sim, rom: rom)

        try await driver.stopMission()
        let cal = Calendar(identifier: .gregorian)
        let date2026 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 10, minute: 19, second: 1)))
        try await driver.syncClock(to: date2026)

        XCTAssertEqual(sim.memory[0x0204] & 0x80, 0x00, "CENT bit (0x80) must be 0 for years 2000-2099")
        let readBack = try await driver.readClock()
        XCTAssertEqual(cal.component(.year, from: readBack), 2026)

        sim.memory[0x0204] |= 0x80
        let read2126 = try await driver.readClock()
        XCTAssertEqual(cal.component(.year, from: read2126), 2126)
    }

    func testDeviceConfigByteDetectsDS1922LAndDS1922T() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let devices = try await sim.searchDevices(alarmingOnly: false)
        let rom = try XCTUnwrap(devices.first(where: { $0.familyCode == 0x41 }))
        let driver = DS1923Driver(transport: sim, rom: rom)

        // DS1922L (0x40)
        sim.memory[0x0226] = 0x40
        let statusL = try await driver.readStatus()
        XCTAssertEqual(statusL.deviceModel, .ds1922L)
        XCTAssertFalse(statusL.humidityLoggingEnabled)

        // DS1922T (0x60) uses Offset = 1.0 °C and forces humidity off
        sim.memory[0x0226] = 0x60
        var cfg = DS1923MissionConfig()
        cfg.sampleRateSeconds = 60
        cfg.startDelayMinutes = 0
        cfg.enableRollover = false
        cfg.enableSUTA = false
        cfg.enableTemperature = true
        cfg.enableHumidity = true
        cfg.temperatureResolution = .high11Or12Bit
        cfg.humidityResolution = .high11Or12Bit
        cfg.enableTempAlarms = true
        cfg.tempLowAlarmC = 10.0
        cfg.tempHighAlarmC = 80.0
        cfg.enableHumidityAlarms = true
        cfg.humidityLowAlarmRH = 20.0
        cfg.humidityHighAlarmRH = 80.0
        cfg.useOneSecondTest = false
        try await driver.startMission(config: cfg)

        let statusT = try await driver.readStatus()
        XCTAssertEqual(statusT.deviceModel, .ds1922T)
        XCTAssertFalse(statusT.humidityLoggingEnabled)
        XCTAssertEqual(sim.memory[0x0208], UInt8((10.0 + 1.0) * 2.0))
        XCTAssertEqual(sim.memory[0x0209], UInt8((80.0 + 1.0) * 2.0))
        XCTAssertEqual(sim.memory[0x0213] & 0x02, 0x00)
    }
}
