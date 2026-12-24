import Foundation

public struct DS1923CalibrationData: Sendable, Equatable {
    // Temperature calibration (0x0240..0x0247)
    public let tr2: Double
    public let tc2: Double
    public let tr3: Double
    public let tc3: Double
    public let coeffA: Double
    public let coeffB: Double
    public let coeffC: Double

    // Humidity calibration (0x0248..0x0253)
    public let hr1: Double
    public let hc1: Double
    public let hr2: Double
    public let hc2: Double
    public let hr3: Double
    public let hc3: Double
    public let rhCoeffA: Double
    public let rhCoeffB: Double
    public let rhCoeffC: Double

    public static let identity = DS1923CalibrationData(
        tr2: 0, tc2: 0, tr3: 50, tc3: 50,
        hr1: 20, hc1: 20, hr2: 60, hc2: 60, hr3: 90, hc3: 90
    )

    public init(
        tr2: Double, tc2: Double, tr3: Double, tc3: Double,
        tr1: Double = 60.0,
        hr1: Double = 20, hc1: Double = 20,
        hr2: Double = 60, hc2: Double = 60,
        hr3: Double = 90, hc3: Double = 90
    ) {
        self.tr2 = tr2
        self.tc2 = tc2
        self.tr3 = tr3
        self.tc3 = tc3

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

        self.hr1 = hr1
        self.hc1 = hc1
        self.hr2 = hr2
        self.hc2 = hc2
        self.hr3 = hr3
        self.hc3 = hc3

        let rhErr1 = hc1 - hr1
        let rhErr2 = hc2 - hr2
        let rhErr3 = hc3 - hr3
        let hr1Sq = hr1 * hr1
        let hr2Sq = hr2 * hr2
        let hr3Sq = hr3 * hr3

        let rhDenom = (hr2Sq - hr1Sq) * (hr3 - hr1) + (hr3Sq - hr1Sq) * (hr1 - hr2)
        if abs(rhDenom) > 1e-9 && abs(hr2Sq - hr1Sq) > 1e-9 {
            let rhNumB = (hr2Sq - hr1Sq) * (rhErr3 - rhErr1) + hr3Sq * (rhErr1 - rhErr2) + hr1Sq * (rhErr2 - rhErr1)
            let b = rhNumB / rhDenom
            let a = (rhErr2 - rhErr1 + b * (hr1 - hr2)) / (hr2Sq - hr1Sq)
            let c = rhErr1 - a * hr1Sq - b * hr1
            self.rhCoeffA = a
            self.rhCoeffB = b
            self.rhCoeffC = c
        } else {
            self.rhCoeffA = 0
            self.rhCoeffB = 0
            self.rhCoeffC = 0
        }
    }

    /// Parses calibration Page 18 (0x0240..0x025F).
    public init(page18: [UInt8], offset: Double = 41.0, tr1: Double = 60.0) {
        guard page18.count >= 8 else {
            self = .identity
            return
        }
        func decodeTemp(_ hi: UInt8, _ lo: UInt8) -> Double {
            Double(hi) / 2.0 + Double(lo) / 512.0 - offset
        }
        func decodeRH(_ hi: UInt8, _ lo: UInt8) -> Double {
            let word = (Int(hi) * 256) + Int(lo)
            return ((Double(word) * 5.02 / 65536.0) - 0.958) / 0.0307
        }

        let tr2 = decodeTemp(page18[0], page18[1])
        let tc2 = decodeTemp(page18[2], page18[3])
        let tr3 = decodeTemp(page18[4], page18[5])
        let tc3 = decodeTemp(page18[6], page18[7])

        if page18.count >= 20 {
            let hr1 = decodeRH(page18[8], page18[9])
            let hc1 = decodeRH(page18[10], page18[11])
            let hr2 = decodeRH(page18[12], page18[13])
            let hc2 = decodeRH(page18[14], page18[15])
            let hr3 = decodeRH(page18[16], page18[17])
            let hc3 = decodeRH(page18[18], page18[19])
            self.init(
                tr2: tr2, tc2: tc2, tr3: tr3, tc3: tc3,
                tr1: tr1,
                hr1: hr1, hc1: hc1, hr2: hr2, hc2: hc2, hr3: hr3, hc3: hc3
            )
        } else {
            self.init(tr2: tr2, tc2: tc2, tr3: tr3, tc3: tc3, tr1: tr1)
        }
    }

    public func correctTemperature(_ rawC: Double) -> Double {
        rawC - (coeffA * rawC * rawC + coeffB * rawC + coeffC)
    }

    public func correctHumidity(_ rawRH: Double) -> Double {
        rawRH - (rhCoeffA * rawRH * rawRH + rhCoeffB * rawRH + rhCoeffC)
    }
}

public enum DS1923Calibration {
    public static func rawTemperatureCelsius(
        lowByte: UInt8,
        highByte: UInt8,
        highResolution: Bool,
        offset: Double = 41.0
    ) -> Double {
        if highResolution {
            return Double(highByte) / 2.0 + Double(lowByte) / 512.0 - offset
        } else {
            return Double(highByte) / 2.0 - offset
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

    /// Temperature compensation formula from the DS1923 datasheet (p. 51):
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

    /// Exact DS1923 datasheet Software Saturation Drift Compensation (pp. 51–52) and optional 0%–100% clamping.
    /// HScorr = HTcorr - sum_{k=1..N} [ (0.0156 * ARH_k * 2.54^(-0.3502 * k)) / (1 + (T_k - 25) / 100) ]
    public static func applySaturationDriftAndClamp(
        humiditySeries: [Double],
        temperaturesC: [Double],
        sampleRateSeconds: Int,
        applySaturationDrift: Bool,
        limitTo0And100Percent: Bool
    ) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(humiditySeries.count)

        let rate = max(1, sampleRateSeconds)
        var elapsedHighSeconds = 0
        var hourSumRH = 0.0
        var hourSumT = 0.0
        var hourSampleCount = 0
        var completedHourIndex = 0
        var accumulatedDrift = 0.0

        for (idx, rh) in humiditySeries.enumerated() {
            let temp = idx < temperaturesC.count ? temperaturesC[idx] : 25.0
            var adjusted = rh

            if applySaturationDrift {
                if rh >= 70.0 {
                    hourSumRH += rh
                    hourSumT += temp
                    hourSampleCount += 1
                    elapsedHighSeconds += rate

                    while elapsedHighSeconds >= 3600 {
                        completedHourIndex += 1
                        let arh = hourSumRH / Double(max(1, hourSampleCount))
                        let tk = hourSumT / Double(max(1, hourSampleCount))
                        let term = (0.0156 * arh * pow(2.54, -0.3502 * Double(completedHourIndex))) / (1.0 + (tk - 25.0) / 100.0)
                        accumulatedDrift += term
                        elapsedHighSeconds -= 3600
                        if elapsedHighSeconds > 0 {
                            hourSumRH = rh
                            hourSumT = temp
                            hourSampleCount = 1
                        } else {
                            hourSumRH = 0
                            hourSumT = 0
                            hourSampleCount = 0
                        }
                    }
                    adjusted = rh - accumulatedDrift
                } else {
                    elapsedHighSeconds = 0
                    hourSumRH = 0
                    hourSumT = 0
                    hourSampleCount = 0
                    completedHourIndex = 0
                    accumulatedDrift = 0
                }
            }

            if limitTo0And100Percent {
                adjusted = min(100.0, max(0.0, adjusted))
            }
            result.append(adjusted)
        }
        return result
    }
}
