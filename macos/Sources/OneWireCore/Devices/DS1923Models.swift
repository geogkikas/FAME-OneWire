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

public enum DS1923Resolution: String, CaseIterable, Sendable, Codable {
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
    public let deviceModel: ThermochronModel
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
        deviceModel: ThermochronModel = .ds1923,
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
        self.deviceModel = deviceModel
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

    public var dataLogLayout: DS1923DataLogLayout {
        DS1923DataLogLayout(
            tempEnabled: tempLoggingEnabled,
            humidityEnabled: humidityLoggingEnabled,
            tempHighRes: tempHighResolution,
            humidityHighRes: humidityHighResolution,
            totalBytes: deviceModel.dataLogCapacityBytes
        )
    }

    public var capacitySamples: Int {
        dataLogLayout.capacitySamples
    }
}

/// Single source of truth for DS1923 Data-Log memory partitioning and sample capacity.
public struct DS1923DataLogLayout: Sendable, Equatable {
    public let tempStartPage: Int
    public let rhStartPage: Int
    public let tempPartitionBytes: Int
    public let rhPartitionBytes: Int
    public let tempBytesPerSample: Int
    public let rhBytesPerSample: Int
    public let capacitySamples: Int

    public init(tempEnabled: Bool, humidityEnabled: Bool, tempHighRes: Bool, humidityHighRes: Bool, totalBytes: Int = 8192) {
        self.tempBytesPerSample = tempEnabled ? (tempHighRes ? 2 : 1) : 0
        self.rhBytesPerSample = humidityEnabled ? (humidityHighRes ? 2 : 1) : 0
        self.tempStartPage = 128

        if !tempEnabled {
            self.rhStartPage = 128
        } else {
            switch (tempHighRes, humidityHighRes) {
            case (false, false), (true, true): self.rhStartPage = 256 // 0x2000
            case (false, true): self.rhStartPage = 208                // 0x1A00
            case (true, false): self.rhStartPage = 288                // 0x2400
            }
        }

        let tempBytes = humidityEnabled ? ((rhStartPage - tempStartPage) * 32) : totalBytes
        let rhBytes = totalBytes - (tempEnabled ? ((rhStartPage - tempStartPage) * 32) : 0)
        self.tempPartitionBytes = tempBytes
        self.rhPartitionBytes = rhBytes

        if tempEnabled && humidityEnabled {
            self.capacitySamples = min(tempBytes / tempBytesPerSample, rhBytes / rhBytesPerSample)
        } else if tempEnabled {
            self.capacitySamples = tempBytes / tempBytesPerSample
        } else if humidityEnabled {
            self.capacitySamples = rhBytes / rhBytesPerSample
        } else {
            self.capacitySamples = 0
        }
    }
}

public struct DS1923MissionConfig: Sendable, Equatable, Codable {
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

    public var maxSamples: Int {
        maxSamples(for: .ds1923)
    }

    public static let quickSampleRates: [(label: String, seconds: Int)] = [
        ("30s", 30),
        ("1m", 60),
        ("5m", 300),
        ("10m", 600),
        ("15m", 900),
        ("30m", 1800)
    ]

    public func maxSamples(for model: ThermochronModel) -> Int {
        DS1923DataLogLayout(
            tempEnabled: enableTemperature,
            humidityEnabled: model.supportsHumidity && enableHumidity,
            tempHighRes: !model.isDS1921 && temperatureResolution == .high11Or12Bit,
            humidityHighRes: model.supportsHumidity && humidityResolution == .high11Or12Bit,
            totalBytes: model.dataLogCapacityBytes
        ).capacitySamples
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

public enum DS1923HumidityQCFlag: String, Sendable, Equatable {
    case ok = "OK"
    case clampedOver100 = "CLAMPED_OVER_100"
    case invalidBelow0 = "INVALID_BELOW_0"
}

public struct DS1923HumidityEvaluation: Sendable, Equatable {
    public let value: Double?
    public let qcFlag: DS1923HumidityQCFlag

    public init(value: Double?, qcFlag: DS1923HumidityQCFlag) {
        self.value = value
        self.qcFlag = qcFlag
    }
}

public struct DS1923MissionData: Sendable, Equatable {
    public let rom: ROMAddress
    public let status: DS1923Status
    public let calibration: DS1923CalibrationData
    public let samples: [DS1923Sample]

    public func evaluatedHumidityValues(
        factoryCalibrated: Bool = true,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool = true,
        limitSaturationDrift: Bool
    ) -> [DS1923HumidityEvaluation?] {
        let unclamped = humidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: false
        )
        return unclamped.map { maybeRH in
            guard let rh = maybeRH else { return nil }
            if rh < 0.0 {
                return DS1923HumidityEvaluation(value: nil, qcFlag: .invalidBelow0)
            }
            if limitSaturationDrift && rh > 100.0 {
                return DS1923HumidityEvaluation(value: 100.0, qcFlag: .clampedOver100)
            }
            return DS1923HumidityEvaluation(value: rh, qcFlag: .ok)
        }
    }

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
