import Foundation

public struct OneWireFileEntry: Identifiable, Equatable, Sendable {
    public let name: String
    public let isDirectory: Bool
    public let size: Int
    public let data: [UInt8]

    public var id: String { "\(isDirectory ? "D" : "F"):\(name)" }
}

/// Manages a compact 1-Wire file directory strictly inside User Data Memory (Pages 0–15, 512 bytes).
/// Never touches Register Pages (16–17), Calibration Pages (18–19), or Data-Log Memory (128–383).
public final class OneWireFileSystem: Sendable {
    private static let magic: [UInt8] = [0x4F, 0x57, 0x46, 0x53] // "OWFS"
    private static let totalBytes = 16 * 32

    public let driver: DS1923Driver

    public init(driver: DS1923Driver) {
        self.driver = driver
    }

    public func format() async throws {
        var buffer = [UInt8](repeating: 0x00, count: Self.totalBytes)
        for i in 0..<4 { buffer[i] = Self.magic[i] }
        buffer[4] = 0 // 0 entries
        try await writeAllPages(buffer)
    }

    public func readDirectory() async throws -> [OneWireFileEntry] {
        let buffer = try await readAllPages()
        return try decodeDirectory(from: buffer)
    }

    public func createDirectory(name: String) async throws {
        let clean = sanitizeName(name)
        var entries = try await readDirectoryOrEmpty()
        guard !entries.contains(where: { $0.name == clean }) else {
            throw OneWireError.invalidConfiguration("Entry '\(clean)' already exists.")
        }
        entries.append(OneWireFileEntry(name: clean, isDirectory: true, size: 0, data: []))
        try await saveEntries(entries)
    }

    public func createFile(name: String, data: [UInt8] = []) async throws {
        let clean = sanitizeName(name)
        var entries = try await readDirectoryOrEmpty()
        guard !entries.contains(where: { $0.name == clean }) else {
            throw OneWireError.invalidConfiguration("File '\(clean)' already exists.")
        }
        entries.append(OneWireFileEntry(name: clean, isDirectory: false, size: data.count, data: data))
        try await saveEntries(entries)
    }

    public func readFile(name: String) async throws -> [UInt8] {
        let entries = try await readDirectory()
        guard let entry = entries.first(where: { $0.name == name && !$0.isDirectory }) else {
            throw OneWireError.invalidConfiguration("File '\(name)' not found.")
        }
        return entry.data
    }

    public func writeFile(name: String, data: [UInt8]) async throws {
        var entries = try await readDirectory()
        guard let idx = entries.firstIndex(where: { $0.name == name && !$0.isDirectory }) else {
            throw OneWireError.invalidConfiguration("File '\(name)' not found.")
        }
        entries[idx] = OneWireFileEntry(name: name, isDirectory: false, size: data.count, data: data)
        try await saveEntries(entries)
    }

    public func resizeFile(name: String, newSize: Int) async throws {
        guard newSize >= 0 else { return }
        var entries = try await readDirectory()
        guard let idx = entries.firstIndex(where: { $0.name == name && !$0.isDirectory }) else {
            throw OneWireError.invalidConfiguration("File '\(name)' not found.")
        }
        let current = entries[idx].data
        let resized: [UInt8]
        if newSize <= current.count {
            resized = Array(current.prefix(newSize))
        } else {
            resized = current + [UInt8](repeating: 0x00, count: newSize - current.count)
        }
        entries[idx] = OneWireFileEntry(name: name, isDirectory: false, size: resized.count, data: resized)
        try await saveEntries(entries)
    }

    public func deleteEntry(name: String) async throws {
        var entries = try await readDirectory()
        entries.removeAll { $0.name == name }
        try await saveEntries(entries)
    }

    // MARK: - Helpers

    private func readDirectoryOrEmpty() async throws -> [OneWireFileEntry] {
        let buffer = try await readAllPages()
        if Array(buffer.prefix(4)) != Self.magic {
            return []
        }
        return try decodeDirectory(from: buffer)
    }

    private func decodeDirectory(from buffer: [UInt8]) throws -> [OneWireFileEntry] {
        guard buffer.count == Self.totalBytes, Array(buffer.prefix(4)) == Self.magic else {
            throw OneWireError.unsupportedOperation("User Data Memory is not formatted with a 1-Wire File System.")
        }
        let count = Int(buffer[4])
        var cursor = 5
        var entries: [OneWireFileEntry] = []

        for _ in 0..<count {
            guard cursor + 4 <= buffer.count else { break }
            let isDir = buffer[cursor] == 1
            let nameLen = Int(buffer[cursor + 1])
            let dataLen = Int(buffer[cursor + 2]) | (Int(buffer[cursor + 3]) << 8)
            cursor += 4
            guard cursor + nameLen + dataLen <= buffer.count else { break }
            let name = String(bytes: buffer[cursor..<(cursor + nameLen)], encoding: .utf8) ?? "FILE"
            cursor += nameLen
            let data = Array(buffer[cursor..<(cursor + dataLen)])
            cursor += dataLen
            entries.append(OneWireFileEntry(name: name, isDirectory: isDir, size: dataLen, data: data))
        }
        return entries
    }

    private func saveEntries(_ entries: [OneWireFileEntry]) async throws {
        var buffer = [UInt8](repeating: 0x00, count: Self.totalBytes)
        for i in 0..<4 { buffer[i] = Self.magic[i] }
        buffer[4] = UInt8(min(255, entries.count))
        var cursor = 5
        for entry in entries {
            let nameBytes = Array(entry.name.utf8.prefix(32))
            let needed = 4 + nameBytes.count + entry.data.count
            guard cursor + needed <= Self.totalBytes else {
                throw OneWireError.invalidConfiguration("Exceeds 512-byte User Data Memory capacity.")
            }
            buffer[cursor] = entry.isDirectory ? 1 : 0
            buffer[cursor + 1] = UInt8(nameBytes.count)
            buffer[cursor + 2] = UInt8(entry.data.count & 0xFF)
            buffer[cursor + 3] = UInt8((entry.data.count >> 8) & 0xFF)
            cursor += 4
            for b in nameBytes { buffer[cursor] = b; cursor += 1 }
            for b in entry.data { buffer[cursor] = b; cursor += 1 }
        }
        try await writeAllPages(buffer)
    }

    private func readAllPages() async throws -> [UInt8] {
        let pages = try await driver.readMemoryPages(range: 0...15)
        return pages.flatMap { $0.bytes }
    }

    private func writeAllPages(_ buffer: [UInt8]) async throws {
        for page in 0...15 {
            let start = page * 32
            let slice = Array(buffer[start..<(start + 32)])
            try await driver.writeUserMemoryPage(page: page, bytes: slice)
        }
    }

    private func sanitizeName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "UNTITLED" : String(trimmed.prefix(12))
    }
}
