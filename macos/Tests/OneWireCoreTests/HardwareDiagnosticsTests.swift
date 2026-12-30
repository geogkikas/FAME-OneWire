import XCTest
@testable import OneWireCore

final class HardwareDiagnosticsTests: XCTestCase {
    func testReadOnlySnapshotWorksForAll8Models() async throws {
        for model in ThermochronModel.allCases {
            let sim = SimulatedThermochronTransport(model: model)
            try await sim.open()
            let driver: any ThermochronDriver
            switch sim.deviceROM.familyCode {
            case 0x21: driver = DS1921Driver(transport: sim, rom: sim.deviceROM)
            case 0x53: driver = DS1925Driver(transport: sim, rom: sim.deviceROM)
            default: driver = DS1923Driver(transport: sim, rom: sim.deviceROM)
            }

            let report = await HardwareDiagnosticRunner.run(
                driver: driver,
                transportName: "Sim",
                appVersion: "2.3.0-test",
                mode: .readOnly
            )
            XCTAssertEqual(report.schemaVersion, 1)
            XCTAssertEqual(report.detectedModel, model.displayName)
            XCTAssertNotNil(report.preSnapshot)
            XCTAssertFalse(report.preSnapshot?.rawPages.isEmpty ?? true)
            XCTAssertFalse(report.checks.contains { $0.status == .fail }, "Unexpected fail for \(model): \(report.summaryText())")
        }
    }

    func testActiveSelfTestAndReplayRoundTripForDS1922L() async throws {
        let sim = SimulatedThermochronTransport(model: .ds1922L)
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.deviceROM)

        let report = await HardwareDiagnosticRunner.run(
            driver: driver,
            transportName: "Sim",
            appVersion: "2.3.0-test",
            mode: .activeFull,
            waitOverrideSeconds: 0
        )
        XCTAssertEqual(report.detectedModel, "DS1922L")
        XCTAssertNotNil(report.preSnapshot)
        XCTAssertNotNil(report.postSnapshot)
        XCTAssertTrue(report.checks.contains { $0.id == "active_stop_halt" && $0.status == .pass })
        XCTAssertTrue(report.checks.contains { $0.id == "active_clear_memory" && $0.status == .pass })
        XCTAssertTrue(report.checks.contains { $0.id == "active_export_verify" && $0.status == .pass })
        XCTAssertTrue(report.checks.contains { $0.id == "active_lowres_mission" && $0.status == .pass })
        XCTAssertTrue(report.checks.contains { $0.id == "active_minute_delay_rollover" && $0.status == .pass })
        XCTAssertTrue(report.checks.contains { $0.id == "active_alarms_roundtrip" && $0.status == .pass })
        XCTAssertTrue(report.checks.contains { $0.id == "active_suta_wfta" && $0.status == .pass })

        let json = try report.toPrettyJSON()
        let decoded = try DiagnosticReport.fromJSON(json)
        let replay = try SimulatedThermochronTransport.fromDiagnosticReport(decoded)
        try await replay.open()
        XCTAssertEqual(replay.model, .ds1922L)
        XCTAssertEqual(replay.deviceROM, sim.deviceROM)
        let replayDriver = DS1923Driver(transport: replay, rom: replay.deviceROM)
        let status = try await replayDriver.readStatus()
        XCTAssertEqual(status.deviceModel, .ds1922L)
        XCTAssertEqual(status.sampleCount, report.preSnapshot?.sampleCount)
    }

    func testWftaFlagUsesBit4PerDatasheet() async throws {
        let sim = SimulatedThermochronTransport(model: .ds1922L)
        try await sim.open()
        // Bit 2 (0x04) must NOT trigger WFTA; bit 4 (0x10) MUST trigger WFTA.
        sim.memory[0x0215] = 0x04
        let driver = DS1923Driver(transport: sim, rom: sim.deviceROM)
        let s1 = try await driver.readStatus()
        XCTAssertFalse(s1.isWaitingForTemperatureAlarm)

        sim.memory[0x0215] = 0x10
        let s2 = try await driver.readStatus()
        XCTAssertTrue(s2.isWaitingForTemperatureAlarm)
    }
}
