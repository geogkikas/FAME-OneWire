import XCTest
@testable import OneWireCore

final class DS1923CalibrationTests: XCTestCase {
    func testRawTemperatureDecoding16BitAnd8Bit() {
        // 16-bit: 25.0 C -> (25 + 41) * 512 = 33792 = 0x8400 -> lo=0x00, hi=0x84
        XCTAssertEqual(DS1923Calibration.rawTemperatureCelsius(lowByte: 0x00, highByte: 0x84, highResolution: true), 25.0, accuracy: 0.001)
        // 8-bit: 25.0 C -> hi=0x84 -> 132/2 - 41 = 25.0
        XCTAssertEqual(DS1923Calibration.rawTemperatureCelsius(lowByte: 0x00, highByte: 0x84, highResolution: false), 25.0, accuracy: 0.001)
    }

    func testRawHumidityDecoding16BitAnd8Bit() {
        // 16-bit: 50.0%RH -> ADVAL = 50*0.0307 + 0.958 = 2.493 -> IVAL = round(2.493*4096/5.02) = 2034 -> raw = 2034 << 4 = 0x7F20
        let rh16 = DS1923Calibration.rawHumidityPercent(lowByte: 0x20, highByte: 0x7F, highResolution: true)
        XCTAssertEqual(rh16, 50.0, accuracy: 0.1)

        // 8-bit: hi = 0x7F (127) -> ADVAL = 127*5.02/256 = 2.4904 -> (2.4904 - 0.958)/0.0307 = 49.915%RH
        let rh8 = DS1923Calibration.rawHumidityPercent(lowByte: 0x00, highByte: 0x7F, highResolution: false)
        XCTAssertEqual(rh8, 49.915, accuracy: 0.1)
    }

    func testTemperatureCompensationDatasheetVector() {
        // Exact DS1923 datasheet example:
        // T = 70.0 C, H_corr = 24.445 %RH -> H_Tcorr = 30.291 %RH
        let compensated = DS1923Calibration.temperatureCompensateHumidity(
            correctedRH: 24.445,
            temperatureC: 70.0
        )
        XCTAssertEqual(compensated, 30.291, accuracy: 0.01)
    }

    func testSaturationDriftClampingToggle() {
        let clamped = DS1923Calibration.applySaturationDriftAndClamp(
            humiditySeries: [98.0, 102.4, 99.5],
            temperaturesC: [25.0, 25.0, 25.0],
            sampleRateSeconds: 3600,
            limitTo100Percent: true
        )
        XCTAssertEqual(clamped[1], 100.0, accuracy: 0.001)

        let unclamped = DS1923Calibration.applySaturationDriftAndClamp(
            humiditySeries: [98.0, 102.4, 99.5],
            temperaturesC: [25.0, 25.0, 25.0],
            sampleRateSeconds: 3600,
            limitTo100Percent: false
        )
        XCTAssertGreaterThan(unclamped[1], 100.0)
    }
}
