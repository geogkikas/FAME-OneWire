import XCTest
@testable import OneWireCore

final class DS1923AnalyticsTests: XCTestCase {
    private func makeStatus(totalDeviceSamples: Int, isMissionActive: Bool, isOscillatorEnabled: Bool, humidityEnabled: Bool = true, tempHighRes: Bool = true) -> DS1923Status {
        DS1923Status(
            isMissionActive: isMissionActive,
            isWaitingForTemperatureAlarm: false,
            isOscillatorEnabled: isOscillatorEnabled,
            isMemoryCleared: false,
            rolloverEnabled: false,
            sutaEnabled: false,
            tempLoggingEnabled: true,
            humidityLoggingEnabled: humidityEnabled,
            tempHighResolution: tempHighRes,
            humidityHighResolution: false,
            sampleRateSeconds: 600,
            startDelayMinutes: 0,
            missionStartDate: Date(timeIntervalSince1970: 1_750_000_000),
            sampleCount: 2,
            totalDeviceSamples: totalDeviceSamples,
            rolloverOccurred: false,
            tempAlarmLow: nil,
            tempAlarmHigh: nil,
            humidityAlarmLow: nil,
            humidityAlarmHigh: nil
        )
    }

    func testBatteryEstimateTiersAndIdleClockWarning() {
        let good = DS1923BatteryEstimate(status: makeStatus(totalDeviceSamples: 20_000, isMissionActive: false, isOscillatorEnabled: true))
        XCTAssertEqual(good.tier, .good)
        XCTAssertEqual(good.referenceBudgetSamples, 500_000)
        XCTAssertTrue(good.idleClockWarning)

        let moderate = DS1923BatteryEstimate(status: makeStatus(totalDeviceSamples: 300_000, isMissionActive: true, isOscillatorEnabled: true))
        XCTAssertEqual(moderate.tier, .moderate)
        XCTAssertFalse(moderate.idleClockWarning)

        let aging = DS1923BatteryEstimate(status: makeStatus(totalDeviceSamples: 400_000, isMissionActive: false, isOscillatorEnabled: false))
        XCTAssertEqual(aging.tier, .aging)
        XCTAssertFalse(aging.idleClockWarning)

        let replace = DS1923BatteryEstimate(status: makeStatus(totalDeviceSamples: 475_000, isMissionActive: false, isOscillatorEnabled: false))
        XCTAssertEqual(replace.tier, .replaceSoon)

        let tempOnly = DS1923BatteryEstimate(status: makeStatus(totalDeviceSamples: 475_000, isMissionActive: false, isOscillatorEnabled: false, humidityEnabled: false, tempHighRes: false))
        XCTAssertEqual(tempOnly.referenceBudgetSamples, 1_000_000)
        XCTAssertEqual(tempOnly.tier, .good)
    }

    func testMissionConfigDurationAndEstimatedEndDate() {
        var config = DS1923MissionConfig()
        config.enableTemperature = true
        config.enableHumidity = true
        config.temperatureResolution = .high11Or12Bit
        config.humidityResolution = .low8Bit
        config.sampleRateSeconds = 600
        config.startDelayMinutes = 30

        XCTAssertEqual(config.maxSamples, 2560)
        XCTAssertEqual(config.effectiveSampleRateSeconds, 600)
        XCTAssertEqual(config.maxDurationSeconds, 1_536_000, accuracy: 0.1)
        XCTAssertEqual(config.formattedMaxDuration, "17d 18h 40m")

        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let expectedEnd = start.addingTimeInterval(30 * 60 + 1_536_000)
        XCTAssertEqual(config.estimatedEndDate(from: start), expectedEnd)

        config.useOneSecondTest = true
        XCTAssertEqual(config.effectiveSampleRateSeconds, 1)
        XCTAssertEqual(config.formattedMaxDuration, "42m")
    }

    func testStudyPresetCodableRoundTrip() throws {
        let presets = DS1923StudyPreset.builtInDefaults
        let encoded = try JSONEncoder().encode(presets)
        let decoded = try JSONDecoder().decode([DS1923StudyPreset].self, from: encoded)
        XCTAssertEqual(decoded, presets)
        XCTAssertEqual(decoded.count, 3)
    }

    func testMissionSummaryAndSuggestedStudyFilename() throws {
        var raw: [UInt8] = [0x41, 0xA2, 0x5B, 0x19, 0x00, 0x00, 0x00]
        raw.append(OneWireCRC.crc8(raw))
        let rom = try ROMAddress(wireBytes: raw)
        let status = makeStatus(totalDeviceSamples: 100, isMissionActive: true, isOscillatorEnabled: true)
        let d0 = Date(timeIntervalSince1970: 1_750_000_000)
        let d1 = Date(timeIntervalSince1970: 1_750_086_400)
        let samples = [
            DS1923Sample(index: 0, timestamp: d0, rawTemperatureC: 20.0, calibratedTemperatureC: 20.0, rawHumidityPercent: -5.0),
            DS1923Sample(index: 1, timestamp: d1, rawTemperatureC: 30.0, calibratedTemperatureC: 30.0, rawHumidityPercent: 103.0)
        ]
        let data = DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: samples)

        let summary = DS1923MissionSummary(
            data: data,
            unit: .celsius,
            factoryCalibrated: true,
            tempCompensated: false,
            saturationDriftCompensated: false,
            limitSaturationDrift: true
        )
        XCTAssertEqual(summary.tempMin ?? -1, 20.0, accuracy: 0.001)
        XCTAssertEqual(summary.tempMean ?? -1, 25.0, accuracy: 0.001)
        XCTAssertEqual(summary.tempMax ?? -1, 30.0, accuracy: 0.001)
        XCTAssertEqual(summary.negativeRHCount, 1)
        XCTAssertEqual(summary.over100RHCount, 1)
        XCTAssertEqual(summary.rhMin ?? -1, 100.0, accuracy: 0.001)
        XCTAssertEqual(summary.rhMax ?? -1, 100.0, accuracy: 0.001)
        XCTAssertEqual(summary.durationSeconds, 86_400, accuracy: 0.1)

        let studyName = CSVExporter.suggestedStudyFilename(participantID: "HA07", partNumber: 2, suffix: "HUM", data: data)
        XCTAssertTrue(studyName.hasPrefix("HA07_ibutton_HUM_part2_"))
        XCTAssertTrue(studyName.hasSuffix(".csv"))

        let fallbackName = CSVExporter.suggestedStudyFilename(participantID: "  ", partNumber: nil, suffix: "TEMP", data: data)
        XCTAssertEqual(fallbackName, "DS1923_\(rom.hexString)_temp.csv")
    }
}
