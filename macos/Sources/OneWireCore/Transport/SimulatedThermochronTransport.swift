import Foundation

/// Full in-memory multi-sensor simulator covering all 8 supported iButton models:
/// - Family `0x41`: DS1923 (`0x20`), DS1922L (`0x40`), DS1922T (`0x60`), DS1922E (`0x80`)
/// - Family `0x21`: DS1921G (`0x000`), DS1921H (`0x4F2`), DS1921Z (`0x3B2`)
/// - Family `0x53`: DS1925 (122 KB, XPC `0x66`, 32-bit Epoch RTC)
public final class SimulatedThermochronTransport: OneWireTransport, @unchecked Sendable {
    public let model: ThermochronModel
    public let adapterLabel: String
    public private(set) var isConnected = false

    public let adapterIDROM: ROMAddress
    public let deviceROM: ROMAddress

    /// 128 KB backing memory (covers DS1921 2 KB, DS1922/DS1923 12 KB, and DS1925 122 KB).
    public var memory = [UInt8](repeating: 0x00, count: 0x20000)

    private var selectedROM: ROMAddress?
    private var scratchpad = [UInt8](repeating: 0x00, count: 32)
    private var scratchpadAddress: UInt16 = 0
    private var scratchpadLength: Int = 0
    private var rxBuffer: [UInt8] = []

    public init(model: ThermochronModel = .ds1923) {
        self.model = model
        self.adapterLabel = "DS9490 USB1 (Sim: \(model.displayName))"
        self.adapterIDROM = try! ROMAddress(hexString: "8F0000002CC98881")
        self.deviceROM = Self.makeROM(for: model)
        seedDefaultState()
    }

    private init(model: ThermochronModel, rom: ROMAddress, rawPages: [String: String], label: String) {
        self.model = model
        self.adapterLabel = label
        self.adapterIDROM = try! ROMAddress(hexString: "8F0000002CC98881")
        self.deviceROM = rom
        for (pageKey, hexStr) in rawPages {
            guard let page = Int(pageKey), page >= 0 else { continue }
            let bytes = Self.decodeHexBytes(hexStr)
            let base = page * 32
            for (i, b) in bytes.enumerated() where (base + i) < memory.count {
                memory[base + i] = b
            }
        }
    }

    /// Reconstructs an in-memory simulator directly from a real hardware `DiagnosticReport`.
    public static func fromDiagnosticReport(_ report: DiagnosticReport) throws -> SimulatedThermochronTransport {
        let rom: ROMAddress
        if !report.romWireBytesHex.isEmpty {
            let wire = decodeHexBytes(report.romWireBytesHex)
            rom = try ROMAddress(wireBytes: wire)
        } else {
            rom = try ROMAddress(hexString: report.romHex)
        }
        let rawPages = report.preSnapshot?.rawPages ?? report.postSnapshot?.rawPages ?? [:]
        let model: ThermochronModel
        switch rom.familyCode {
        case 0x21:
            model = ThermochronModel.fromDS1921ROM(rom)
        case 0x53:
            model = .ds1925
        default:
            if let p17Hex = rawPages["17"], decodeHexBytes(p17Hex).count > 0x06 {
                model = ThermochronModel.fromDeviceConfigByte(decodeHexBytes(p17Hex)[0x06])
            } else {
                model = .ds1923
            }
        }
        return SimulatedThermochronTransport(
            model: model,
            rom: rom,
            rawPages: rawPages,
            label: "Replay: \(model.displayName) (\(report.os))"
        )
    }

    private static func decodeHexBytes(_ hex: String) -> [UInt8] {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2, limitedBy: clean.endIndex) ?? clean.endIndex
            if next > idx, let b = UInt8(clean[idx..<next], radix: 16) {
                bytes.append(b)
            }
            idx = next
        }
        return bytes
    }

    public func open() async throws {
        isConnected = true
    }

    public func close() async {
        isConnected = false
    }

    public func resetBus() async throws -> Bool {
        selectedROM = nil
        rxBuffer.removeAll()
        return true
    }

    public func searchDevices(alarmingOnly: Bool) async throws -> [ROMAddress] {
        if alarmingOnly { return [] }
        return [adapterIDROM, deviceROM]
    }

    public func matchROM(_ rom: ROMAddress) async throws {
        selectedROM = rom
        rxBuffer.removeAll()
    }

    public func strongPullup(milliseconds: Int) async throws {}

    public func writeBytes(_ bytes: [UInt8]) async throws {
        guard !bytes.isEmpty, selectedROM == deviceROM else { return }

        if model.isDS1921 {
            handleDS1921Write(bytes)
        } else if model == .ds1925 {
            handleDS1925Write(bytes)
        } else {
            handleFamily41Write(bytes)
        }
    }

    public func readBytes(count: Int) async throws -> [UInt8] {
        let slice = Array(rxBuffer.prefix(count))
        rxBuffer.removeFirst(min(count, rxBuffer.count))
        return slice
    }

    // MARK: - ROM & Seed State

    private static func makeROM(for model: ThermochronModel) -> ROMAddress {
        var raw: [UInt8]
        switch model {
        case .ds1923:
            raw = [0x41, 0xA2, 0x5B, 0x19, 0x00, 0x00, 0x01]
        case .ds1922L:
            raw = [0x41, 0x22, 0x4C, 0x01, 0x00, 0x00, 0x02]
        case .ds1922T:
            raw = [0x41, 0x22, 0x54, 0x01, 0x00, 0x00, 0x03]
        case .ds1922E:
            raw = [0x41, 0x22, 0x45, 0x01, 0x00, 0x00, 0x04]
        case .ds1921G:
            raw = [0x21, 0x21, 0x47, 0x01, 0x00, 0x00, 0x00]
        case .ds1921H:
            // 12-bit range code 0x4F2 -> wireBytes[5] upper nibble = 0x20, wireBytes[6] = 0x4F
            raw = [0x21, 0x21, 0x48, 0x01, 0x00, 0x20, 0x4F]
        case .ds1921Z:
            // 12-bit range code 0x3B2 -> wireBytes[5] upper nibble = 0x20, wireBytes[6] = 0x3B
            raw = [0x21, 0x21, 0x5A, 0x01, 0x00, 0x20, 0x3B]
        case .ds1925:
            raw = [0x53, 0x25, 0x01, 0x02, 0x03, 0x04, 0x05]
        }
        raw.append(OneWireCRC.crc8(raw))
        return try! ROMAddress(wireBytes: raw)
    }

    private func seedDefaultState() {
        let now = Date()
        let start = now.addingTimeInterval(-4 * 3600)
        let sampleCount = 24

        if model.isDS1921 {
            seedDS1921(now: now, start: start, sampleCount: sampleCount)
        } else if model == .ds1925 {
            seedDS1925(now: now, start: start, sampleCount: sampleCount)
        } else {
            seedFamily41(now: now, start: start, sampleCount: sampleCount)
        }
    }

    private func seedFamily41(now: Date, start: Date, sampleCount: Int) {
        let cal = Calendar(identifier: .gregorian)
        func toBCD(_ v: Int) -> UInt8 { UInt8(((v / 10) << 4) | (v % 10)) }

        let nComps = cal.dateComponents([.second, .minute, .hour, .weekday, .day, .month, .year], from: now)
        memory[0x0200] = toBCD(nComps.second ?? 0)
        memory[0x0201] = toBCD(nComps.minute ?? 0)
        memory[0x0202] = toBCD(nComps.hour ?? 12)
        memory[0x0203] = toBCD(nComps.weekday ?? 1)
        memory[0x0204] = toBCD(nComps.day ?? 1)
        let nYear = nComps.year ?? 2026
        memory[0x0205] = toBCD(nComps.month ?? 1) | (nYear >= 2100 ? 0x80 : 0x00)
        memory[0x0206] = toBCD(nYear % 100) // overlaps 0x0206 on DS1923 Page 16; rate below overwrites 0x0206..0x0207 as on real DS1923
        memory[0x0206] = 10 // 10 minutes
        memory[0x0207] = 0x00
        memory[0x0212] = 0x01 // EOSC = 1
        memory[0x0213] = model.supportsHumidity ? 0x0F : 0x05 // Temp (+RH on DS1923) + Hi-Res
        memory[0x0215] = 0x02 // MIP = 1

        let sComps = cal.dateComponents([.second, .minute, .hour, .day, .month, .year], from: start)
        memory[0x0219] = toBCD(sComps.second ?? 0)
        memory[0x021A] = toBCD(sComps.minute ?? 0)
        memory[0x021B] = toBCD(sComps.hour ?? 12)
        memory[0x021C] = toBCD(sComps.day ?? 1)
        let sYear = sComps.year ?? 2026
        memory[0x021D] = toBCD(sComps.month ?? 1) | (sYear >= 2100 ? 0x80 : 0x00)
        memory[0x021E] = toBCD(sYear % 100)

        memory[0x0220] = UInt8(sampleCount & 0xFF)
        memory[0x0221] = UInt8((sampleCount >> 8) & 0xFF)
        memory[0x0223] = UInt8(640 & 0xFF)
        memory[0x0224] = UInt8((640 >> 8) & 0xFF)

        let configByte: UInt8 = switch model {
        case .ds1923: 0x20
        case .ds1922L: 0x40
        case .ds1922T: 0x60
        case .ds1922E: 0x80
        default: 0x20
        }
        memory[0x0226] = configByte

        // Seed identity calibration on Page 18 (0x0240..0x025F)
        let calOffset = model.tempOffsetC
        let tr2 = UInt16((0.0 + calOffset) * 512.0)
        let tr3 = UInt16((50.0 + calOffset) * 512.0)
        for (idx, val) in [tr2, tr2, tr3, tr3].enumerated() {
            memory[0x0240 + idx * 2] = UInt8((val >> 8) & 0xFF)
            memory[0x0240 + idx * 2 + 1] = UInt8(val & 0xFF)
        }

        let baseTemp: Double = switch model {
        case .ds1923: 21.5
        case .ds1922L: 33.8 // typical skin temp
        case .ds1922T: 78.0
        case .ds1922E: 112.0
        default: 22.0
        }

        for idx in 0..<sampleCount {
            let t = baseTemp + 1.8 * sin(Double(idx) * 0.35)
            let tRaw = UInt16((t + model.tempOffsetC) * 512.0)
            let tOff = 0x1000 + idx * 2
            memory[tOff] = UInt8((tRaw >> 8) & 0xFF)
            memory[tOff + 1] = UInt8(tRaw & 0xFF)

            if model.supportsHumidity {
                let rh = 52.0 - 6.0 * sin(Double(idx) * 0.35)
                let adval = rh * 0.0307 + 0.958
                let ival = UInt16((adval * 4096.0) / 5.02)
                let rhRaw = ival << 4
                let rhOff = 0x2000 + idx * 2
                memory[rhOff] = UInt8((rhRaw >> 8) & 0xFF)
                memory[rhOff + 1] = UInt8(rhRaw & 0xFF)
            }
        }
    }

    private func seedDS1921(now: Date, start: Date, sampleCount: Int) {
        let cal = Calendar(identifier: .gregorian)
        func toBCD(_ v: Int) -> UInt8 { UInt8(((v / 10) << 4) | (v % 10)) }

        let nComps = cal.dateComponents([.second, .minute, .hour, .weekday, .day, .month, .year], from: now)
        memory[0x0200] = toBCD(nComps.second ?? 0)
        memory[0x0201] = toBCD(nComps.minute ?? 0)
        memory[0x0202] = toBCD(nComps.hour ?? 12)
        memory[0x0203] = toBCD(nComps.weekday ?? 1)
        memory[0x0204] = toBCD(nComps.day ?? 1)
        let nYear = nComps.year ?? 2026
        memory[0x0205] = toBCD(nComps.month ?? 1) | (nYear >= 2100 ? 0x80 : 0x00)
        memory[0x0206] = toBCD(nYear % 100)

        memory[0x020D] = 10 // 10 minutes
        memory[0x020E] = 0x00 // EOSC = 0 (running)
        memory[0x0214] = 0x20 // MIP = 1

        let sComps = cal.dateComponents([.minute, .hour, .day, .month, .year], from: start)
        memory[0x0215] = toBCD(sComps.minute ?? 0)
        memory[0x0216] = toBCD(sComps.hour ?? 12)
        memory[0x0217] = toBCD(sComps.day ?? 1)
        let sYear = sComps.year ?? 2026
        memory[0x0218] = toBCD(sComps.month ?? 1) | (sYear >= 2100 ? 0x80 : 0x00)
        memory[0x0219] = toBCD(sYear % 100)

        memory[0x021A] = UInt8(sampleCount & 0xFF)
        memory[0x021B] = UInt8((sampleCount >> 8) & 0xFF)
        memory[0x021D] = UInt8(420 & 0xFF)
        memory[0x021E] = UInt8((420 >> 8) & 0xFF)

        let baseTemp: Double = switch model {
        case .ds1921H: 34.2 // skin temp range (+15..+46 C)
        case .ds1921Z: 4.5  // cold chain (-5..+26 C)
        default: 22.0       // DS1921G (-40..+85 C)
        }

        for idx in 0..<sampleCount {
            let t = baseTemp + 1.5 * sin(Double(idx) * 0.35)
            memory[0x1000 + idx] = model.encodeDS1921Temperature(t)
        }
        memory[0x0211] = model.encodeDS1921Temperature(baseTemp)
    }

    private func seedDS1925(now: Date, start: Date, sampleCount: Int) {
        let nowEpoch = DS1925Driver.encodeEpochDate(now)
        for i in 0..<4 { memory[0x0200 + i] = nowEpoch[i] }

        memory[0x0206] = 10 // 10 minutes
        memory[0x0207] = 0x00
        memory[0x0212] = 0x01 // EOSC = 1
        memory[0x0213] = 0x05 // Temp enable + 16-bit
        memory[0x0215] = 0x02 // MIP = 1

        let startEpoch = DS1925Driver.encodeEpochDate(start)
        for i in 0..<4 { memory[0x0219 + i] = startEpoch[i] }

        memory[0x0220] = UInt8(sampleCount & 0xFF)
        memory[0x0221] = UInt8((sampleCount >> 8) & 0xFF)
        memory[0x0223] = UInt8(3200 & 0xFF)
        memory[0x0224] = UInt8((3200 >> 8) & 0xFF)

        for idx in 0..<sampleCount {
            let t = 20.5 + 2.0 * sin(Double(idx) * 0.35)
            let raw = Int16((t / 0.0625).rounded())
            let bits = UInt16(bitPattern: raw)
            let off = 0x1000 + idx * 2
            memory[off] = UInt8((bits >> 8) & 0xFF)
            memory[off + 1] = UInt8(bits & 0xFF)
        }
    }

    // MARK: - Protocol Command Handlers

    private func handleFamily41Write(_ bytes: [UInt8]) {
        switch bytes[0] {
        case 0x69 where bytes.count >= 3:
            let addr = Int(bytes[1]) | (Int(bytes[2]) << 8)
            let pageStart = (addr / 32) * 32
            let slice = Array(memory[pageStart..<min(pageStart + 32, memory.count)])
            let crc = ~OneWireCRC.crc16(Array(bytes.prefix(3)) + slice)
            rxBuffer = slice + [UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF)]
        case 0x0F where bytes.count >= 3:
            scratchpadAddress = UInt16(bytes[1]) | (UInt16(bytes[2]) << 8)
            let payload = Array(bytes.dropFirst(3))
            scratchpadLength = min(payload.count, 32)
            for i in 0..<scratchpadLength { scratchpad[i] = payload[i] }
        case 0xAA:
            rxBuffer = [UInt8(scratchpadAddress & 0xFF), UInt8((scratchpadAddress >> 8) & 0xFF), UInt8(max(0, scratchpadLength - 1))]
                + Array(scratchpad.prefix(scratchpadLength))
        case 0x99:
            let base = Int(scratchpadAddress)
            for i in 0..<scratchpadLength where (base + i) < memory.count {
                memory[base + i] = scratchpad[i]
            }
        case 0x55:
            let rawTemp = UInt16((23.25 + model.tempOffsetC) * 512.0)
            memory[0x020C] = UInt8(rawTemp & 0xFF)
            memory[0x020D] = UInt8((rawTemp >> 8) & 0xFF)
        case 0x33:
            memory[0x0215] &= ~0x12
        case 0x3C, 0x96:
            memory[0x0220] = 0; memory[0x0221] = 0; memory[0x0222] = 0
            memory[0x0215] |= 0x08
            memory[0x0215] &= ~0x12
        case 0xCC:
            memory[0x0215] |= 0x02
            memory[0x0215] &= ~0x08
            if (memory[0x0213] & 0x20) != 0 {
                memory[0x0215] |= 0x10 // WFTA
            }
        default:
            break
        }
    }

    private func handleDS1921Write(_ bytes: [UInt8]) {
        switch bytes[0] {
        case 0xF0 where bytes.count >= 3:
            let addr = Int(bytes[1]) | (Int(bytes[2]) << 8)
            rxBuffer = Array(memory[addr..<min(memory.count, addr + 32)])
        case 0x0F where bytes.count >= 3:
            scratchpadAddress = UInt16(bytes[1]) | (UInt16(bytes[2]) << 8)
            let payload = Array(bytes.dropFirst(3))
            scratchpadLength = min(payload.count, 32)
            for i in 0..<scratchpadLength { scratchpad[i] = payload[i] }
        case 0xAA:
            rxBuffer = [UInt8(scratchpadAddress & 0xFF), UInt8((scratchpadAddress >> 8) & 0xFF), UInt8(max(0, scratchpadLength - 1))]
                + Array(scratchpad.prefix(scratchpadLength))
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
            memory[0x021A] = 0; memory[0x021B] = 0; memory[0x021C] = 0
            memory[0x0214] |= 0x40
            memory[0x0214] &= ~0x20
        default:
            break
        }
    }

    private func handleDS1925Write(_ bytes: [UInt8]) {
        switch bytes[0] {
        case 0x0F where bytes.count >= 3:
            scratchpadAddress = UInt16(bytes[1]) | (UInt16(bytes[2]) << 8)
            let payload = Array(bytes.dropFirst(3))
            scratchpadLength = min(payload.count, 32)
            for i in 0..<scratchpadLength { scratchpad[i] = payload[i] }
        case 0xAA:
            rxBuffer = [UInt8(scratchpadAddress & 0xFF), UInt8((scratchpadAddress >> 8) & 0xFF), UInt8(max(0, scratchpadLength - 1))]
                + Array(scratchpad.prefix(scratchpadLength))
        case 0x66 where bytes.count >= 3:
            switch bytes[2] {
            case 0x44 where bytes.count >= 6:
                let t1 = bytes[3]; let t2 = bytes[4]; let t3 = bytes[5]
                let addr = Int(t1) | (Int(t2) << 8) | (Int(t3) << 16)
                var page = Array(memory[addr..<min(memory.count, addr + 32)])
                if page.count < 32 { page.append(contentsOf: repeatElement(0, count: 32 - page.count)) }
                let crc = ~OneWireCRC.crc16([0x44, t1, t2, t3] + page)
                rxBuffer = page + [UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF)]
            case 0x99 where bytes.count >= 5:
                let addr = Int(bytes[3]) | (Int(bytes[4]) << 8)
                for i in 0..<32 where (addr + i) < memory.count {
                    memory[addr + i] = scratchpad[i]
                }
            case 0x33:
                memory[0x0215] &= ~0x02
            case 0x3C:
                memory[0x0220] = 0; memory[0x0221] = 0; memory[0x0222] = 0
                memory[0x0215] |= 0x08
                memory[0x0215] &= ~0x02
            case 0xCC:
                memory[0x0215] |= 0x02
                memory[0x0215] &= ~0x08
            case 0x55:
                let bits = UInt16(bitPattern: Int16((22.5 / 0.0625).rounded()))
                memory[0x020C] = UInt8(bits & 0xFF)
                memory[0x020D] = UInt8((bits >> 8) & 0xFF)
            default:
                break
            }
        default:
            break
        }
    }
}
