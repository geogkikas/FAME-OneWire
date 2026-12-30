import Foundation

/// Specific iButton Thermochron / Hygrochron model identified by family code and
/// Device Configuration Byte (`0x0226` for Family `0x41` devices).
public enum ThermochronModel: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case ds1923
    case ds1922L
    case ds1922T
    case ds1922E
    case ds1921G
    case ds1921H
    case ds1921Z
    case ds1925

    /// Decodes the Family `0x41` sub-model from register `0x0226` (Device Configuration Byte).
    /// Official DS1923 / DS1922 datasheet values:
    /// - `0x20`: DS1923 (Hygrochron)
    /// - `0x40`: DS1922L (Low-temperature Thermochron, -40..+85 °C)
    /// - `0x60`: DS1922T (High-temperature Thermochron, 0..+125 °C)
    /// - `0x80`: DS1922E (Extended high-temperature Thermochron, +15..+140 °C)
    /// Uninitialized/zero (`0x00`) or unrecognized values default safely to `.ds1923`
    /// to preserve compatibility with minimal test fixtures.
    public static func fromDeviceConfigByte(_ byte: UInt8) -> ThermochronModel {
        switch byte & 0xE0 {
        case 0x40: return .ds1922L
        case 0x60: return .ds1922T
        case 0x80: return .ds1922E
        case 0x20: return .ds1923
        default: return .ds1923
        }
    }

    public var displayName: String {
        switch self {
        case .ds1923: return "DS1923"
        case .ds1922L: return "DS1922L"
        case .ds1922T: return "DS1922T"
        case .ds1922E: return "DS1922E"
        case .ds1921G: return "DS1921G"
        case .ds1921H: return "DS1921H"
        case .ds1921Z: return "DS1921Z"
        case .ds1925: return "DS1925"
        }
    }

    /// Whether the device has a humidity sensor and humidity logging channel.
    public var supportsHumidity: Bool {
        self == .ds1923
    }

    /// Temperature conversion offset subtracted from `hi/2 + lo/512` (in °C).
    /// DS1923 and DS1922L use `41.0` (-40..+85 °C); DS1922T and DS1922E use `1.0`.
    public var tempOffsetC: Double {
        switch self {
        case .ds1922T, .ds1922E:
            return 1.0
        case .ds1923, .ds1922L, .ds1921G, .ds1921H, .ds1921Z, .ds1925:
            return 41.0
        }
    }

    /// First temperature calibration reference point `Tr1` (in °C).
    /// DS1923 and DS1922L calibrate at `60.0` °C; DS1922T and DS1922E calibrate at `90.0` °C.
    public var tempTr1: Double {
        switch self {
        case .ds1922T, .ds1922E:
            return 90.0
        case .ds1923, .ds1922L, .ds1921G, .ds1921H, .ds1921Z, .ds1925:
            return 60.0
        }
    }

    /// Total 8-bit sample capacity in bytes (8192 bytes for Family `0x41`).
    public var dataLogCapacityBytes: Int {
        switch self {
        case .ds1923, .ds1922L, .ds1922T, .ds1922E:
            return 8192
        case .ds1921G, .ds1921H, .ds1921Z:
            return 2048
        case .ds1925:
            return 122_880
        }
    }

    public var isDS1921: Bool {
        self == .ds1921G || self == .ds1921H || self == .ds1921Z
    }

    public var supportsPasswords: Bool {
        !isDS1921
    }

    public var sampleRateUnitIsMinutes: Bool {
        isDS1921
    }

    public var highResTempLabel: String {
        self == .ds1925 ? "0.0625 °C (16-bit)" : "0.0625 °C (11-bit)"
    }

    public var ds1921ResolutionLabel: String {
        self == .ds1921G ? "0.5 °C" : "0.125 °C"
    }

    public var isHighTempModel: Bool {
        self == .ds1922T || self == .ds1922E
    }

    /// Identifies DS1921G/H/Z from the 12-bit temperature range code in the 64-bit ROM
    /// (`wireBytes[5]` upper nibble + `wireBytes[6]`):
    /// - `0x4F2`: DS1921H (+15..+46 °C, 0.125 °C)
    /// - `0x3B2`: DS1921Z (-5..+26 °C, 0.125 °C)
    /// - otherwise: DS1921G (-40..+85 °C, 0.5 °C)
    public static func fromDS1921ROM(_ rom: ROMAddress) -> ThermochronModel {
        guard rom.wireBytes.count == 8 else { return .ds1921G }
        let code = (UInt16(rom.wireBytes[6]) << 4) | (UInt16(rom.wireBytes[5]) >> 4)
        switch code {
        case 0x4F2: return .ds1921H
        case 0x3B2: return .ds1921Z
        default: return .ds1921G
        }
    }

    public func decodeDS1921Temperature(_ rawByte: UInt8) -> Double {
        switch self {
        case .ds1921H:
            return Double(rawByte) / 8.0 + 14.5
        case .ds1921Z:
            return Double(rawByte) / 8.0 - 5.5
        default:
            return Double(rawByte) / 2.0 - 40.0
        }
    }

    public func encodeDS1921Temperature(_ celsius: Double) -> UInt8 {
        switch self {
        case .ds1921H:
            return UInt8(clamping: Int(round((celsius - 14.5) * 8.0)))
        case .ds1921Z:
            return UInt8(clamping: Int(round((celsius + 5.5) * 8.0)))
        default:
            return UInt8(clamping: Int(round((celsius + 40.0) * 2.0)))
        }
    }
}
