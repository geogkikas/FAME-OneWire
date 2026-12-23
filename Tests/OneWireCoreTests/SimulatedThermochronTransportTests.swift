import XCTest
@testable import OneWireCore

final class SimulatedThermochronTransportTests: XCTestCase {
    func testAllSupportedModelsSimulateEndToEnd() async throws {
        for model in ThermochronModel.allCases {
            let sim = SimulatedThermochronTransport(model: model)
            try await sim.open()
            let devices = try await sim.searchDevices(alarmingOnly: false)
            XCTAssertEqual(devices.count, 2, "Expected adapter ID + sensor ROM for \(model.displayName)")
            let rom = sim.deviceROM

            let driver: any ThermochronDriver = switch rom.familyCode {
            case 0x21: DS1921Driver(transport: sim, rom: rom)
            case 0x53: DS1925Driver(transport: sim, rom: rom)
            default: DS1923Driver(transport: sim, rom: rom)
            }

            let status = try await driver.readStatus()
            XCTAssertEqual(status.deviceModel, model)
            XCTAssertEqual(status.humidityLoggingEnabled, model.supportsHumidity)

            let mission = try await driver.readMissionData(progress: nil)
            XCTAssertEqual(mission.samples.count, 24, "Expected 24 seeded samples for \(model.displayName)")
            XCTAssertNotNil(mission.samples.first?.calibratedTemperatureC)

            let xlsx = XLSXTemplateExporter.exportTemplateWorkbook(data: mission, unit: .celsius)
            let text = String(decoding: xlsx, as: UTF8.self)
            XCTAssertTrue(text.contains("1-Wire/iButton Part Number: \(model.displayName)"))
            XCTAssertEqual(text.contains("xl/worksheets/sheet2.xml"), model.supportsHumidity)
        }
    }
}
