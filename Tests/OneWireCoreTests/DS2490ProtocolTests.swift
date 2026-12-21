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

        let searchNormal = DS2490SetupPacket.commSearchAccess(alarmingOnly: false)
        XCTAssertEqual(searchNormal.request, 0x01)
        XCTAssertEqual(searchNormal.value, 0x44F7) // COMM_SEARCH_ACCESS (0x00F4) | IM | F | RST | SM | RTS
        XCTAssertEqual(searchNormal.index, 0x01F0) // maxDevices=1, Normal Search ROM (0xF0)

        let searchAlarm = DS2490SetupPacket.commSearchAccess(alarmingOnly: true)
        XCTAssertEqual(searchAlarm.request, 0x01)
        XCTAssertEqual(searchAlarm.value, 0x44F7)
        XCTAssertEqual(searchAlarm.index, 0x01EC) // maxDevices=1, Alarming Search ROM (0xEC)

        let setDuration = DS2490SetupPacket.commSetDuration(spu: true, durationUnits: 4)
        XCTAssertEqual(setDuration.request, 0x01)
        XCTAssertEqual(setDuration.value, 0x0013) // COMM_SET_DURATION (0x0012) | IM (0x0001)
        XCTAssertEqual(setDuration.index, 0x0004) // 4 * 16ms in wIndex, no data stage
    }

    func testStatusRegisterParsing() throws {
        var raw = [UInt8](repeating: 0, count: 17)
        raw[0] = 0x01 // SPU enable
        raw[1] = 0x00 // standard speed
        raw[8] = 0x20 // IDLE flag (bit 5)
        raw[11] = 0x00 // commCmdBufferCount
        raw[12] = 0x00 // dataOutBufferCount
        raw[13] = 0x20 // 32 bytes in dataInBuffer
        raw[16] = 0xA5 // RR_DETECT

        let status = try DS2490Status(bytes: raw)
        XCTAssertTrue(status.isIdle)
        XCTAssertFalse(status.isHalted)
        XCTAssertEqual(status.dataInBufferCount, 32)
        XCTAssertEqual(status.resultCodes, [0xA5])
        XCTAssertTrue(status.hasPresencePulse)

        raw[16] = 0x01 // RR_NRS
        XCTAssertFalse(try DS2490Status(bytes: raw).hasPresencePulse)

        raw[16] = 0x02 // RR_SH
        XCTAssertFalse(try DS2490Status(bytes: raw).hasPresencePulse)
    }
}
