import XCTest
@testable import OneWireCore

final class OneWireFileSystemTests: XCTestCase {
    func testFormatCreateReadWriteResizeAndDeleteFile() async throws {
        let sim = SimulatedDS1923Transport()
        try await sim.open()
        let driver = DS1923Driver(transport: sim, rom: sim.ds1923ROM)
        let fs = OneWireFileSystem(driver: driver)

        // Snapshot page 16 (registers) to verify filesystem NEVER touches >= 16
        let registersBefore = try await driver.readMemoryPage(page: 16)

        try await fs.format()
        let initialEntries = try await fs.readDirectory()
        XCTAssertTrue(initialEntries.isEmpty)

        try await fs.createDirectory(name: "LOGS")
        try await fs.createFile(name: "NOTE.TXT", data: Array("Hello 1-Wire!".utf8))

        let entries = try await fs.readDirectory()
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.contains(where: { $0.name == "LOGS" && $0.isDirectory }))
        XCTAssertTrue(entries.contains(where: { $0.name == "NOTE.TXT" && !$0.isDirectory }))

        let readBack = try await fs.readFile(name: "NOTE.TXT")
        XCTAssertEqual(String(bytes: readBack, encoding: .utf8), "Hello 1-Wire!")

        try await fs.resizeFile(name: "NOTE.TXT", newSize: 5)
        let resized = try await fs.readFile(name: "NOTE.TXT")
        XCTAssertEqual(String(bytes: resized, encoding: .utf8), "Hello")

        try await fs.deleteEntry(name: "NOTE.TXT")
        let afterDelete = try await fs.readDirectory()
        XCTAssertEqual(afterDelete.count, 1)

        let registersAfter = try await driver.readMemoryPage(page: 16)
        XCTAssertEqual(registersBefore, registersAfter)
    }
}
