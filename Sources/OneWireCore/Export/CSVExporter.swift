import Foundation

public enum CSVExporter {
    private static func csvDateFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }

    private static func windowsStatusDateFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE MMM dd HH:mm:ss zzz yyyy"
        return df
    }

    private static func windowsNumberFormatter() -> NumberFormatter {
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "en_US_POSIX")
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = false
        nf.minimumFractionDigits = 0
        nf.maximumFractionDigits = 3
        return nf
    }

    private static func formatDecimal(_ value: Double, formatter: NumberFormatter) -> String {
        formatter.string(from: NSNumber(value: value)) ?? String(format: "%.3f", value)
    }

    /// Exact 18-line Windows OneWireViewer Mission Status header block.
    private static func windowsStatusHeaderLines(data: DS1923MissionData, unit: TemperatureUnit) -> [String] {
        let s = data.status
        let statusDF = windowsStatusDateFormatter()
        let numFmt = windowsNumberFormatter()

        let tempLogging = s.tempLoggingEnabled
            ? (s.tempHighResolution ? "0.0625 \(unit.rawValue)" : "0.5 \(unit.rawValue)")
            : "disabled"
        let tempHighAlarm = s.tempAlarmHigh.map {
            "\(formatDecimal(unit.convert(fromCelsius: $0), formatter: numFmt)) \(unit.rawValue)"
        } ?? "disabled"
        let tempLowAlarm = s.tempAlarmLow.map {
            "\(formatDecimal(unit.convert(fromCelsius: $0), formatter: numFmt)) \(unit.rawValue)"
        } ?? "disabled"

        let humLogging = s.humidityLoggingEnabled
            ? (s.humidityHighResolution ? "0.04 %RH" : "0.6 %RH")
            : "disabled"
        let humHighAlarm = s.humidityAlarmHigh.map {
            "\(formatDecimal($0, formatter: numFmt)) %RH"
        } ?? "disabled"
        let humLowAlarm = s.humidityAlarmLow.map {
            "\(formatDecimal($0, formatter: numFmt)) %RH"
        } ?? "disabled"

        let rolloverText = "\(s.rolloverEnabled ? "true" : "false")(\(s.rolloverOccurred ? "rollover occurred" : "no rollover occurred"))"

        return [
            "1-Wire/iButton Part Number: \(data.rom.partName)",
            "1-Wire/iButton Registration Number: \(data.rom.hexString)",
            "Mission in Progress?  \(s.isMissionActive ? "true" : "false")",
            "SUTA Mission?  \(s.sutaEnabled ? "true" : "false")",
            "Waiting for Temperature Alarm?  \(s.isWaitingForTemperatureAlarm ? "true" : "false")",
            "Sample Rate:  Every \(s.sampleRateSeconds) second(s)",
            "Mission Start Time:  \(s.missionStartDate.map { statusDF.string(from: $0) } ?? "N/A")",
            "Mission Sample Count:  \(s.sampleCount)",
            "Roll Over Enabled?  \(rolloverText)",
            "First Sample Timestamp:  \(s.firstSampleTimestamp.map { statusDF.string(from: $0) } ?? "N/A")",
            "Total Mission Samples:  \(s.sampleCount)",
            "Total Device Samples:  \(s.totalDeviceSamples)",
            "Temperature Logging:  \(tempLogging)",
            "Temperature High Alarm:  \(tempHighAlarm)",
            "Temperature Low Alarm:  \(tempLowAlarm)",
            "Data Logging:  \(humLogging)",
            "Data High Alarm:  \(humHighAlarm)",
            "Data Low Alarm:  \(humLowAlarm)"
        ]
    }

    /// Temperature CSV export with full Windows Mission Status header, unambiguous timestamps, and provenance lines.
    public static func exportTemperatureCSV(data: DS1923MissionData, unit: TemperatureUnit) -> String {
        let df = csvDateFormatter()
        let numFmt = windowsNumberFormatter()
        var lines = windowsStatusHeaderLines(data: data, unit: unit)
        lines.append("Exported By:  FAME Hygrochron Classic (macOS)")
        lines.append("Date/Time Format:  yyyy-MM-dd HH:mm:ss (local)")
        lines.append("Factory Temperature Calibration:  true")
        lines.append("")
        lines.append("Date/Time,Unit,Value")
        for sample in data.samples {
            guard let tempC = sample.calibratedTemperatureC else { continue }
            let val = unit.convert(fromCelsius: tempC)
            lines.append("\(df.string(from: sample.timestamp)),\(unit.rawValue),\(formatDecimal(val, formatter: numFmt))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Humidity CSV export with full Windows Mission Status header, unambiguous timestamps, and QC flags.
    public static func exportHumidityCSV(
        data: DS1923MissionData,
        factoryCalibrated: Bool = true,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool = true,
        limitSaturationDrift: Bool
    ) -> String {
        let df = csvDateFormatter()
        let numFmt = windowsNumberFormatter()
        let evaluations = data.evaluatedHumidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )
        var lines = windowsStatusHeaderLines(data: data, unit: .celsius)
        lines.append("Exported By:  FAME Hygrochron Classic (macOS)")
        lines.append("Date/Time Format:  yyyy-MM-dd HH:mm:ss (local)")
        lines.append("Factory Humidity Calibration (Page 18):  \(factoryCalibrated ? "true" : "false")")
        lines.append("Temperature Compensated Humidity:  \(tempCompensated ? "true" : "false")")
        lines.append("Saturation Drift Compensated:  \(saturationDriftCompensated ? "true" : "false")")
        lines.append("Limit Humidity to 0-100%:  \(limitSaturationDrift ? "true" : "false")")
        lines.append("Negative RH Handling:  blank (flagged INVALID_BELOW_0)")
        lines.append("")
        lines.append("Date/Time,Unit,Value,QC_Flag")
        for (idx, sample) in data.samples.enumerated() {
            guard let eval = evaluations[idx] else { continue }
            let valStr = eval.value.map { formatDecimal($0, formatter: numFmt) } ?? ""
            lines.append("\(df.string(from: sample.timestamp)),%RH,\(valStr),\(eval.qcFlag.rawValue)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Combined Temperature & Humidity CSV using the same unified header, timestamps, decimal format, and QC flags.
    public static func exportCombinedCSV(
        data: DS1923MissionData,
        unit: TemperatureUnit,
        factoryCalibrated: Bool = true,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool = true,
        limitSaturationDrift: Bool
    ) -> String {
        let df = csvDateFormatter()
        let numFmt = windowsNumberFormatter()
        let evaluations = data.evaluatedHumidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )
        var lines = windowsStatusHeaderLines(data: data, unit: unit)
        lines.append("Exported By:  FAME Hygrochron Classic (macOS)")
        lines.append("Date/Time Format:  yyyy-MM-dd HH:mm:ss (local)")
        lines.append("Factory Temperature Calibration:  true")
        lines.append("Factory Humidity Calibration (Page 18):  \(factoryCalibrated ? "true" : "false")")
        lines.append("Temperature Compensated Humidity:  \(tempCompensated ? "true" : "false")")
        lines.append("Saturation Drift Compensated:  \(saturationDriftCompensated ? "true" : "false")")
        lines.append("Limit Humidity to 0-100%:  \(limitSaturationDrift ? "true" : "false")")
        lines.append("Negative RH Handling:  blank (flagged INVALID_BELOW_0)")
        lines.append("")
        lines.append("Date/Time,Temperature (\(unit.rawValue)),Humidity (%RH),RH_QC_Flag")
        for (idx, sample) in data.samples.enumerated() {
            let tStr = sample.calibratedTemperatureC.map {
                formatDecimal(unit.convert(fromCelsius: $0), formatter: numFmt)
            } ?? ""
            let eval = evaluations[idx]
            let rhStr = eval?.value.map { formatDecimal($0, formatter: numFmt) } ?? ""
            let flagStr = eval?.qcFlag.rawValue ?? ""
            lines.append("\(df.string(from: sample.timestamp)),\(tStr),\(rhStr),\(flagStr)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func suggestedStudyFilename(
        participantID: String,
        partNumber: Int?,
        suffix: String,
        data: DS1923MissionData
    ) -> String {
        let trimmedID = participantID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            return "\(data.rom.partName)_\(data.rom.hexString)_\(suffix.lowercased()).csv"
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd"
        let startDate = data.samples.first?.timestamp ?? data.status.missionStartDate ?? Date()
        let endDate = data.samples.last?.timestamp ?? startDate
        let partSegment = partNumber.map { "_part\($0)" } ?? ""
        return "\(trimmedID)_ibutton_\(suffix)\(partSegment)_\(df.string(from: startDate))_to_\(df.string(from: endDate)).csv"
    }
}
