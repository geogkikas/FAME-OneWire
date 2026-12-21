import Foundation

/// Estimates DS1923 battery wear from the permanent hardware `Total Device Samples` counter (0x0223..0x0225).
/// The DS1923 has no hardware voltage sensor; age (5–10 years) and ambient temperature also affect cell life.
public struct DS1923BatteryEstimate: Sendable, Equatable {
    public enum HealthTier: String, Sendable, Equatable {
        case good
        case moderate
        case aging
        case replaceSoon

        public var label: String {
            switch self {
            case .good: return "Good"
            case .moderate: return "Moderate"
            case .aging: return "Aging"
            case .replaceSoon: return "Replace Soon"
            }
        }
    }

    public let totalDeviceSamples: Int
    public let referenceBudgetSamples: Int
    public let estimatedUsedPercent: Double
    public let tier: HealthTier
    public let idleClockWarning: Bool

    public init(status: DS1923Status) {
        self.totalDeviceSamples = status.totalDeviceSamples
        let isSlowTempOnly = !status.humidityLoggingEnabled && !status.tempHighResolution
        let budget = isSlowTempOnly ? 1_000_000 : 500_000
        self.referenceBudgetSamples = budget

        let usedPct = min(100.0, max(0.0, Double(status.totalDeviceSamples) / Double(budget) * 100.0))
        self.estimatedUsedPercent = usedPct

        if usedPct < 50.0 {
            self.tier = .good
        } else if usedPct < 75.0 {
            self.tier = .moderate
        } else if usedPct < 90.0 {
            self.tier = .aging
        } else {
            self.tier = .replaceSoon
        }

        self.idleClockWarning = !status.isMissionActive && status.isOscillatorEnabled
    }
}

/// Summary statistics and quality-control counts for a downloaded DS1923 mission.
public struct DS1923MissionSummary: Sendable, Equatable {
    public let tempMin: Double?
    public let tempMean: Double?
    public let tempMax: Double?
    public let rhMin: Double?
    public let rhMean: Double?
    public let rhMax: Double?
    public let negativeRHCount: Int
    public let over100RHCount: Int
    public let durationSeconds: TimeInterval
    public let sampleCount: Int

    public init(
        data: DS1923MissionData,
        unit: TemperatureUnit,
        factoryCalibrated: Bool,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool,
        limitSaturationDrift: Bool
    ) {
        let temps = data.samples.compactMap(\.calibratedTemperatureC).map { unit.convert(fromCelsius: $0) }
        if let tMin = temps.min(), let tMax = temps.max(), !temps.isEmpty {
            self.tempMin = tMin
            self.tempMax = tMax
            self.tempMean = temps.reduce(0.0, +) / Double(temps.count)
        } else {
            self.tempMin = nil
            self.tempMean = nil
            self.tempMax = nil
        }

        let unclampedRH = data.humidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: false
        ).compactMap { $0 }

        self.over100RHCount = unclampedRH.filter { $0 > 100.0 }.count

        let evaluations = data.evaluatedHumidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        ).compactMap { $0 }

        self.negativeRHCount = evaluations.filter { $0.qcFlag == .invalidBelow0 }.count

        let validRH = evaluations.compactMap(\.value)
        if let hMin = validRH.min(), let hMax = validRH.max(), !validRH.isEmpty {
            self.rhMin = hMin
            self.rhMax = hMax
            self.rhMean = validRH.reduce(0.0, +) / Double(validRH.count)
        } else {
            self.rhMin = nil
            self.rhMean = nil
            self.rhMax = nil
        }

        self.sampleCount = data.samples.count
        if let first = data.samples.first?.timestamp, let last = data.samples.last?.timestamp, data.samples.count > 1 {
            self.durationSeconds = max(0, last.timeIntervalSince(first))
        } else {
            self.durationSeconds = 0
        }
    }
}

public extension DS1923MissionConfig {
    var effectiveSampleRateSeconds: Int {
        useOneSecondTest ? 1 : max(1, sampleRateSeconds)
    }

    var maxDurationSeconds: TimeInterval {
        TimeInterval(maxSamples * effectiveSampleRateSeconds)
    }

    func estimatedEndDate(from start: Date = Date()) -> Date {
        start.addingTimeInterval(TimeInterval(max(0, startDelayMinutes) * 60) + maxDurationSeconds)
    }

    var formattedMaxDuration: String {
        let totalMinutes = Int(maxDurationSeconds / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        var parts: [String] = []
        if days > 0 { parts.append("\(days)d") }
        if hours > 0 { parts.append("\(hours)h") }
        if minutes > 0 || parts.isEmpty { parts.append("\(minutes)m") }
        return parts.joined(separator: " ")
    }
}

public struct DS1923StudyPreset: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var config: DS1923MissionConfig

    public init(id: UUID = UUID(), name: String, config: DS1923MissionConfig) {
        self.id = id
        self.name = name
        self.config = config
    }

    public static let builtInDefaults: [DS1923StudyPreset] = {
        var standard = DS1923MissionConfig()
        standard.sampleRateSeconds = 600
        standard.temperatureResolution = .high11Or12Bit
        standard.humidityResolution = .low8Bit
        standard.enableRollover = false
        standard.synchronizeClock = true

        var highResShort = DS1923MissionConfig()
        highResShort.sampleRateSeconds = 60
        highResShort.temperatureResolution = .high11Or12Bit
        highResShort.humidityResolution = .high11Or12Bit
        highResShort.enableRollover = false
        highResShort.synchronizeClock = true

        var longTerm8Bit = DS1923MissionConfig()
        longTerm8Bit.sampleRateSeconds = 900
        longTerm8Bit.temperatureResolution = .low8Bit
        longTerm8Bit.humidityResolution = .low8Bit
        longTerm8Bit.enableRollover = true
        longTerm8Bit.synchronizeClock = true

        return [
            DS1923StudyPreset(name: "ISMED-CLIM Standard (10 min, 0.0625°C / 0.6%RH)", config: standard),
            DS1923StudyPreset(name: "High-Res Short (1 min, 0.0625°C / 0.04%RH)", config: highResShort),
            DS1923StudyPreset(name: "Long-Term 8-Bit (15 min, 0.5°C / 0.6%RH)", config: longTerm8Bit)
        ]
    }()
}
