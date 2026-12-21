import Foundation

public struct DS1923CalibrationData: Sendable, Equatable {
    public let tr2: Double
    public let tc2: Double
    public let tr3: Double
    public let tc3: Double

    /// Quadratic error coefficients (T_corr = Tc - (a*Tc^2 + b*Tc + c))
    public let coeffA: Double
    public let coeffB: Double
    public let coeffC: Double

    public static let identity = DS1923CalibrationData(tr2: 0, tc2: 0, tr3: 50, tc3: 50)

    public init(tr2: Double, tc2: Double, tr3: Double, tc3: Double) {
        self.tr2 = tr2
        self.tc2 = tc2
        self.tr3 = tr3
        self.tc3 = tc3

        let tr1 = 60.0
        let err2 = tc2 - tr2
        let err3 = tc3 - tr3
        let err1 = err2

        let denom = (tr2 * tr2 - tr1 * tr1) * (tr3 - tr1) + (tr3 * tr3 - tr1 * tr1) * (tr1 - tr2)
        if abs(denom) > 1e-9 && abs(tr2 * tr2 - tr1 * tr1) > 1e-9 {
            let b = ((tr2 * tr2 - tr1 * tr1) * (err3 - err1)) / denom
            let a = (b * (tr1 - tr2)) / (tr2 * tr2 - tr1 * tr1)
            let c = err1 - a * tr1 * tr1 - b * tr1
            self.coeffA = a
            self.coeffB = b
            self.coeffC = c
        } else {
            self.coeffA = 0
            self.coeffB = 0
            self.coeffC = 0
        }
    }

    /// Parses calibration Page 18 (0x0240..0x025F).
    public init(page18: [UInt8]) {
        guard page18.count >= 8 else {
            self = .identity
            return
        }
        func decodeTemp(_ hi: UInt8, _ lo: UInt8) -> Double {
            Double(hi) / 2.0 + Double(lo) / 512.0 - 41.0
        }
        let tr2 = decodeTemp(page18[0], page18[1])
        let tc2 = decodeTemp(page18[2], page18[3])
        let tr3 = decodeTemp(page18[4], page18[5])
        let tc3 = decodeTemp(page18[6], page18[7])
        self.init(tr2: tr2, tc2: tc2, tr3: tr3, tc3: tc3)
    }

    public func correctTemperature(_ rawC: Double) -> Double {
        rawC - (coeffA * rawC * rawC + coeffB * rawC + coeffC)
    }
}

public enum DS1923Calibration {
    public static func rawTemperatureCelsius(lowByte: UInt8, highByte: UInt8, highResolution: Bool) -> Double {
        if highResolution {
            return Double(highByte) / 2.0 + Double(lowByte) / 512.0 - 41.0
        } else {
            return Double(highByte) / 2.0 - 41.0
        }
    }

    public static func rawHumidityPercent(lowByte: UInt8, highByte: UInt8, highResolution: Bool) -> Double {
        let adval: Double
        if highResolution {
            let ival = ((Int(highByte) * 256) + Int(lowByte)) / 16
            adval = (Double(ival) * 5.02) / 4096.0
        } else {
            adval = (Double(highByte) * 5.02) / 256.0
        }
        return (adval - 0.958) / 0.0307
    }

    /// Temperature compensation formula from the DS1923 datasheet:
    /// H_Tcorr = (H_corr * K + alpha*dT - beta*dT^2) / (K + gamma*dT - delta*dT^2)
    public static func temperatureCompensateHumidity(correctedRH: Double, temperatureC: Double) -> Double {
        let k = 0.0307
        let alpha = 0.0035
        let beta = 0.000043
        let gamma = temperatureC > 15.0 ? 0.00001 : -0.00005
        let delta = 0.000002
        let dt = temperatureC - 25.0

        let num = correctedRH * k + alpha * dt - beta * dt * dt
        let den = k + gamma * dt - delta * dt * dt
        guard abs(den) > 1e-9 else { return correctedRH }
        return num / den
    }

    /// Applies optional saturation drift clamping (100.0 %RH cap) and drift tracking for sustained >=70%RH exposure.
    public static func applySaturationDriftAndClamp(
        humiditySeries: [Double],
        temperaturesC: [Double],
        sampleRateSeconds: Int,
        limitTo100Percent: Bool
    ) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(humiditySeries.count)

        let hoursPerSample = max(Double(sampleRateSeconds), 1.0) / 3600.0
        var continuousHighHours = 0.0

        for (idx, rh) in humiditySeries.enumerated() {
            let temp = idx < temperaturesC.count ? temperaturesC[idx] : 25.0
            var adjusted = rh

            if rh >= 70.0 {
                continuousHighHours += hoursPerSample
                if continuousHighHours >= 1.0 {
                    let k = floor(continuousHighHours)
                    let drift = (0.0156 * rh * 2.54 - 0.3502 * k) / (1.0 + (temp - 25.0) / 100.0)
                    if drift > 0 && drift < 15.0 {
                        adjusted = rh - drift * 0.05
                    }
                }
            } else {
                continuousHighHours = 0.0
            }

            if limitTo100Percent {
                adjusted = min(100.0, max(0.0, adjusted))
            }
            result.append(adjusted)
        }
        return result
    }
}
