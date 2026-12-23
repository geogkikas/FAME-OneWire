import XCTest
@testable import OneWireCore

private final class SimulatedDS1921Transport: OneWireTransport, @unchecked Sendable {
    var memory = [UInt8](repeating: 0, count: 0x2000)
    var scratchpad = [UInt8](repeating: 0, count: 32)
    var ta1: UInt8 = 0
    var ta2: UInt8 = 0
    var es: UInt8 = 0x1F
    var isConnected: Bool = false
    let rom: ROMAddress

    private var readQueue: [UInt8] = []

    var adapterLabel: String { "Simulated DS1921" }

    init(rom: ROMAddress) {
        self.rom = rom
        // Default: active mission, 5 min rate, oscillator running, 2 samples
        memory[0x020D] = 5
        memory[0x020E] = 0x00 // EOSC = 0 (running)
        memory[0x0214] = 0x20 // MIP = 1
        memory[0x0215] = 0x30 // min 30
        memory[0x0216] = 0x14 // hr 14
        memory[0x0217] = 0x23 // day 23
        memory[0x0218] = 0x12 // month 12
        memory[0x0219] = 0x26 // year 26
        memory[0x021A] = 0x02 // sampleCount = 2
        memory[0x021D] = 0x64 // totalDeviceSamples = 100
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
        case 0xF0 where bytes.count >= 3:
            let addr = Int(bytes[1]) | (Int(bytes[2]) << 8)
            let end = min(memory.count, addr + 32)
            readQueue = Array(memory[addr..<end])
        case 0x0F where bytes.count >= 3:
            ta1 = bytes[1]
            ta2 = bytes[2]
            let payload = Array(bytes.dropFirst(3))
            for i in 0..<min(32, payload.count) { scratchpad[i] = payload[i] }
            es = UInt8((payload.count - 1) & 0x1F)
        case 0xAA:
            readQueue = [ta1, ta2, es] + scratchpad
        case 0x55 where bytes.count >= 4:
            let addr = Int(bytes[1]) | (Int(bytes[2]) << 8)
            for i in 0..<32 where (addr + i) < memory.count {
                memory[addr + i] = scratchpad[i]
            }
            if addr == 0x0200 {
                let rate = memory[0x020D]
                let em = (memory[0x020E] & 0x10) != 0
                if rate > 0 && !em {
                    memory[0x0214] |= 0x20
                    memory[0x0214] &= ~0x40
                } else {
                    memory[0x0214] &= ~0x20
                }
            }
        case 0x3C:
            memory[0x021A] = 0
            memory[0x021B] = 0
            memory[0x021C] = 0
            memory[0x0214] |= 0x40 // MEMCLR = 1
            memory[0x0214] &= ~0x20
        case 0x44:
            // Convert T -> store sample at 0x0211
            break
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

final class DS1921DriverTests: XCTestCase {
    private func makeDS1921ROM(rangeCode: UInt16) throws -> ROMAddress {
        // 12-bit code lives in wireBytes[5] upper nibble and wireBytes[6]
        let b5 = UInt8((rangeCode & 0x0F) << 4)
        let b6 = UInt8((rangeCode >> 4) & 0xFF)
        var raw: [UInt8] = [0x21, 0x01, 0x02, 0x03, 0x04, b5, b6]
        raw.append(OneWireCRC.crc8(raw))
        return try ROMAddress(wireBytes: raw)
    }

    func testDS1921ModelDetectionAndTemperatureFormulas() throws {
        let romG = try makeDS1921ROM(rangeCode: 0x000)
        let romH = try makeDS1921ROM(rangeCode: 0x4F2)
        let romZ = try makeDS1921ROM(rangeCode: 0x3B2)

        XCTAssertEqual(ThermochronModel.fromDS1921ROM(romG), .ds1921G)
        XCTAssertEqual(ThermochronModel.fromDS1921ROM(romH), .ds1921H)
        XCTAssertEqual(ThermochronModel.fromDS1921ROM(romZ), .ds1921Z)
        XCTAssertEqual(romH.partName, "DS1921H")
        XCTAssertEqual(romZ.partName, "DS1921Z")

        // DS1921G: T/2 - 40 -> raw 120 = 20.0 °C
        XCTAssertEqual(ThermochronModel.ds1921G.decodeDS1921Temperature(120), 20.0, accuracy: 0.001)
        XCTAssertEqual(ThermochronModel.ds1921G.encodeDS1921Temperature(20.0), 120)

        // DS1921H: T/8 + 14.5 -> raw 176 = 36.5 °C
        XCTAssertEqual(ThermochronModel.ds1921H.decodeDS1921Temperature(176), 36.5, accuracy: 0.001)
        XCTAssertEqual(ThermochronModel.ds1921H.encodeDS1921Temperature(36.5), 176)

        // DS1921Z: T/8 - 5.5 -> raw 164 = 15.0 °C
        XCTAssertEqual(ThermochronModel.ds1921Z.decodeDS1921Temperature(164), 15.0, accuracy: 0.001)
        XCTAssertEqual(ThermochronModel.ds1921Z.encodeDS1921Temperature(15.0), 164)
    }

    func testDS1921ReadMissionDataAndRollover() async throws {
        let rom = try makeDS1921ROM(rangeCode: 0x4F2) // DS1921H
        let sim = SimulatedDS1921Transport(rom: rom)
        try await sim.open()
        let driver = DS1921Driver(transport: sim, rom: rom)

        // Seed 2050 samples with rollover enabled -> oldest 2 overwritten
        sim.memory[0x020E] = 0x08 // RO = 1, EOSC = 0
        sim.memory[0x021A] = UInt8(2050 & 0xFF)
        sim.memory[0x021B] = UInt8((2050 >> 8) & 0xFF)
        sim.memory[0x021C] = 0x00

        for i in 0..<2048 {
            sim.memory[0x1000 + i] = 160 // 34.5 °C
        }
        // Index 2 (2050 % 2048 = 2) is now the oldest sample
        sim.memory[0x1000 + 2] = 168 // 35.5 °C

        let mission = try await driver.readMissionData()
        XCTAssertEqual(mission.status.deviceModel, .ds1921H)
        XCTAssertTrue(mission.status.rolloverOccurred)
        XCTAssertEqual(mission.samples.count, 2048)
        XCTAssertEqual(mission.samples[0].index, 2)
        XCTAssertEqual(mission.samples[0].calibratedTemperatureC ?? 0, 35.5, accuracy: 0.001)

        // Verify 1-sheet XLSX export works for DS1921H
        let xlsx = XLSXTemplateExporter.exportTemplateWorkbook(data: mission, unit: .celsius)
        let text = String(decoding: xlsx, as: UTF8.self)
        XCTAssertTrue(text.contains("1-Wire/iButton Part Number: DS1921H"))
        XCTAssertFalse(text.contains("xl/worksheets/sheet2.xml"))
    }

    func testDS1921StartStopHaltAndForceConversion() async throws {
        let rom = try makeDS1921ROM(rangeCode: 0x000) // DS1921G
        let sim = SimulatedDS1921Transport(rom: rom)
        try await sim.open()
        let driver = DS1921Driver(transport: sim, rom: rom)

        var cfg = DS1923MissionConfig()
        cfg.sampleRateSeconds = 600 // 10 min
        cfg.enableRollover = true
        cfg.enableTempAlarms = true
        cfg.tempLowAlarmC = 10.0
        cfg.tempHighAlarmC = 40.0

        try await driver.startMission(config: cfg)
        let started = try await driver.readStatus()
        XCTAssertTrue(started.isMissionActive)
        XCTAssertEqual(started.sampleRateSeconds, 600)
        XCTAssertEqual(started.tempAlarmLow ?? -999, 10.0, accuracy: 0.5)
        XCTAssertEqual(started.tempAlarmHigh ?? -999, 40.0, accuracy: 0.5)

        try await driver.stopMission()
        let stopped = try await driver.readStatus()
        XCTAssertFalse(stopped.isMissionActive)

        sim.memory[0x0211] = 130 // 25.0 °C
        let reading = try await driver.forceConversion()
        XCTAssertEqual(reading.temperatureC, 25.0, accuracy: 0.001)

        try await driver.haltClock()
        let halted = try await driver.readClockState()
        XCTAssertFalse(halted.isRunning)
    }
}
