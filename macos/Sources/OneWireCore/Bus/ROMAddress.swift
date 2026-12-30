import Foundation

/// 64-bit 1-Wire ROM Registration Number.
/// Wire order (LSB-first): [familyCode, serial[0..5], crc8].
/// Display order (MSB-first, matching Windows OneWireViewer): "<crc8><serial5..0><familyCode>".
public struct ROMAddress: Hashable, Sendable, Identifiable {
    public let wireBytes: [UInt8]

    public var id: String { hexString }

    public var familyCode: UInt8 { wireBytes[0] }
    public var crcByte: UInt8 { wireBytes[7] }

    public var isSupportedLogger: Bool {
        familyCode == 0x41 || familyCode == 0x21 || familyCode == 0x53
    }

    public var isAdapterID: Bool {
        familyCode == 0x01 || familyCode == 0x81
    }

    public var isValidCRC: Bool {
        OneWireCRC.crc8(Array(wireBytes[0..<7])) == wireBytes[7]
    }

    /// MSB-first 16-character uppercase hex string matching Windows OneWireViewer.
    public var hexString: String {
        wireBytes.reversed().map { String(format: "%02X", $0) }.joined()
    }

    /// LSB-first space-separated wire bytes shown in parentheses in OneWireViewer Description tab.
    public var wireBytesHexString: String {
        wireBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var partName: String {
        switch familyCode {
        case 0x41: return "DS1922 / DS1923"
        case 0x21: return ThermochronModel.fromDS1921ROM(self).displayName
        case 0x53: return "DS1925"
        case 0x01, 0x81: return "DS1990A"
        default: return String(format: "Family 0x%02X", familyCode)
        }
    }

    public var alternateNames: String {
        switch familyCode {
        case 0x41: return "Hygrochron / DS1922"
        case 0x21: return "Thermochron"
        case 0x53: return "DS1925L"
        case 0x01, 0x81: return "DS2401, DS2411 (USB Adapter ID)"
        default: return "1-Wire iButton"
        }
    }

    public var descriptionText: String {
        switch familyCode {
        case 0x41:
            return "Temperature and humidity data-logger iButton with 8 KB datalog memory, 512 bytes of general-purpose SRAM, 64 bytes of calibration memory, programmable logging intervals (1 s to 273 h), alarm/SUTA triggers, and optional password protection."
        case 0x01, 0x81:
            return "64-bit unique serial number (DS9490R# internal ID)."
        default:
            return "1-Wire / iButton device."
        }
    }

    public init(wireBytes: [UInt8]) throws {
        guard wireBytes.count == 8 else {
            throw OneWireError.invalidROM("Expected 8 bytes, got \(wireBytes.count)")
        }
        self.wireBytes = wireBytes
    }

    public init(hexString: String) throws {
        let cleaned = hexString.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard cleaned.count == 16 else {
            throw OneWireError.invalidROM("Expected 16 hex characters, got \(cleaned.count)")
        }
        var msbBytes: [UInt8] = []
        msbBytes.reserveCapacity(8)
        var idx = cleaned.startIndex
        for _ in 0..<8 {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let byte = UInt8(cleaned[idx..<next], radix: 16) else {
                throw OneWireError.invalidROM("Invalid hex in ROM string: \(cleaned)")
            }
            msbBytes.append(byte)
            idx = next
        }
        self.wireBytes = Array(msbBytes.reversed())
    }
}
