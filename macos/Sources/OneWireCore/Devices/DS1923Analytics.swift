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

/// Dew point calculation using the Magnus formula.
public enum DS1923DewPoint {
    /// Returns dew point in °C, or `nil` if inputs are non-finite or `rhPercent <= 0`.
    public static func celsius(tempC: Double, rhPercent: Double) -> Double? {
        guard tempC.isFinite, rhPercent.isFinite, rhPercent > 0.0 else { return nil }
        let a = 17.625
        let b = 243.04
        let gamma = log(rhPercent / 100.0) + (a * tempC) / (b + tempC)
        let denom = a - gamma
        guard denom != 0 else { return nil }
        let dp = (b * gamma) / denom
        return dp.isFinite ? dp : nil
    }
}

/// Sanitizes custom sensor aliases before embedding them in exported filenames.
public enum DS1923AliasSanitizer {
    public static func sanitizeForFilename(_ alias: String) -> String {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var result = ""
        var prevUnderscore = false
        for scalar in trimmed.unicodeScalars {
            let isAllowed = (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || (scalar.value >= 65 && scalar.value <= 90) // A-Z
                || (scalar.value >= 97 && scalar.value <= 122) // a-z
                || scalar == "_" || scalar == "-"
            if isAllowed {
                result.unicodeScalars.append(scalar)
                prevUnderscore = false
            } else if !prevUnderscore {
                result.append("_")
                prevUnderscore = true
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }
}

/// Summary statistics and quality-control counts for a downloaded DS1923 mission.
public struct DS1923MissionSummary: Sendable, Equatable {
    public let tempMin: Double?
    public let tempQ25: Double?
    public let tempMean: Double?
    public let tempQ75: Double?
    public let tempMax: Double?
    public let tempSD: Double?
    public let rhMin: Double?
    public let rhQ25: Double?
    public let rhMean: Double?
    public let rhQ75: Double?
    public let rhMax: Double?
    public let rhSD: Double?
    public let dewPointMeanC: Double?
    public let dewPointMaxC: Double?
    public let tempAlarmBreachCount: Int
    public let rhAlarmBreachCount: Int
    public let alarmBreachDurationSeconds: TimeInterval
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
        if !temps.isEmpty {
            let sortedTemps = temps.sorted()
            let mean = temps.reduce(0.0, +) / Double(temps.count)
            self.tempMin = sortedTemps.first
            self.tempQ25 = Self.percentile(0.25, sorted: sortedTemps)
            self.tempMax = sortedTemps.last
            self.tempQ75 = Self.percentile(0.75, sorted: sortedTemps)
            self.tempMean = mean
            self.tempSD = Self.sampleSD(values: temps, mean: mean)
        } else {
            self.tempMin = nil
            self.tempQ25 = nil
            self.tempMean = nil
            self.tempQ75 = nil
            self.tempMax = nil
            self.tempSD = nil
        }

        let unclampedRH = data.humidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: false
        ).compactMap { $0 }

        self.over100RHCount = unclampedRH.filter { $0 > 100.0 }.count

        let evalsByIndex = data.evaluatedHumidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )
        let evaluations = evalsByIndex.compactMap { $0 }

        self.negativeRHCount = evaluations.filter { $0.qcFlag == .invalidBelow0 }.count

        let validRH = evaluations.compactMap(\.value)
        if !validRH.isEmpty {
            let sortedRH = validRH.sorted()
            let mean = validRH.reduce(0.0, +) / Double(validRH.count)
            self.rhMin = sortedRH.first
            self.rhQ25 = Self.percentile(0.25, sorted: sortedRH)
            self.rhMax = sortedRH.last
            self.rhQ75 = Self.percentile(0.75, sorted: sortedRH)
            self.rhMean = mean
            self.rhSD = Self.sampleSD(values: validRH, mean: mean)
        } else {
            self.rhMin = nil
            self.rhQ25 = nil
            self.rhMean = nil
            self.rhQ75 = nil
            self.rhMax = nil
            self.rhSD = nil
        }

        var dewPoints: [Double] = []
        var tBreaches = 0
        var hBreaches = 0
        var anyBreachSamples = 0
        let status = data.status

        for (idx, sample) in data.samples.enumerated() {
            let tempC = sample.calibratedTemperatureC
            let rhVal = evalsByIndex[idx]?.value

            if let tC = tempC, let rh = rhVal, let dp = DS1923DewPoint.celsius(tempC: tC, rhPercent: rh) {
                dewPoints.append(dp)
            }

            var tBreached = false
            if let tC = tempC {
                if let low = status.tempAlarmLow, tC < low { tBreached = true }
                if let high = status.tempAlarmHigh, tC > high { tBreached = true }
            }
            if tBreached { tBreaches += 1 }

            var hBreached = false
            if let rh = rhVal {
                if let low = status.humidityAlarmLow, rh < low { hBreached = true }
                if let high = status.humidityAlarmHigh, rh > high { hBreached = true }
            }
            if hBreached { hBreaches += 1 }

            if tBreached || hBreached {
                anyBreachSamples += 1
            }
        }

        if !dewPoints.isEmpty {
            self.dewPointMeanC = dewPoints.reduce(0.0, +) / Double(dewPoints.count)
            self.dewPointMaxC = dewPoints.max()
        } else {
            self.dewPointMeanC = nil
            self.dewPointMaxC = nil
        }

        self.tempAlarmBreachCount = tBreaches
        self.rhAlarmBreachCount = hBreaches
        self.alarmBreachDurationSeconds = TimeInterval(anyBreachSamples * max(1, status.sampleRateSeconds))

        self.sampleCount = data.samples.count
        if let first = data.samples.first?.timestamp, let last = data.samples.last?.timestamp, data.samples.count > 1 {
            self.durationSeconds = max(0, last.timeIntervalSince(first))
        } else {
            self.durationSeconds = 0
        }
    }

    private static func percentile(_ p: Double, sorted: [Double]) -> Double? {
        guard !sorted.isEmpty else { return nil }
        if sorted.count == 1 { return sorted[0] }
        let idx = max(0.0, min(1.0, p)) * Double(sorted.count - 1)
        let lo = Int(floor(idx))
        let hi = Int(ceil(idx))
        let frac = idx - Double(lo)
        return sorted[lo] + frac * (sorted[hi] - sorted[lo])
    }

    private static func sampleSD(values: [Double], mean: Double) -> Double? {
        guard values.count >= 2 else { return nil }
        let sumSq = values.reduce(0.0) { acc, v in
            let diff = v - mean
            return acc + diff * diff
        }
        return sqrt(sumSq / Double(values.count - 1))
    }
}

public extension DS1923MissionConfig {
    var effectiveSampleRateSeconds: Int {
        useOneSecondTest ? 1 : max(1, sampleRateSeconds)
    }

    var maxDurationSeconds: TimeInterval {
        maxDurationSeconds(for: .ds1923)
    }

    func maxDurationSeconds(for model: ThermochronModel) -> TimeInterval {
        TimeInterval(maxSamples(for: model) * effectiveSampleRateSeconds)
    }

    func estimatedEndDate(from start: Date = Date()) -> Date {
        estimatedEndDate(from: start, for: .ds1923)
    }

    func estimatedEndDate(from start: Date = Date(), for model: ThermochronModel) -> Date {
        start.addingTimeInterval(TimeInterval(max(0, startDelayMinutes) * 60) + maxDurationSeconds(for: model))
    }

    var formattedMaxDuration: String {
        formattedMaxDuration(for: .ds1923)
    }

    func formattedMaxDuration(for model: ThermochronModel) -> String {
        let totalMinutes = Int(maxDurationSeconds(for: model) / 60)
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
            DS1923StudyPreset(name: "High-Res Short (1 min, 0.0625°C / 0.04%RH)", config: highResShort),
            DS1923StudyPreset(name: "Long-Term 8-Bit (15 min, 0.5°C / 0.6%RH)", config: longTerm8Bit)
        ]
    }()
}
