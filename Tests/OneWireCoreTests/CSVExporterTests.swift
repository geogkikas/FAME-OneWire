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
            ),
            DS1923Sample(
                index: 2,
                timestamp: Date(timeIntervalSince1970: 1_750_001_200),
                rawTemperatureC: 24.5,
                calibratedTemperatureC: 24.5,
                rawHumidityPercent: -5.0
            )
        ]

        return DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: samples)
    }

    func testWindowsTemperatureCSVFormat() throws {
        let mission = try makeSampleMission()
        let csv = CSVExporter.exportTemperatureCSV(data: mission, unit: .celsius)
        let lines = csv.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "1-Wire/iButton Part Number: DS1923")
        XCTAssertEqual(lines[1], "1-Wire/iButton Registration Number: \(mission.rom.hexString)")
        XCTAssertEqual(lines[2], "Mission in Progress?  false")
        XCTAssertEqual(lines[5], "Sample Rate:  Every 600 second(s)")
        XCTAssertEqual(lines[8], "Roll Over Enabled?  true(no rollover occurred)")
        XCTAssertEqual(lines[12], "Temperature Logging:  0.0625 C")
        XCTAssertEqual(lines[15], "Data Logging:  0.04 %RH")
        XCTAssertEqual(lines[18], "Exported By:  FAME Hygrochron Classic (macOS)")
        XCTAssertEqual(lines[19], "Date/Time Format:  yyyy-MM-dd HH:mm:ss (local)")
        XCTAssertEqual(lines[20], "Factory Temperature Calibration:  true")
        XCTAssertEqual(lines[21], "")
        XCTAssertEqual(lines[22], "Date/Time,Unit,Value")
        XCTAssertTrue(lines[23].hasSuffix(",C,23.5"))
        XCTAssertTrue(lines[24].hasSuffix(",C,24"))

        // Verify yyyy-MM-dd HH:mm:ss date format
        let dateRegex = try NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},"#)
        let range = NSRange(lines[23].startIndex..., in: lines[23])
        XCTAssertNotNil(dateRegex.firstMatch(in: lines[23], range: range))

        let csvF = CSVExporter.exportTemperatureCSV(data: mission, unit: .fahrenheit)
        XCTAssertTrue(csvF.contains(",F,74.3"))
    }

    func testWindowsHumidityCSVFormatAndSaturationClamp() throws {
        let mission = try makeSampleMission()
        let clamped = CSVExporter.exportHumidityCSV(data: mission, tempCompensated: false, saturationDriftCompensated: false, limitSaturationDrift: true)
        let lines = clamped.components(separatedBy: "\n")
        XCTAssertEqual(lines[18], "Exported By:  FAME Hygrochron Classic (macOS)")
        XCTAssertEqual(lines[19], "Date/Time Format:  yyyy-MM-dd HH:mm:ss (local)")
        XCTAssertEqual(lines[20], "Factory Humidity Calibration (Page 18):  true")
        XCTAssertEqual(lines[21], "Temperature Compensated Humidity:  false")
        XCTAssertEqual(lines[22], "Saturation Drift Compensated:  false")
        XCTAssertEqual(lines[23], "Limit Humidity to 0-100%:  true")
        XCTAssertEqual(lines[24], "Negative RH Handling:  blank (flagged INVALID_BELOW_0)")
        XCTAssertEqual(lines[25], "")
        XCTAssertEqual(lines[26], "Date/Time,Unit,Value,QC_Flag")
        XCTAssertTrue(clamped.contains(",%RH,50,OK\n"))
        XCTAssertTrue(clamped.contains(",%RH,100,CLAMPED_OVER_100\n"))
        XCTAssertTrue(clamped.contains(",%RH,,INVALID_BELOW_0\n"))

        let unclamped = CSVExporter.exportHumidityCSV(data: mission, tempCompensated: false, saturationDriftCompensated: false, limitSaturationDrift: false)
        XCTAssertTrue(unclamped.contains("Limit Humidity to 0-100%:  false"))
        XCTAssertTrue(unclamped.contains(",%RH,102.5,OK\n"))
        XCTAssertTrue(unclamped.contains(",%RH,,INVALID_BELOW_0\n"))
    }

    func testCombinedCSVContainsISO8601AndMetadataHeader() throws {
        let mission = try makeSampleMission()
        let csv = CSVExporter.exportCombinedCSV(
            data: mission,
            unit: .celsius,
            tempCompensated: true,
            limitSaturationDrift: true
        )
        let lines = csv.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "1-Wire/iButton Part Number: DS1923")
        XCTAssertEqual(lines[1], "1-Wire/iButton Registration Number: \(mission.rom.hexString)")
        XCTAssertEqual(lines[2], "Mission in Progress?  false")
        XCTAssertEqual(lines[5], "Sample Rate:  Every 600 second(s)")
        XCTAssertEqual(lines[8], "Roll Over Enabled?  true(no rollover occurred)")
        XCTAssertEqual(lines[12], "Temperature Logging:  0.0625 C")
        XCTAssertEqual(lines[15], "Data Logging:  0.04 %RH")
        XCTAssertEqual(lines[18], "Exported By:  FAME Hygrochron Classic (macOS)")
        XCTAssertEqual(lines[19], "Date/Time Format:  yyyy-MM-dd HH:mm:ss (local)")
        XCTAssertEqual(lines[20], "Factory Temperature Calibration:  true")
        XCTAssertEqual(lines[21], "Factory Humidity Calibration (Page 18):  true")
        XCTAssertEqual(lines[22], "Temperature Compensated Humidity:  true")
        XCTAssertEqual(lines[23], "Saturation Drift Compensated:  true")
        XCTAssertEqual(lines[24], "Limit Humidity to 0-100%:  true")
        XCTAssertEqual(lines[25], "Negative RH Handling:  blank (flagged INVALID_BELOW_0)")
        XCTAssertEqual(lines[26], "")
        XCTAssertEqual(lines[27], "Date/Time,Temperature (C),Humidity (%RH),RH_QC_Flag")

        let rowRegex = try NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},23\.5,"#)
        let range = NSRange(lines[28].startIndex..., in: lines[28])
        XCTAssertNotNil(rowRegex.firstMatch(in: lines[28], range: range))
        XCTAssertTrue(lines[28].hasSuffix(",OK"))
        XCTAssertTrue(lines[29].hasSuffix(",100,CLAMPED_OVER_100"))
        XCTAssertTrue(lines[30].hasSuffix(",24.5,,INVALID_BELOW_0"))
    }
}
