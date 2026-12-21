import XCTest
@testable import OneWireCore

final class SmokeTests: XCTestCase {
    func testLibUSBLinked() {
        XCTAssertFalse(OneWireCoreInfo.libusbVersion.isEmpty)
        XCTAssertNotEqual(OneWireCoreInfo.libusbVersion, "unknown")
    }
}
