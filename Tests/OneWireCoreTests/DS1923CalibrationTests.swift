import XCTest
@testable import OneWireCore

final class DS1923CalibrationTests: XCTestCase {
    func testRawTemperatureDecoding16BitAnd8Bit() {
        XCTAssertEqual(DS1923Calibration.rawTemperatureCelsius(lowByte: 0x00, highByte: 0x84, highResolution: true), 25.0, accuracy: 0.001)
        XCTAssertEqual(DS1923Calibration.rawTemperatureCelsius(lowByte: 0x00, highByte: 0x84, highResolution: false), 25.0, accuracy: 0.001)
    }

    func testRawHumidityDecoding16BitAnd8Bit() {
        let rh16 = DS1923Calibration.rawHumidityPercent(lowByte: 0x20, highByte: 0x7F, highResolution: true)
        XCTAssertEqual(rh16, 50.0, accuracy: 0.1)

        let rh8 = DS1923Calibration.rawHumidityPercent(lowByte: 0x00, highByte: 0x7F, highResolution: false)
        XCTAssertEqual(rh8, 49.915, accuracy: 0.1)
    }

    func testTemperatureSoftwareCorrectionDatasheetExamplePage49() {
        // DS1923.pdf page 49 numerical example:
        // Tr2 = -10.1297, Tr3 = 24.6483, Tc2 = -10.0625, Tc3 = 24.5 -> Tc = 22.5 -> Tcorr = 22.647275
        let cal = DS1923CalibrationData(tr2: -10.1297, tc2: -10.0625, tr3: 24.6483, tc3: 24.5)
        XCTAssertEqual(cal.coeffA, 0.000175, accuracy: 0.00001)
        XCTAssertEqual(cal.coeffB, -0.008741, accuracy: 0.00005)
        XCTAssertEqual(cal.coeffC, -0.039332, accuracy: 0.0005)
        XCTAssertEqual(cal.correctTemperature(22.5), 22.647275, accuracy: 0.002)
    }

    func testHumiditySoftwareCorrectionDatasheetExamplePage50() {
        // DS1923.pdf page 50 numerical example:
        // Hr1=20, Hr2=60, Hr3=90, Hc1=17.65, Hc2=56.41, Hc3=89.57 -> Hc=8.9 -> Hcorr=9.8
        let cal = DS1923CalibrationData(
            tr2: 0, tc2: 0, tr3: 50, tc3: 50,
            hr1: 20.0, hc1: 17.65,
            hr2: 60.0, hc2: 56.41,
            hr3: 90.0, hc3: 89.57
        )
        XCTAssertEqual(cal.rhCoeffA, 0.001948, accuracy: 0.00002)
        XCTAssertEqual(cal.rhCoeffB, -0.186810, accuracy: 0.0005)
        XCTAssertEqual(cal.rhCoeffC, 0.607143, accuracy: 0.005)
        XCTAssertEqual(cal.correctHumidity(8.9), 9.8, accuracy: 0.05)
    }

    func testTemperatureCompensationDatasheetVectorPage51() {
        // DS1923.pdf page 51 numerical example:
        // T = 70.0 C, H_corr = 24.445 %RH -> H_Tcorr = 30.291 %RH
        let compensated = DS1923Calibration.temperatureCompensateHumidity(
            correctedRH: 24.445,
            temperatureC: 70.0
        )
        XCTAssertEqual(compensated, 30.291, accuracy: 0.01)
    }

    func testSaturationDriftCompensationDatasheetExamplePage52() {
        // DS1923.pdf page 52 numerical example (N = 8 hours at >= 70%RH):
        let temps = [25.1, 25.0, 24.9, 25.0, 25.1, 25.1, 25.0, 24.9]
        let rhs = [91.1, 92.5, 92.9, 93.1, 93.2, 93.3, 93.6, 93.70207]
        let compensated = DS1923Calibration.applySaturationDriftAndClamp(
            humiditySeries: rhs,
            temperaturesC: temps,
            sampleRateSeconds: 3600,
            applySaturationDrift: true,
            limitTo0And100Percent: false
        )
        XCTAssertEqual(compensated.last ?? 0, 90.24319, accuracy: 0.02)
    }

    func testClamp0To100Toggle() {
        let clamped = DS1923Calibration.applySaturationDriftAndClamp(
            humiditySeries: [-1.5, 50.0, 102.4],
            temperaturesC: [25.0, 25.0, 25.0],
            sampleRateSeconds: 3600,
            applySaturationDrift: false,
            limitTo0And100Percent: true
        )
        XCTAssertEqual(clamped[0], 0.0, accuracy: 0.001)
        XCTAssertEqual(clamped[2], 100.0, accuracy: 0.001)

        let unclamped = DS1923Calibration.applySaturationDriftAndClamp(
            humiditySeries: [-1.5, 50.0, 102.4],
            temperaturesC: [25.0, 25.0, 25.0],
            sampleRateSeconds: 3600,
            applySaturationDrift: false,
            limitTo0And100Percent: false
        )
        XCTAssertLessThan(unclamped[0], 0.0)
        XCTAssertGreaterThan(unclamped[2], 100.0)
    }

    func testDS1922TTemperatureOffsetAndTr1() {
        let model = ThermochronModel.ds1922T
        XCTAssertEqual(model.tempOffsetC, 1.0)
        XCTAssertEqual(model.tempTr1, 90.0)
        XCTAssertFalse(model.supportsHumidity)

        let raw100 = DS1923Calibration.rawTemperatureCelsius(
            lowByte: 0x00,
            highByte: 202,
            highResolution: true,
            offset: model.tempOffsetC
        )
        XCTAssertEqual(raw100, 100.0, accuracy: 0.0001)

        let cal = DS1923CalibrationData(
            tr2: 20.0, tc2: 20.5,
            tr3: 120.0, tc3: 120.0,
            tr1: model.tempTr1
        )
        XCTAssertEqual(cal.correctTemperature(20.5), 20.0, accuracy: 0.01)
    }

    func testSaturationDriftNeverModifiesBelow70PercentAndReducesAbove70AfterOneHour() {
        let series = [55.0, 69.9, 85.0, 85.0, 60.0]
        let temps = [25.0, 25.0, 25.0, 25.0, 25.0]

        let withoutDrift = DS1923Calibration.applySaturationDriftAndClamp(
            humiditySeries: series,
            temperaturesC: temps,
            sampleRateSeconds: 3600,
            applySaturationDrift: false,
            limitTo0And100Percent: false
        )
        let withDrift = DS1923Calibration.applySaturationDriftAndClamp(
            humiditySeries: series,
            temperaturesC: temps,
            sampleRateSeconds: 3600,
            applySaturationDrift: true,
            limitTo0And100Percent: false
        )

        // < 70 %RH samples must remain completely unchanged
        XCTAssertEqual(withDrift[0], withoutDrift[0], accuracy: 0.000001)
        XCTAssertEqual(withDrift[1], withoutDrift[1], accuracy: 0.000001)
        XCTAssertEqual(withDrift[4], withoutDrift[4], accuracy: 0.000001)

        // >= 70 %RH samples at >= 1 hour must be strictly reduced
        XCTAssertLessThan(withDrift[2], withoutDrift[2])
        XCTAssertLessThan(withDrift[3], withDrift[2])
    }
}
