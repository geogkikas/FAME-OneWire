import XCTest
@testable import OneWireCore

private final class SimulatedDS1925Transport: OneWireTransport, @unchecked Sendable {
    var memory = [UInt8](repeating: 0, count: 0x20000) // 128 KB
    var scratchpad = [UInt8](repeating: 0, count: 32)
    var ta1: UInt8 = 0
    var ta2: UInt8 = 0
    var es: UInt8 = 0x1F
    var isConnected: Bool = false
    let rom: ROMAddress

    private var readQueue: [UInt8] = []

    var adapterLabel: String { "Simulated DS1925" }

    init(rom: ROMAddress) {
        self.rom = rom
        // Default: active mission, 60s rate, EOSC = 1, EHSS = 1
        let epoch: UInt32 = 1_780_000_000
        memory[0x0200] = UInt8(epoch & 0xFF)
        memory[0x0201] = UInt8((epoch >> 8) & 0xFF)
        memory[0x0202] = UInt8((epoch >> 16) & 0xFF)
        memory[0x0203] = UInt8((epoch >> 24) & 0xFF)

        memory[0x0206] = 60
        memory[0x0212] = 0x03 // EOSC=1, EHSS=1
        memory[0x0213] = 0x05 // Temp enable + 16-bit high-res
        memory[0x0215] = 0x02 // MIP = 1
        memory[0x0219] = UInt8(epoch & 0xFF)
        memory[0x021A] = UInt8((epoch >> 8) & 0xFF)
        memory[0x021B] = UInt8((epoch >> 16) & 0xFF)
        memory[0x021C] = UInt8((epoch >> 24) & 0xFF)
    }

    func open() async throws { isConnected = true }
    func close() async { isConnected = false }
    func resetBus() async throws -> Bool { true }
    func searchDevices(alarmingOnly: Bool) async throws -> [ROMAddress] { [rom] }
    func matchROM(_ rom: ROMAddress) async throws {}
    func strongPullup(milliseconds: Int) async throws {}

    func writeBytes(_ bytes: [UInt8]) async throws {
        guard let cmd = bytes.first else { return }
        switch cmd {
        case 0x0F where bytes.count >= 3:
            ta1 = bytes[1]
            ta2 = bytes[2]
            let payload = Array(bytes.dropFirst(3))
            for i in 0..<min(32, payload.count) { scratchpad[i] = payload[i] }
            es = UInt8((payload.count - 1) & 0x1F)
        case 0xAA:
            readQueue = [ta1, ta2, es] + scratchpad
        case 0x66 where bytes.count >= 3:
            let sub = bytes[2]
            switch sub {
            case 0x44 where bytes.count >= 6:
                let t1 = bytes[3]
                let t2 = bytes[4]
                let t3 = bytes[5]
                let addr = Int(t1) | (Int(t2) << 8) | (Int(t3) << 16)
                let end = min(memory.count, addr + 32)
                var page = Array(memory[addr..<end])
                if page.count < 32 { page.append(contentsOf: repeatElement(0, count: 32 - page.count)) }
                let crc = ~OneWireCRC.crc16([0x44, t1, t2, t3] + page)
                readQueue = page + [UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF)]
            case 0x99 where bytes.count >= 5:
                let addr = Int(bytes[3]) | (Int(bytes[4]) << 8)
                for i in 0..<32 where (addr + i) < memory.count {
                    memory[addr + i] = scratchpad[i]
                }
            case 0x33:
                memory[0x0215] &= ~0x02
            case 0x3C:
                memory[0x0220] = 0
                memory[0x0221] = 0
                memory[0x0222] = 0
                memory[0x0215] |= 0x08
                memory[0x0215] &= ~0x02
            case 0xCC:
                memory[0x0215] |= 0x02
                memory[0x0215] &= ~0x08
            case 0x55:
                break
            default:
                break
            }
        default:
            break
        }
    }

    func readBytes(count: Int) async throws -> [UInt8] {
        let slice = Array(readQueue.prefix(count))
        readQueue.removeFirst(min(count, readQueue.count))
        return slice
    }
}

final class DS1925DriverTests: XCTestCase {
    private func makeDS1925ROM() throws -> ROMAddress {
        var raw: [UInt8] = [0x53, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66]
        raw.append(OneWireCRC.crc8(raw))
        return try ROMAddress(wireBytes: raw)
    }

    func testDS1925TemperatureDecodingAndEpochRTC() {
        // 16-bit signed: +25.5 °C = 408 * 0.0625 = 0x0198
        XCTAssertEqual(DS1925Driver.decodeTemperature(lowByte: 0x98, highByte: 0x01, highResolution: true), 25.5, accuracy: 0.0001)
        // 16-bit signed negative: -10.25 °C = -164 * 0.0625 = 0xFF5C
        XCTAssertEqual(DS1925Driver.decodeTemperature(lowByte: 0x5C, highByte: 0xFF, highResolution: true), -10.25, accuracy: 0.0001)
        // 8-bit: raw 130 -> 130 * 0.5 - 40 = 25.0 °C
        XCTAssertEqual(DS1925Driver.decodeTemperature(lowByte: 0x00, highByte: 130, highResolution: false), 25.0, accuracy: 0.0001)

        let date = Date(timeIntervalSince1970: 1_780_000_123)
        let encoded = DS1925Driver.encodeEpochDate(date)
        let decoded = DS1925Driver.decodeEpochDate(encoded)
        XCTAssertEqual(decoded?.timeIntervalSince1970 ?? 0, 1_780_000_123, accuracy: 0.5)
    }

    func testDS1925HighCapacityRolloverAnd24BitAddressRead() async throws {
        let rom = try makeDS1925ROM()
        let sim = SimulatedDS1925Transport(rom: rom)
        try await sim.open()
        let driver = DS1925Driver(transport: sim, rom: rom)

        // 8-bit mode, 122,880 capacity, 122,882 samples with rollover -> 2 oldest overwritten
        sim.memory[0x0213] = 0x11 // Temp enable + rollover + 8-bit
        let count = 122_882
        sim.memory[0x0220] = UInt8(count & 0xFF)
        sim.memory[0x0221] = UInt8((count >> 8) & 0xFF)
        sim.memory[0x0222] = UInt8((count >> 16) & 0xFF)

        // Fill datalog with 20.0 °C (raw 120), set index 2 (oldest after rollover) to 25.0 °C (raw 130),
        // and write 30.0 °C (raw 140) past 0x10000 (at 0x10000, testing 24-bit addressing)
        for i in 0..<122_880 {
            sim.memory[0x1000 + i] = 120
        }
        sim.memory[0x1000 + 2] = 130
        sim.memory[0x10000] = 140 // 0x10000 - 0x1000 = 61440 (index 61440)

        let mission = try await driver.readMissionData()
        XCTAssertEqual(mission.status.deviceModel, .ds1925)
        XCTAssertEqual(mission.status.deviceModel.displayName, "DS1925")
        XCTAssertTrue(mission.status.rolloverOccurred)
        XCTAssertEqual(mission.samples.count, 122_880)
        XCTAssertEqual(mission.samples[0].index, 2)
        XCTAssertEqual(mission.samples[0].calibratedTemperatureC ?? 0, 25.0, accuracy: 0.001)
        // Index 61440 in memory becomes sample offset 61440 - 2 = 61438 after rollover reorder
        XCTAssertEqual(mission.samples[61438].calibratedTemperatureC ?? 0, 30.0, accuracy: 0.001)

        // Verify 1-sheet XLSX export metadata
        let xlsx = XLSXTemplateExporter.exportTemplateWorkbook(data: mission, unit: .celsius)
        let text = String(decoding: xlsx, as: UTF8.self)
        XCTAssertTrue(text.contains("1-Wire/iButton Part Number: DS1925"))
        XCTAssertFalse(text.contains("xl/worksheets/sheet2.xml"))
    }

    func testDS1925StartStopHaltAndForceConversion() async throws {
        let rom = try makeDS1925ROM()
        let sim = SimulatedDS1925Transport(rom: rom)
        try await sim.open()
        let driver = DS1925Driver(transport: sim, rom: rom)

        var cfg = DS1923MissionConfig()
        cfg.sampleRateSeconds = 120
        cfg.temperatureResolution = .high11Or12Bit
        cfg.enableTempAlarms = true
        cfg.tempLowAlarmC = 5.0
        cfg.tempHighAlarmC = 45.0

        try await driver.startMission(config: cfg)
        let started = try await driver.readStatus()
        XCTAssertTrue(started.isMissionActive)
        XCTAssertTrue(started.tempHighResolution)
        XCTAssertEqual(started.sampleRateSeconds, 120)
        XCTAssertEqual(cfg.maxSamples(for: .ds1925), 61_440)

        try await driver.stopMission()
        let stopped = try await driver.readStatus()
        XCTAssertFalse(stopped.isMissionActive)

        // Forced conversion: +22.5 °C = 360 * 0.0625 = 0x0168
        sim.memory[0x020D] = 0x01
        sim.memory[0x020C] = 0x68
        let reading = try await driver.forceConversion()
        XCTAssertEqual(reading.temperatureC, 22.5, accuracy: 0.001)

        try await driver.haltClock()
        let halted = try await driver.readClockState()
        XCTAssertFalse(halted.isRunning)
    }
}
