import XCTest
@testable import OneWireCore

final class DS2490ProtocolTests: XCTestCase {
    func testUSBEnumsAndEndpointsMatchDatasheet() {
        XCTAssertEqual(DS2490Constants.vendorID, 0x04FA)
        XCTAssertEqual(DS2490Constants.productID, 0x2490)
        XCTAssertEqual(DS2490Constants.altSetting, 3)
        XCTAssertEqual(DS2490Constants.endpointStatusIn, 0x81)
        XCTAssertEqual(DS2490Constants.endpointBulkOut, 0x02)
        XCTAssertEqual(DS2490Constants.endpointBulkIn, 0x83)
    }

    func testControlAndCommSetupPackets() {
        let reset = DS2490SetupPacket.control(.resetDevice)
        XCTAssertEqual(reset.requestType, 0x40)
        XCTAssertEqual(reset.request, 0x00)
        XCTAssertEqual(reset.value, 0x0000)

        let busReset = DS2490SetupPacket.commReset()
        XCTAssertEqual(busReset.requestType, 0x40)
        XCTAssertEqual(busReset.request, 0x01)
        XCTAssertEqual(busReset.value, 0x0043) // COMM_1_WIRE_RESET | F | IM

        let blockIO = DS2490SetupPacket.commBlockIO(length: 32)
        XCTAssertEqual(blockIO.request, 0x01)
        XCTAssertEqual(blockIO.value, 0x0075) // COMM_BLOCK_IO (0x0074) | IM (0x0001)
        XCTAssertEqual(blockIO.index, 32)

        let search = DS2490SetupPacket.commSearchAccess(alarmingOnly: true)
        XCTAssertEqual(search.request, 0x01)
        XCTAssertEqual(search.value, 0x00F5 | 0x0400) // Search + IM + RTS + SM (search)
        XCTAssertEqual(search.index, 0x00EC) // Alarming Search ROM
    }

    func testStatusRegisterParsing() throws {
        var raw = [UInt8](repeating: 0, count: 17)
        raw[0] = 0x01 // SPU enable
        raw[1] = 0x00 // standard speed
        raw[5] = 0x00 // dataOutBufferStatus
        raw[6] = 0x20 // 32 bytes in dataInBuffer
        raw[8] = 0x20 // IDLE flag (bit 5)
        raw[16] = 0x00 // presence detected

        let status = try DS2490Status(bytes: raw)
        XCTAssertTrue(status.isIdle)
        XCTAssertFalse(status.isHalted)
        XCTAssertEqual(status.dataInBufferCount, 32)
        XCTAssertEqual(status.resultCodes, [0x00])
    }
}
