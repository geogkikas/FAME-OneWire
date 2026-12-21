import Foundation

/// Maxim/Dallas 1-Wire CRC-8 (x^8 + x^5 + x^4 + 1, reflected 0x8C)
/// and CRC-16/ARC (x^16 + x^15 + x^2 + 1, reflected 0xA001).
public enum OneWireCRC {
    public static func crc8(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            var b = byte
            for _ in 0..<8 {
                let mix = (crc ^ b) & 0x01
                crc >>= 1
                if mix != 0 {
                    crc ^= 0x8C
                }
                b >>= 1
            }
        }
        return crc
    }

    public static func crc16(_ bytes: [UInt8], initial: UInt16 = 0) -> UInt16 {
        var crc = initial
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    /// 1-Wire devices transmit the bitwise complement (~crc16) least-significant byte first.
    public static func verifyInvertedCRC16(data: [UInt8], crcBytes: [UInt8]) -> Bool {
        guard crcBytes.count == 2 else { return false }
        let computed = ~crc16(data)
        let received = UInt16(crcBytes[0]) | (UInt16(crcBytes[1]) << 8)
        return computed == received
    }
}
