import Foundation

public enum TemperatureUnit: String, CaseIterable, Sendable {
    case celsius = "C"
    case fahrenheit = "F"

    public var label: String {
        switch self {
        case .celsius: return "°C"
        case .fahrenheit: return "°F"
        }
    }

    public func convert(fromCelsius c: Double) -> Double {
        switch self {
        case .celsius: return c
        case .fahrenheit: return c * 9.0 / 5.0 + 32.0
        }
    }
}

public enum DS1923Resolution: String, CaseIterable, Sendable {
    case low8Bit
    case high11Or12Bit

    public var tempDescription: String {
        switch self {
        case .low8Bit: return "0.5 °C (8-bit)"
        case .high11Or12Bit: return "0.0625 °C (11-bit)"
        }
    }

    public var humidityDescription: String {
        switch self {
        case .low8Bit: return "0.6 %RH (8-bit)"
        case .high11Or12Bit: return "0.04 %RH (12-bit)"
        }
    }
}

public enum SearchMode: String, CaseIterable, Sendable {
    case normal = "Show Normal Devices"
    case alarming = "Show Alarming Devices"
    case chain = "Show Chain Mode Devices"
    case paused = "Pause All Searching"
}

public struct DS1923Status: Sendable, Equatable {
    public let isMissionActive: Bool
    public let isWaitingForTemperatureAlarm: Bool
    public let isOscillatorEnabled: Bool
    public let isMemoryCleared: Bool
    public let rolloverEnabled: Bool
    public let sutaEnabled: Bool
    public let tempLoggingEnabled: Bool
    public let humidityLoggingEnabled: Bool
    public let tempHighResolution: Bool
    public let humidityHighResolution: Bool
    public let sampleRateSeconds: Int
    public let startDelayMinutes: Int
    public let missionStartDate: Date?
    public let firstSampleTimestamp: Date?
    public let sampleCount: Int
    public let totalDeviceSamples: Int
    public let rolloverOccurred: Bool
    public let tempAlarmLow: Double?
    public let tempAlarmHigh: Double?
    public let humidityAlarmLow: Double?
    public let humidityAlarmHigh: Double?

    public init(
        isMissionActive: Bool,
        isWaitingForTemperatureAlarm: Bool,
        isOscillatorEnabled: Bool,
        isMemoryCleared: Bool,
        rolloverEnabled: Bool,
        sutaEnabled: Bool,
        tempLoggingEnabled: Bool,
        humidityLoggingEnabled: Bool,
        tempHighResolution: Bool,
        humidityHighResolution: Bool,
        sampleRateSeconds: Int,
        startDelayMinutes: Int,
        missionStartDate: Date?,
        firstSampleTimestamp: Date? = nil,
        sampleCount: Int,
        totalDeviceSamples: Int = 0,
        rolloverOccurred: Bool = false,
        tempAlarmLow: Double?,
        tempAlarmHigh: Double?,
        humidityAlarmLow: Double?,
        humidityAlarmHigh: Double?
    ) {
        self.isMissionActive = isMissionActive
        self.isWaitingForTemperatureAlarm = isWaitingForTemperatureAlarm
        self.isOscillatorEnabled = isOscillatorEnabled
        self.isMemoryCleared = isMemoryCleared
        self.rolloverEnabled = rolloverEnabled
        self.sutaEnabled = sutaEnabled
        self.tempLoggingEnabled = tempLoggingEnabled
        self.humidityLoggingEnabled = humidityLoggingEnabled
        self.tempHighResolution = tempHighResolution
        self.humidityHighResolution = humidityHighResolution
        self.sampleRateSeconds = sampleRateSeconds
        self.startDelayMinutes = startDelayMinutes
        self.missionStartDate = missionStartDate
        self.firstSampleTimestamp = firstSampleTimestamp ?? missionStartDate
        self.sampleCount = sampleCount
        self.totalDeviceSamples = totalDeviceSamples
        self.rolloverOccurred = rolloverOccurred
        self.tempAlarmLow = tempAlarmLow
        self.tempAlarmHigh = tempAlarmHigh
        self.humidityAlarmLow = humidityAlarmLow
        self.humidityAlarmHigh = humidityAlarmHigh
    }
}

public struct DS1923MissionConfig: Sendable, Equatable {
    public var synchronizeClock: Bool = true
    public var enableRollover: Bool = true
    public var useOneSecondTest: Bool = false
    public var sampleRateSeconds: Int = 600
    public var startDelayMinutes: Int = 0

    public var enableTemperature: Bool = true
    public var temperatureResolution: DS1923Resolution = .low8Bit
    public var enableTempAlarms: Bool = false
    public var tempLowAlarmC: Double = -10.0
    public var tempHighAlarmC: Double = 40.0
    public var enableSUTA: Bool = false

    public var enableHumidity: Bool = true
    public var humidityResolution: DS1923Resolution = .low8Bit
    public var enableHumidityAlarms: Bool = false
    public var humidityLowAlarmRH: Double = 20.0
    public var humidityHighAlarmRH: Double = 80.0

    public init() {}

    /// Exact DS1923 capacity table from the OneWireViewer manual (2048 / 2560 / 4096 / 8192 readings).
    public var maxSamples: Int {
        switch (enableTemperature, enableHumidity, temperatureResolution, humidityResolution) {
        case (true, false, .low8Bit, _), (false, true, _, .low8Bit):
            return 8192
        case (true, false, .high11Or12Bit, _), (false, true, _, .high11Or12Bit):
            return 4096
        case (true, true, .low8Bit, .low8Bit):
            return 4096
        case (true, true, .high11Or12Bit, .high11Or12Bit):
            return 2048
        case (true, true, _, _):
            return 2560 // One Low & One High
        case (false, false, _, _):
            return 0
        }
    }
}

public struct DS1923Sample: Sendable, Equatable, Identifiable {
    public let index: Int
    public let timestamp: Date
    public let rawTemperatureC: Double?
    public let calibratedTemperatureC: Double?
    public let rawHumidityPercent: Double?

    public var id: Int { index }
}

public struct DS1923RealTimeReading: Sendable, Equatable {
    public let timestamp: Date
    public let temperatureC: Double
    public let humidityPercent: Double
}

public struct DS1923MissionData: Sendable, Equatable {
    public let rom: ROMAddress
    public let status: DS1923Status
    public let calibration: DS1923CalibrationData
    public let samples: [DS1923Sample]

    public func humidityValues(
        factoryCalibrated: Bool = true,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool = false,
        limitSaturationDrift: Bool
    ) -> [Double?] {
        let rawList: [Double?] = samples.map { sample in
            guard let rawRH = sample.rawHumidityPercent else { return nil }
            let hCorr = factoryCalibrated ? calibration.correctHumidity(rawRH) : rawRH
            if tempCompensated, let t = sample.calibratedTemperatureC {
                return DS1923Calibration.temperatureCompensateHumidity(correctedRH: hCorr, temperatureC: t)
            }
            return hCorr
        }

        let validIndices = rawList.indices.filter { rawList[$0] != nil }
        let validRH = validIndices.compactMap { rawList[$0] }
        let validT = validIndices.map { samples[$0].calibratedTemperatureC ?? 25.0 }
        let adjusted = DS1923Calibration.applySaturationDriftAndClamp(
            humiditySeries: validRH,
            temperaturesC: validT,
            sampleRateSeconds: status.sampleRateSeconds,
            applySaturationDrift: saturationDriftCompensated,
            limitTo0And100Percent: limitSaturationDrift
        )

        var output = rawList
        for (offset, idx) in validIndices.enumerated() {
            output[idx] = adjusted[offset]
        }
        return output
    }
}
