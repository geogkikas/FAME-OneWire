import XCTest
@testable import OneWireCore

final class OneWireBusTests: XCTestCase {
    func testCRC8MatchesDallasMaxim1WireVector() {
        // Official Maxim/Dallas Application Note 27 (AN27) 1-Wire CRC-8 vector:
        // Family 0x02, Serial 1C B8 01 00 00 00 -> CRC8 = 0xA2
        let payload: [UInt8] = [0x02, 0x1C, 0xB8, 0x01, 0x00, 0x00, 0x00]
        XCTAssertEqual(OneWireCRC.crc8(payload), 0xA2)
        XCTAssertEqual(OneWireCRC.crc8(payload + [0xA2]), 0x00)
    }

    func testCRC16InvertedVerification() {
        // Standard 1-Wire CRC-16/ARC over command + TA1 + TA2 + 32-byte page
        let data: [UInt8] = [0x69, 0x00, 0x02] + Array(repeating: 0xAA, count: 32)
        let crc = OneWireCRC.crc16(data)
        let inverted = ~crc
        let lo = UInt8(inverted & 0xFF)
        let hi = UInt8((inverted >> 8) & 0xFF)
        XCTAssertTrue(OneWireCRC.verifyInvertedCRC16(data: data, crcBytes: [lo, hi]))
        XCTAssertFalse(OneWireCRC.verifyInvertedCRC16(data: data, crcBytes: [lo ^ 0x01, hi]))
    }

    func testROMAddressParsingAndMetadata() throws {
        var adapterBytes: [UInt8] = [0x81, 0x88, 0xC9, 0x2C, 0x00, 0x00, 0x00]
        adapterBytes.append(OneWireCRC.crc8(adapterBytes))
        let rom = try ROMAddress(wireBytes: adapterBytes)
        XCTAssertEqual(rom.familyCode, 0x81)
        XCTAssertTrue(rom.isValidCRC)
        XCTAssertEqual(rom.partName, "DS1990A")
        let roundTrip = try ROMAddress(hexString: rom.hexString)
        XCTAssertEqual(roundTrip, rom)

        // Build a valid DS1923 (0x41) ROM
        var bytes: [UInt8] = [0x41, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC]
        bytes.append(OneWireCRC.crc8(bytes))
        let ds1923 = try ROMAddress(wireBytes: bytes)
        XCTAssertEqual(ds1923.familyCode, 0x41)
        XCTAssertEqual(ds1923.partName, "DS1922 / DS1923")
        XCTAssertTrue(ds1923.isValidCRC)
    }

    func testSimulatedTransportSearchAndPageReadWithRetry() async throws {
        let sim = SimulatedDS1923Transport()
        sim.failReadAttemptsBeforeSuccess = 2

        let normalDevices = try await sim.searchDevices(alarmingOnly: false)
        XCTAssertEqual(normalDevices.count, 2)
        XCTAssertTrue(normalDevices.contains(where: { $0.familyCode == 0x81 }))
        XCTAssertTrue(normalDevices.contains(where: { $0.familyCode == 0x41 }))

        let alarmingDevices = try await sim.searchDevices(alarmingOnly: true)
        XCTAssertTrue(alarmingDevices.isEmpty)
    }
}
