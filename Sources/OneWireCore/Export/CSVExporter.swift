import Foundation

public enum CSVExporter {
    private static func windowsDateFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "dd/MM/yy h:mm:ss a"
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

    private static func isoDateFormatter() -> ISO8601DateFormatter {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withInternetDateTime]
        return df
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

    /// Windows OneWireViewer Temperature CSV export format with explicit calibration provenance lines.
    public static func exportTemperatureCSV(data: DS1923MissionData, unit: TemperatureUnit) -> String {
        let df = windowsDateFormatter()
        let numFmt = windowsNumberFormatter()
        var lines = windowsStatusHeaderLines(data: data, unit: unit)
        lines.append("Exported By:  OneWireViewer-macOS")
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

    /// Windows OneWireViewer Humidity CSV export format with explicit calibration provenance lines.
    public static func exportHumidityCSV(
        data: DS1923MissionData,
        factoryCalibrated: Bool = true,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool = false,
        limitSaturationDrift: Bool
    ) -> String {
        let df = windowsDateFormatter()
        let numFmt = windowsNumberFormatter()
        let rhValues = data.humidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )
        var lines = windowsStatusHeaderLines(data: data, unit: .celsius)
        lines.append("Exported By:  OneWireViewer-macOS")
        lines.append("Factory Humidity Calibration (Page 18):  \(factoryCalibrated ? "true" : "false")")
        lines.append("Temperature Compensated Humidity:  \(tempCompensated ? "true" : "false")")
        lines.append("Saturation Drift Compensated:  \(saturationDriftCompensated ? "true" : "false")")
        lines.append("Limit Humidity to 0-100%:  \(limitSaturationDrift ? "true" : "false")")
        lines.append("")
        lines.append("Date/Time,Unit,Value")
        for (idx, sample) in data.samples.enumerated() {
            guard let rh = rhValues[idx] else { continue }
            lines.append("\(df.string(from: sample.timestamp)),%RH,\(formatDecimal(rh, formatter: numFmt))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Optional combined ISO-8601 CSV with calibration & compensation metadata header.
    public static func exportCombinedCSV(
        data: DS1923MissionData,
        unit: TemperatureUnit,
        factoryCalibrated: Bool = true,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool = false,
        limitSaturationDrift: Bool
    ) -> String {
        let iso = isoDateFormatter()
        let rhValues = data.humidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )
        var lines: [String] = windowsStatusHeaderLines(data: data, unit: unit).map { "# \($0)" }
        lines.append("# Exported By:  OneWireViewer-macOS")
        lines.append("# Factory Temperature Calibration:  true")
        lines.append("# Factory Humidity Calibration (Page 18):  \(factoryCalibrated ? "true" : "false")")
        lines.append("# Temperature Compensated Humidity:  \(tempCompensated ? "true" : "false")")
        lines.append("# Saturation Drift Compensated:  \(saturationDriftCompensated ? "true" : "false")")
        lines.append("# Limit Humidity to 0-100%:  \(limitSaturationDrift ? "true" : "false")")
        lines.append("Timestamp (ISO-8601),Temperature (\(unit.label)),Humidity (%RH)")
        for (idx, sample) in data.samples.enumerated() {
            let tStr = sample.calibratedTemperatureC.map { String(format: "%.3f", unit.convert(fromCelsius: $0)) } ?? ""
            let rhStr = rhValues[idx].map { String(format: "%.3f", $0) } ?? ""
            lines.append("\(iso.string(from: sample.timestamp)),\(tStr),\(rhStr)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
