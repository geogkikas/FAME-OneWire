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
        XCTAssertEqual(status.sampleRateSeconds, 600)
        XCTAssertTrue(status.isOscillatorEnabled)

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
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)

        let status = try await driver.readStatus()
        XCTAssertEqual(status.sampleRateSeconds, 300)
    }
}
