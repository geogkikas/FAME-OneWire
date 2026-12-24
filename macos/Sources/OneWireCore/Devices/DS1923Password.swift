import Foundation

public struct DS1923PasswordConfig: Sendable, Equatable {
    public var readOnlyPassword: [UInt8]?
    public var fullAccessPassword: [UInt8]?

    public static let `default` = DS1923PasswordConfig(readOnlyPassword: nil, fullAccessPassword: nil)

    public init(readOnlyPassword: [UInt8]? = nil, fullAccessPassword: [UInt8]? = nil) {
        self.readOnlyPassword = readOnlyPassword
        self.fullAccessPassword = fullAccessPassword
    }

    public var isSoftwareReadOnlySet: Bool {
        readOnlyPassword?.count == 8
    }

    public var isSoftwareFullAccessSet: Bool {
        fullAccessPassword?.count == 8
    }

    public var effectiveReadOnlyBytes: [UInt8] {
        if let pw = readOnlyPassword, pw.count == 8 { return pw }
        return [UInt8](repeating: 0xFF, count: 8)
    }

    public var effectiveFullAccessBytes: [UInt8] {
        if let pw = fullAccessPassword, pw.count == 8 { return pw }
        return [UInt8](repeating: 0xFF, count: 8)
    }

    /// Parses either 16 hex characters (e.g. "0102030405060708") or 1..8 ASCII characters (padded with 0x00).
    public static func parsePassword(_ input: String) throws -> [UInt8] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count == 16, trimmed.allSatisfy({ $0.isHexDigit }) {
            var bytes: [UInt8] = []
            var idx = trimmed.startIndex
            for _ in 0..<8 {
                let next = trimmed.index(idx, offsetBy: 2)
                if let b = UInt8(trimmed[idx..<next], radix: 16) {
                    bytes.append(b)
                }
                idx = next
            }
            return bytes
        }
        let utf8 = Array(trimmed.utf8)
        guard !utf8.isEmpty && utf8.count <= 8 else {
            throw OneWireError.invalidConfiguration("Password must be 1–8 ASCII characters or 16 hex digits.")
        }
        return utf8 + [UInt8](repeating: 0x00, count: 8 - utf8.count)
    }
}

public struct DS1923PasswordStatus: Sendable, Equatable {
    public let hasReadOnlyPassword: Bool
    public let hasFullAccessPassword: Bool
    public let isSoftwareReadOnlySet: Bool
    public let isSoftwareFullAccessSet: Bool
    public let isPasswordProtectionEnabled: Bool
}
