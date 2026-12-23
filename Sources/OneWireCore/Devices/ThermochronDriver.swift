import Foundation

/// Common interface implemented by Thermochron & Hygrochron iButton drivers
/// (`DS1923Driver` for Family `0x41`, `DS1921Driver` for Family `0x21`).
public protocol ThermochronDriver: Sendable {
    var rom: ROMAddress { get }
    var supportsPasswords: Bool { get }
    var sampleRateUnitIsMinutes: Bool { get }

    func readStatus() async throws -> DS1923Status
    func readClockState() async throws -> (date: Date, isRunning: Bool)
    func readClock() async throws -> Date
    func readCalibration(model: ThermochronModel) async throws -> DS1923CalibrationData
    func readMissionData(progress: (@Sendable (Double) -> Void)?) async throws -> DS1923MissionData
    func forceConversion() async throws -> DS1923RealTimeReading
    func syncClock(to date: Date) async throws
    func haltClock() async throws
    func stopMission() async throws
    func clearMemory() async throws
    func startMission(config: DS1923MissionConfig) async throws
    func readMemoryPages(range: ClosedRange<Int>) async throws -> [(page: Int, bytes: [UInt8])]
}
