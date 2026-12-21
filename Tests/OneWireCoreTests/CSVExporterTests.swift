import XCTest
@testable import OneWireCore

final class CSVExporterTests: XCTestCase {
    private func makeSampleMission() throws -> DS1923MissionData {
        var raw: [UInt8] = [0x41, 0xA2, 0x5B, 0x19, 0x00, 0x00, 0x00]
        raw.append(OneWireCRC.crc8(raw))
        let rom = try ROMAddress(wireBytes: raw)

        let status = DS1923Status(
            isMissionActive: false,
            isWaitingForTemperatureAlarm: false,
            isOscillatorEnabled: true,
            isMemoryCleared: false,
            rolloverEnabled: true,
            sutaEnabled: false,
            tempLoggingEnabled: true,
            humidityLoggingEnabled: true,
            tempHighResolution: true,
            humidityHighResolution: true,
            sampleRateSeconds: 600,
            startDelayMinutes: 0,
            missionStartDate: Date(timeIntervalSince1970: 1_750_000_000),
            sampleCount: 2,
            tempAlarmLow: nil,
            tempAlarmHigh: nil,
            humidityAlarmLow: nil,
            humidityAlarmHigh: nil
        )

        let samples = [
            DS1923Sample(
                index: 0,
                timestamp: Date(timeIntervalSince1970: 1_750_000_000),
                rawTemperatureC: 23.5,
                calibratedTemperatureC: 23.5,
                rawHumidityPercent: 50.0
            ),
            DS1923Sample(
                index: 1,
                timestamp: Date(timeIntervalSince1970: 1_750_000_600),
                rawTemperatureC: 24.0,
                calibratedTemperatureC: 24.0,
                rawHumidityPercent: 102.5
            )
        ]

        return DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: samples)
    }

    func testWindowsTemperatureCSVFormat() throws {
        let mission = try makeSampleMission()
        let csv = CSVExporter.exportTemperatureCSV(data: mission, unit: .celsius)
        let lines = csv.components(separatedBy: "\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines[0], "1-Wire/iButton Part Number: DS1923")
        XCTAssertEqual(lines[1], "1-Wire/iButton Registration Number: \(mission.rom.hexString)")
        XCTAssertEqual(lines[2], "Date/Time,Unit,Value")
        XCTAssertTrue(lines[3].contains(",C,23.500"))
        XCTAssertTrue(lines[4].contains(",C,24.000"))

        let csvF = CSVExporter.exportTemperatureCSV(data: mission, unit: .fahrenheit)
        XCTAssertTrue(csvF.contains(",F,74.300"))
    }

    func testWindowsHumidityCSVFormatAndSaturationClamp() throws {
        let mission = try makeSampleMission()
        let clamped = CSVExporter.exportHumidityCSV(data: mission, tempCompensated: false, limitSaturationDrift: true)
        XCTAssertTrue(clamped.contains("Date/Time,Unit,Value"))
        XCTAssertTrue(clamped.contains(",%RH,50.000"))
        XCTAssertTrue(clamped.contains(",%RH,100.000"))

        let unclamped = CSVExporter.exportHumidityCSV(data: mission, tempCompensated: false, limitSaturationDrift: false)
        XCTAssertTrue(unclamped.contains(",%RH,102.500"))
    }

    func testCombinedCSVContainsISO8601AndMetadataHeader() throws {
        let mission = try makeSampleMission()
        let csv = CSVExporter.exportCombinedCSV(
            data: mission,
            unit: .celsius,
            tempCompensated: true,
            limitSaturationDrift: true
        )
        XCTAssertTrue(csv.contains("# Part Number: DS1923"))
        XCTAssertTrue(csv.contains("# Temp Compensated Humidity: true"))
        XCTAssertTrue(csv.contains("Timestamp (ISO-8601),Temperature (°C),Humidity (%RH)"))
    }
}
