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
        XCTAssertEqual(decoded.count, 2)
    }

    func testMissionConfigDurationScalesPerModel() {
        var config = DS1923MissionConfig()
        config.sampleRateSeconds = 60
        config.enableTemperature = true
        config.enableHumidity = false
        config.temperatureResolution = .low8Bit

        XCTAssertEqual(config.maxSamples(for: .ds1921G), 2048)
        XCTAssertEqual(config.maxSamples(for: .ds1923), 8192)
        XCTAssertEqual(config.maxSamples(for: .ds1925), 122_880)

        XCTAssertNotEqual(config.formattedMaxDuration(for: .ds1921G), config.formattedMaxDuration(for: .ds1923))
        XCTAssertNotEqual(config.formattedMaxDuration(for: .ds1925), config.formattedMaxDuration(for: .ds1923))
        XCTAssertEqual(config.formattedMaxDuration(for: .ds1921G), "1d 10h 8m")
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

    func testDewPointCalculationAndInvalidGuards() {
        let dp = DS1923DewPoint.celsius(tempC: 25.0, rhPercent: 50.0)
        XCTAssertNotNil(dp)
        XCTAssertEqual(dp ?? 0, 13.84, accuracy: 0.15)

        XCTAssertNil(DS1923DewPoint.celsius(tempC: 25.0, rhPercent: 0.0))
        XCTAssertNil(DS1923DewPoint.celsius(tempC: 25.0, rhPercent: -5.0))
        XCTAssertNil(DS1923DewPoint.celsius(tempC: .nan, rhPercent: 50.0))
        XCTAssertNil(DS1923DewPoint.celsius(tempC: 25.0, rhPercent: .infinity))
    }

    func testAliasSanitizer() {
        XCTAssertEqual(DS1923AliasSanitizer.sanitizeForFilename("Lab / Fridge: #1"), "Lab_Fridge_1")
        XCTAssertEqual(DS1923AliasSanitizer.sanitizeForFilename("   "), "")
        XCTAssertEqual(DS1923AliasSanitizer.sanitizeForFilename("HA-07_North"), "HA-07_North")
    }

    func testMissionSummarySDDewPointAndAlarmBreaches() throws {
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
            humidityHighResolution: true,
            sampleRateSeconds: 600,
            startDelayMinutes: 0,
            missionStartDate: Date(timeIntervalSince1970: 1_750_000_000),
            sampleCount: 3,
            totalDeviceSamples: 100,
            rolloverOccurred: false,
            tempAlarmLow: 18.0,
            tempAlarmHigh: 26.0,
            humidityAlarmLow: 30.0,
            humidityAlarmHigh: 70.0
        )

        let d0 = Date(timeIntervalSince1970: 1_750_000_000)
        let d1 = Date(timeIntervalSince1970: 1_750_000_600)
        let d2 = Date(timeIntervalSince1970: 1_750_001_200)
        let samples = [
            DS1923Sample(index: 0, timestamp: d0, rawTemperatureC: 20.0, calibratedTemperatureC: 20.0, rawHumidityPercent: 50.0),
            DS1923Sample(index: 1, timestamp: d1, rawTemperatureC: 28.0, calibratedTemperatureC: 28.0, rawHumidityPercent: 80.0),
            DS1923Sample(index: 2, timestamp: d2, rawTemperatureC: 22.0, calibratedTemperatureC: 22.0, rawHumidityPercent: -5.0)
        ]
        let data = DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: samples)
        let summary = DS1923MissionSummary(
            data: data,
            unit: .celsius,
            factoryCalibrated: false,
            tempCompensated: false,
            saturationDriftCompensated: false,
            limitSaturationDrift: false
        )

        // temps = [20, 28, 22] -> mean = 23.333..., sample SD = sqrt((( -3.333)^2 + (4.667)^2 + (-1.333)^2)/2) = 4.1633
        XCTAssertEqual(summary.tempSD ?? -1, 4.1633, accuracy: 0.01)
        // validRH = [50, 80] -> mean = 65, sample SD = sqrt((15^2 + 15^2)/1) = 21.2132
        XCTAssertEqual(summary.rhSD ?? -1, 21.2132, accuracy: 0.01)
        XCTAssertNotNil(summary.dewPointMeanC)
        XCTAssertNotNil(summary.dewPointMaxC)
        XCTAssertFalse(summary.dewPointMeanC?.isNaN ?? true)
        XCTAssertEqual(summary.tempAlarmBreachCount, 1)
        XCTAssertEqual(summary.rhAlarmBreachCount, 1)
        XCTAssertEqual(summary.alarmBreachDurationSeconds, 600, accuracy: 0.1)
    }

    func testMissionSummaryQuartilesUseR7Interpolation() throws {
        let rom = try ROMAddress(hexString: "8800000083A7D741")
        let status = DS1923Status(
            isMissionActive: false,
            isWaitingForTemperatureAlarm: false,
            isOscillatorEnabled: false,
            isMemoryCleared: false,
            rolloverEnabled: false,
            sutaEnabled: false,
            tempLoggingEnabled: true,
            humidityLoggingEnabled: true,
            tempHighResolution: true,
            humidityHighResolution: true,
            sampleRateSeconds: 60,
            startDelayMinutes: 0,
            missionStartDate: nil,
            sampleCount: 5,
            totalDeviceSamples: 5,
            rolloverOccurred: false,
            tempAlarmLow: nil,
            tempAlarmHigh: nil,
            humidityAlarmLow: nil,
            humidityAlarmHigh: nil
        )
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let vals: [(Double, Double)] = [(10, 40), (20, 50), (30, 60), (40, 70), (50, 80)]
        let samples = vals.enumerated().map { idx, pair in
            DS1923Sample(
                index: idx,
                timestamp: base.addingTimeInterval(Double(idx * 60)),
                rawTemperatureC: pair.0,
                calibratedTemperatureC: pair.0,
                rawHumidityPercent: pair.1
            )
        }
        let data = DS1923MissionData(rom: rom, status: status, calibration: .identity, samples: samples)
        let summary = DS1923MissionSummary(
            data: data,
            unit: .celsius,
            factoryCalibrated: false,
            tempCompensated: false,
            saturationDriftCompensated: false,
            limitSaturationDrift: false
        )

        XCTAssertEqual(summary.tempMin ?? -1, 10.0, accuracy: 0.001)
        XCTAssertEqual(summary.tempQ25 ?? -1, 20.0, accuracy: 0.001)
        XCTAssertEqual(summary.tempMean ?? -1, 30.0, accuracy: 0.001)
        XCTAssertEqual(summary.tempQ75 ?? -1, 40.0, accuracy: 0.001)
        XCTAssertEqual(summary.tempMax ?? -1, 50.0, accuracy: 0.001)

        XCTAssertEqual(summary.rhMin ?? -1, 40.0, accuracy: 0.001)
        XCTAssertEqual(summary.rhQ25 ?? -1, 50.0, accuracy: 0.001)
        XCTAssertEqual(summary.rhMean ?? -1, 60.0, accuracy: 0.001)
        XCTAssertEqual(summary.rhQ75 ?? -1, 70.0, accuracy: 0.001)
        XCTAssertEqual(summary.rhMax ?? -1, 80.0, accuracy: 0.001)
    }
}
