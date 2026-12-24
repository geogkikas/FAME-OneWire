import Foundation

/// Full in-memory DS9490R# + DS1923-F5# simulator for offline UI testing and deterministic unit tests.
/// Supports normal/alarming ROM search, 32-byte CRC-16 page reads, scratchpad writes, forced conversions,
/// mission start/stop/clear, and fault injection (`failReadAttemptsBeforeSuccess`, `disconnectAtPage`).
public final class SimulatedDS1923Transport: OneWireTransport, @unchecked Sendable {
    public let adapterLabel = "DS9490 USB1 (Simulator)"
    public private(set) var isConnected = false

    public let adapterIDROM: ROMAddress
    public let ds1923ROM: ROMAddress

    /// Total 384 pages * 32 bytes = 12,288 bytes (0x0000...0x2FFF)
    public var memory = [UInt8](repeating: 0x00, count: 384 * 32)
    public var isAlarming = false

    /// Fault-injection controls for testing retry & clean abort on contact loss.
    public var failReadAttemptsBeforeSuccess = 0
    public var disconnectAtPage: Int?
    private var readAttemptCounter = 0

    private var selectedROM: ROMAddress?
    private var scratchpad = [UInt8](repeating: 0x00, count: 32)
    private var scratchpadAddress: UInt16 = 0
    private var scratchpadLength: Int = 0

    private var rxBuffer: [UInt8] = []

    public init() {
        // Adapter DS2401 (0x81) from OneWireViewer manual
        self.adapterIDROM = try! ROMAddress(hexString: "8F0000002CC98881")
        // Realistic DS1923-F5# (0x41) ROM
        var raw: [UInt8] = [0x41, 0xA2, 0x5B, 0x19, 0x00, 0x00, 0x00]
        raw.append(OneWireCRC.crc8(raw))
        self.ds1923ROM = try! ROMAddress(wireBytes: raw)

        seedDefaultDS1923State()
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
        if alarmingOnly {
            return isAlarming ? [ds1923ROM] : []
        }
        return [adapterIDROM, ds1923ROM]
    }

    public func matchROM(_ rom: ROMAddress) async throws {
        selectedROM = rom
        rxBuffer.removeAll()
    }

    public func writeBytes(_ bytes: [UInt8]) async throws {
        guard !bytes.isEmpty else { return }
        guard selectedROM == ds1923ROM else { return }

        let cmd = bytes[0]
        switch cmd {
        case 0x69: // Read Memory with Password and CRC: [0x69, TA1, TA2, 8-byte password (0xFF..)]
            guard bytes.count >= 3 else { return }
            let addr = Int(bytes[1]) | (Int(bytes[2]) << 8)
            let page = addr / 32
            if let dcPage = disconnectAtPage, page == dcPage {
                throw OneWireError.noPresencePulse
            }

            let pageStart = page * 32
            let pageEnd = min(pageStart + 32, memory.count)
            let pageSlice = Array(memory[pageStart..<pageEnd])
            var crcInput = [UInt8](bytes.prefix(3))
            crcInput.append(contentsOf: pageSlice)
            var crc = ~OneWireCRC.crc16(crcInput)

            if readAttemptCounter < failReadAttemptsBeforeSuccess {
                readAttemptCounter += 1
                crc ^= 0x0001 // Corrupt CRC to force retry
            } else {
                readAttemptCounter = 0
            }

            rxBuffer = pageSlice + [UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF)]

        case 0x0F: // Write Scratchpad: [0x0F, TA1, TA2, payload...]
            guard bytes.count >= 3 else { return }
            scratchpadAddress = UInt16(bytes[1]) | (UInt16(bytes[2]) << 8)
            let payload = Array(bytes.dropFirst(3))
            scratchpadLength = min(payload.count, 32)
            for i in 0..<scratchpadLength {
                scratchpad[i] = payload[i]
            }

        case 0xAA: // Read Scratchpad
            let ta1 = UInt8(scratchpadAddress & 0xFF)
            let ta2 = UInt8((scratchpadAddress >> 8) & 0xFF)
            let es = UInt8(max(0, scratchpadLength - 1))
            rxBuffer = [ta1, ta2, es] + Array(scratchpad.prefix(scratchpadLength))

        case 0x99: // Copy Scratchpad with Password
            let base = Int(scratchpadAddress)
            for i in 0..<scratchpadLength where (base + i) < memory.count {
                memory[base + i] = scratchpad[i]
            }

        case 0x55: // Force Conversion
            // Update latest temp/RH conversion registers (0x020C..0x020F) with 23.25 C & 48.5 %RH
            let rawTemp: UInt16 = UInt16((23.25 + 41.0) * 512.0)
            memory[0x020C] = UInt8(rawTemp & 0xFF)
            memory[0x020D] = UInt8((rawTemp >> 8) & 0xFF)
            let adval = 48.5 * 0.0307 + 0.958
            let ival = UInt16((adval * 4096.0) / 5.02)
            let rawRH = ival << 4
            memory[0x020E] = UInt8(rawRH & 0xFF)
            memory[0x020F] = UInt8((rawRH >> 8) & 0xFF)

        case 0xCC: // Start Mission
            memory[0x0215] |= 0x02 // MIP = 1
            memory[0x0215] &= ~0x08 // MEMCLR = 0

        case 0x33: // Stop Mission
            memory[0x0215] &= ~0x02 // MIP = 0

        case 0x96: // Clear Memory
            for i in 0x1000..<memory.count {
                memory[i] = 0x00
            }
            memory[0x0220] = 0
            memory[0x0221] = 0
            memory[0x0222] = 0
            memory[0x0215] |= 0x08 // MEMCLR = 1

        default:
            break
        }
    }

    public func readBytes(count: Int) async throws -> [UInt8] {
        let take = min(count, rxBuffer.count)
        let out = Array(rxBuffer.prefix(take))
        rxBuffer.removeFirst(take)
        if out.count < count {
            return out + [UInt8](repeating: 0xFF, count: count - out.count)
        }
        return out
    }

    public func strongPullup(milliseconds: Int) async throws {
        // No-op in simulator
    }

    private func seedDefaultDS1923State() {
        // Seed identity calibration (Tr2=0 -> Tc2=0, Tr3=50 -> Tc3=50) at 0x0240..0x0247 (Page 18 & 19)
        let tr2Raw = UInt16((0.0 + 41.0) * 512.0)
        let tr3Raw = UInt16((50.0 + 41.0) * 512.0)
        let calBytes: [UInt8] = [
            UInt8((tr2Raw >> 8) & 0xFF), UInt8(tr2Raw & 0xFF),
            UInt8((tr2Raw >> 8) & 0xFF), UInt8(tr2Raw & 0xFF),
            UInt8((tr3Raw >> 8) & 0xFF), UInt8(tr3Raw & 0xFF),
            UInt8((tr3Raw >> 8) & 0xFF), UInt8(tr3Raw & 0xFF),
        ]
        for i in 0..<calBytes.count {
            memory[0x0240 + i] = calBytes[i]
            memory[0x0260 + i] = calBytes[i] // Page 19 mirror
        }
        // Seed identity humidity calibration (Hr1=Hc1=20, Hr2=Hc2=60, Hr3=Hc3=90) at 0x0248..0x0253
        func encodeRHCal(_ rh: Double) -> (UInt8, UInt8) {
            let adval = rh * 0.0307 + 0.958
            let word = UInt16((adval * 65536.0) / 5.02) & 0xFFF0
            return (UInt8((word >> 8) & 0xFF), UInt8(word & 0xFF))
        }
        let (h20hi, h20lo) = encodeRHCal(20.0)
        let (h60hi, h60lo) = encodeRHCal(60.0)
        let (h90hi, h90lo) = encodeRHCal(90.0)
        let rhCalBytes: [UInt8] = [
            h20hi, h20lo, h20hi, h20lo,
            h60hi, h60lo, h60hi, h60lo,
            h90hi, h90lo, h90hi, h90lo,
        ]
        for i in 0..<rhCalBytes.count {
            memory[0x0248 + i] = rhCalBytes[i]
            memory[0x0268 + i] = rhCalBytes[i]
        }

        // Seed RTC to current date/time, EOSC=1
        let now = Date()
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.second, .minute, .hour, .day, .month, .year], from: now)
        func toBCD(_ v: Int) -> UInt8 { UInt8(((v / 10) << 4) | (v % 10)) }
        memory[0x0200] = toBCD(comps.second ?? 0)
        memory[0x0201] = toBCD(comps.minute ?? 0)
        memory[0x0202] = toBCD(comps.hour ?? 12)
        memory[0x0203] = toBCD(comps.day ?? 1)
        let year = comps.year ?? 2026
        memory[0x0204] = toBCD(comps.month ?? 1) | (year >= 2100 ? 0x80 : 0x00) // CENT = 0 for 2000-2099
        memory[0x0205] = toBCD(year % 100)

        // Sample rate = 600s (0x0258) with EHSS=1 (seconds)
        memory[0x0206] = 0x58
        memory[0x0207] = 0x02
        // Control 1 (0x0212): EOSC = 1 (bit 0) | EHSS = 1 (bit 1, seconds)
        memory[0x0212] = 0x03
        // Mission Control (0x0213): ETL=1 (0x01), EHL=1 (0x02), TLFS=1 (0x04), HLFS=1 (0x08), RO=1 (0x10)
        memory[0x0213] = 0x1F
        // Status (0x0215): MIP=0 (completed mission ready to inspect)
        memory[0x0215] = 0x00

        // Mission start timestamp (0x0219..0x021E) = 24 hours ago
        let start = now.addingTimeInterval(-24 * 3600)
        let sComps = cal.dateComponents([.second, .minute, .hour, .day, .month, .year], from: start)
        memory[0x0219] = toBCD(sComps.second ?? 0)
        memory[0x021A] = toBCD(sComps.minute ?? 0)
        memory[0x021B] = toBCD(sComps.hour ?? 12)
        memory[0x021C] = toBCD(sComps.day ?? 1)
        let sYear = sComps.year ?? 2026
        memory[0x021D] = toBCD(sComps.month ?? 1) | (sYear >= 2100 ? 0x80 : 0x00)
        memory[0x021E] = toBCD(sYear % 100)

        // 24 hourly-style samples (at 10-min intervals = 4 hours)
        let sampleCount = 24
        memory[0x0220] = UInt8(sampleCount & 0xFF)
        memory[0x0221] = UInt8((sampleCount >> 8) & 0xFF)
        memory[0x0222] = 0x00
        // Total device samples (0x0223..0x0225) = 1240
        memory[0x0223] = UInt8(1240 & 0xFF)
        memory[0x0224] = UInt8((1240 >> 8) & 0xFF)
        memory[0x0225] = 0x00
        // Device Configuration Byte (0x0226): 0x20 = DS1923
        memory[0x0226] = 0x20

        // Write 24 16-bit Temp (0x1000+, Big-Endian) + 16-bit RH (0x2000+, Big-Endian)
        for idx in 0..<sampleCount {
            let t = 21.5 + 2.5 * sin(Double(idx) * 0.35)
            let rh = 52.0 - 6.0 * sin(Double(idx) * 0.35)
            let tRaw = UInt16((t + 41.0) * 512.0)
            let adval = rh * 0.0307 + 0.958
            let ival = UInt16((adval * 4096.0) / 5.02)
            let rhRaw = ival << 4

            let tOffset = 0x1000 + idx * 2
            memory[tOffset] = UInt8((tRaw >> 8) & 0xFF)
            memory[tOffset + 1] = UInt8(tRaw & 0xFF)

            let rhOffset = 0x2000 + idx * 2
            memory[rhOffset] = UInt8((rhRaw >> 8) & 0xFF)
            memory[rhOffset + 1] = UInt8(rhRaw & 0xFF)
        }
    }
}
