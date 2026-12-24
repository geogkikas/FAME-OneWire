import XCTest
@testable import OneWireCore

final class XLSXTemplateExporterTests: XCTestCase {
    private func makeSampleMission() throws -> DS1923MissionData {
        var raw: [UInt8] = [0x41, 0xA2, 0x5B, 0x19, 0x00, 0x00, 0x00]
        raw.append(OneWireCRC.crc8(raw))
        let rom = try ROMAddress(wireBytes: raw)

        let status = DS1923Status(
            isMissionActive: true,
            isWaitingForTemperatureAlarm: false,
            isOscillatorEnabled: true,
            isMemoryCleared: false,
            rolloverEnabled: false,
            sutaEnabled: false,
            tempLoggingEnabled: true,
            humidityLoggingEnabled: true,
            tempHighResolution: true,
            humidityHighResolution: false,
            sampleRateSeconds: 300,
            startDelayMinutes: 0,
            missionStartDate: Date(timeIntervalSince1970: 1_750_000_000),
            sampleCount: 2,
            tempAlarmLow: nil,
            tempAlarmHigh: nil,
            humidityAlarmLow: nil,
            humidityAlarmHigh: nil
        )

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let d0 = utcCal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 17, minute: 31, second: 1))!
        let d1 = utcCal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 17, minute: 36, second: 1))!

        let samples = [
            DS1923Sample(
                index: 0,
                timestamp: d0,
                rawTemperatureC: 26.879,
                calibratedTemperatureC: 26.879,
                rawHumidityPercent: 49.695
            ),
            DS1923Sample(
                index: 1,
                timestamp: d1,
                rawTemperatureC: 27.066,
                calibratedTemperatureC: 27.066,
                rawHumidityPercent: -2.0
            )
        ]

        return DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: samples)
    }

    func testExportTemplateWorkbookStructureAndPlainValues() throws {
        let mission = try makeSampleMission()
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!

        let xlsxData = XLSXTemplateExporter.exportTemplateWorkbook(
            data: mission,
            unit: .celsius,
            factoryCalibrated: true,
            tempCompensated: false,
            saturationDriftCompensated: false,
            limitSaturationDrift: true,
            calendar: utcCal
        )

        // Valid ZIP local file header magic bytes: PK\x03\x04
        XCTAssertGreaterThan(xlsxData.count, 500)
        XCTAssertEqual(Array(xlsxData.prefix(4)), [0x50, 0x4B, 0x03, 0x04])

        // Since ZIP uses STORE (uncompressed), XML parts can be inspected directly
        let text = String(decoding: xlsxData, as: UTF8.self)
        XCTAssertTrue(text.contains("xl/workbook.xml"))
        XCTAssertTrue(text.contains("xl/worksheets/sheet1.xml"))
        XCTAssertTrue(text.contains("xl/worksheets/sheet2.xml"))
        XCTAssertTrue(text.contains("name=\"temperature\""))
        XCTAssertTrue(text.contains("name=\"humidity\""))

        // Verify 10-column headers
        for header in ["Date/Time", "Unit", "Value", "Date", "Time", "Year", "Month", "Day", "Hour", "Minute"] {
            XCTAssertTrue(text.contains("<t>\(header)</t>"), "Missing header \(header)")
        }

        // Verify Excel ISO date/time number formats in styles.xml
        XCTAssertTrue(text.contains("formatCode=\"yyyy-mm-dd hh:mm\""))
        XCTAssertTrue(text.contains("formatCode=\"yyyy-mm-dd\""))
        XCTAssertTrue(text.contains("formatCode=\"hh:mm\""))

        // Verify metadata and plain values (no Excel formulas) on both sheets
        XCTAssertTrue(text.contains("1-Wire/iButton Part Number: DS1923"))
        XCTAssertTrue(text.contains("Factory Temperature Calibration:  true"))
        XCTAssertTrue(text.contains("Factory Humidity Calibration (Page 18):  true"))
        XCTAssertTrue(text.contains("Temperature Compensated Humidity:  false"))
        XCTAssertTrue(text.contains("Saturation Drift Compensated:  false"))
        XCTAssertTrue(text.contains("Limit Humidity to 0-100%:  true"))
        XCTAssertTrue(text.contains("Negative RH Handling:  blank (flagged INVALID_BELOW_0)"))
        XCTAssertTrue(text.contains("<v>26.879</v>"))
        XCTAssertTrue(text.contains("<v>49.695</v>"))

        // 2026-06-01 = Excel serial 46174
        let serials = XLSXTemplateExporter.excelDateSerials(for: mission.samples[0].timestamp, calendar: utcCal)
        XCTAssertEqual(serials.dateOnly, 46174)
        XCTAssertTrue(text.contains("t=\"n\" s=\"1\"><v>46174."))
        XCTAssertTrue(text.contains("t=\"n\" s=\"2\"><v>46174</v>"))
        XCTAssertTrue(text.contains("t=\"n\" s=\"3\"><v>0."))
        XCTAssertTrue(text.contains("<v>2026</v>"))
        XCTAssertFalse(text.contains("<f>"), "Template export must not include Excel formulas")

        // Verify suggested filename ends with .xlsx
        let filename = XLSXTemplateExporter.suggestedTemplateFilename(participantID: "HA07", partNumber: 1, data: mission)
        XCTAssertTrue(filename.hasPrefix("HA07_ibutton_TEMPLATE_part1_"))
        XCTAssertTrue(filename.hasSuffix(".xlsx"))
    }

    func testTempOnlyDeviceExportsSingleTemperatureSheet() throws {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = try XCTUnwrap(utcCal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 17, minute: 31)))

        let status = DS1923Status(
            deviceModel: .ds1922L,
            isMissionActive: true,
            isWaitingForTemperatureAlarm: false,
            isOscillatorEnabled: true,
            isMemoryCleared: false,
            rolloverEnabled: false,
            sutaEnabled: false,
            tempLoggingEnabled: true,
            humidityLoggingEnabled: false,
            tempHighResolution: true,
            humidityHighResolution: false,
            sampleRateSeconds: 300,
            startDelayMinutes: 0,
            missionStartDate: start,
            firstSampleTimestamp: start,
            sampleCount: 1,
            totalDeviceSamples: 100,
            rolloverOccurred: false,
            tempAlarmLow: nil,
            tempAlarmHigh: nil,
            humidityAlarmLow: nil,
            humidityAlarmHigh: nil
        )
        var raw: [UInt8] = [0x41, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06]
        raw.append(OneWireCRC.crc8(raw))
        let rom = try ROMAddress(wireBytes: raw)
        let mission = DS1923MissionData(
            rom: rom,
            status: status,
            calibration: .identity,
            samples: [
                DS1923Sample(index: 0, timestamp: start, rawTemperatureC: 22.5, calibratedTemperatureC: 22.5, rawHumidityPercent: nil)
            ]
        )

        let xlsx = XLSXTemplateExporter.exportTemplateWorkbook(data: mission, unit: .celsius, calendar: utcCal)
        let text = String(decoding: xlsx, as: UTF8.self)
        XCTAssertTrue(text.contains("xl/worksheets/sheet1.xml"))
        XCTAssertTrue(text.contains("name=\"temperature\""))
        XCTAssertTrue(text.contains("1-Wire/iButton Part Number: DS1922L"))
        XCTAssertFalse(text.contains("xl/worksheets/sheet2.xml"))
        XCTAssertFalse(text.contains("Factory Humidity Calibration"))
    }
}
