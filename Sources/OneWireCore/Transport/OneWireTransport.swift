import Foundation

public enum OneWireError: Error, LocalizedError, Equatable, Sendable {
    case adapterNotFound
    case usbError(String)
    case noPresencePulse
    case invalidROM(String)
    case crcMismatch(page: Int, attempt: Int)
    case contactLost(page: Int)
    case deviceNotSelected
    case missionActiveCannotForceConversion
    case invalidConfiguration(String)
    case unsupportedOperation(String)

    public var errorDescription: String? {
        switch self {
        case .adapterNotFound:
            return "DS9490R# USB adapter (0x04FA:0x2490) not found. Connect the adapter or enable Simulator Mode."
        case .usbError(let msg):
            return "USB communication error: \(msg)"
        case .noPresencePulse:
            return "No 1-Wire presence pulse detected. Check DS1402 probe contact."
        case .invalidROM(let msg):
            return "Invalid 1-Wire ROM address: \(msg)"
        case .crcMismatch(let page, let attempt):
            return "CRC-16 mismatch reading page \(page) (attempt \(attempt))."
        case .contactLost(let page):
            return "iButton lost contact during read at page \(page). Download aborted cleanly to prevent corrupted data."
        case .deviceNotSelected:
            return "No DS1923 iButton selected."
        case .missionActiveCannotForceConversion:
            return "Forced temperature/humidity conversions are disabled while a mission is active."
        case .invalidConfiguration(let msg):
            return "Invalid mission configuration: \(msg)"
        case .unsupportedOperation(let msg):
            return "Unsupported operation: \(msg)"
        }
    }
}

/// Abstract 1-Wire bus transport implemented by both `DS2490USBTransport` (libusb) and `SimulatedDS1923Transport`.
public protocol OneWireTransport: AnyObject, Sendable {
    var adapterLabel: String { get }
    var isConnected: Bool { get }

    func open() async throws
    func close() async
    func resetBus() async throws -> Bool
    func searchDevices(alarmingOnly: Bool) async throws -> [ROMAddress]
    func matchROM(_ rom: ROMAddress) async throws
    func writeBytes(_ bytes: [UInt8]) async throws
    func readBytes(count: Int) async throws -> [UInt8]
    func strongPullup(milliseconds: Int) async throws
}
