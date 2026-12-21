import XCTest
@testable import OneWireCore

final class DS1923PasswordTests: XCTestCase {
    func testDefaultPasswordFallbackAndParsing() throws {
        let def = DS1923PasswordConfig.default
        XCTAssertEqual(def.effectiveReadOnlyBytes, [UInt8](repeating: 0xFF, count: 8))
        XCTAssertEqual(def.effectiveFullAccessBytes, [UInt8](repeating: 0xFF, count: 8))
        XCTAssertFalse(def.isSoftwareReadOnlySet)
        XCTAssertFalse(def.isSoftwareFullAccessSet)

        let parsedHex = try DS1923PasswordConfig.parsePassword("0102030405060708")
        XCTAssertEqual(parsedHex, [1, 2, 3, 4, 5, 6, 7, 8])

        let parsedAscii = try DS1923PasswordConfig.parsePassword("MySecret")
        XCTAssertEqual(parsedAscii, Array("MySecret".utf8))

        let cfg = DS1923PasswordConfig(readOnlyPassword: parsedHex, fullAccessPassword: parsedAscii)
        XCTAssertTrue(cfg.isSoftwareReadOnlySet)
        XCTAssertTrue(cfg.isSoftwareFullAccessSet)
        XCTAssertEqual(cfg.effectiveReadOnlyBytes, parsedHex)
        XCTAssertEqual(cfg.effectiveFullAccessBytes, parsedAscii)
    }

    func testReadPasswordStatusFromSimulatedDevice() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)
        let pwStatus = try await driver.readPasswordStatus()
        XCTAssertFalse(pwStatus.hasReadOnlyPassword)
        XCTAssertFalse(pwStatus.hasFullAccessPassword)
        XCTAssertFalse(pwStatus.isSoftwareReadOnlySet)
        XCTAssertFalse(pwStatus.isSoftwareFullAccessSet)

        // EPW at 0x0227 == 0xAA enables password protection
        sim.memory[0x0227] = 0xAA
        let enabledStatus = try await driver.readPasswordStatus()
        XCTAssertTrue(enabledStatus.hasReadOnlyPassword)
        XCTAssertTrue(enabledStatus.hasFullAccessPassword)
        XCTAssertTrue(enabledStatus.isPasswordProtectionEnabled)
    }
}
