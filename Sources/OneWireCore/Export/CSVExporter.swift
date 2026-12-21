import Foundation

public enum CSVExporter {
    private static func windowsDateFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM/dd/yy hh:mm:ss a"
        return df
    }

    private static func isoDateFormatter() -> ISO8601DateFormatter {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withInternetDateTime]
        return df
    }

    /// Exact Windows OneWireViewer Temperature CSV export format (`Save data to .csv file`).
    public static func exportTemperatureCSV(data: DS1923MissionData, unit: TemperatureUnit) -> String {
        let df = windowsDateFormatter()
        var lines: [String] = [
            "1-Wire/iButton Part Number: \(data.rom.partName)",
            "1-Wire/iButton Registration Number: \(data.rom.hexString)",
            "Date/Time,Unit,Value"
        ]
        for sample in data.samples {
            guard let tempC = sample.calibratedTemperatureC else { continue }
            let val = unit.convert(fromCelsius: tempC)
            lines.append(String(format: "%@,%@,%.3f", df.string(from: sample.timestamp), unit.rawValue, val))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Exact Windows OneWireViewer Humidity CSV export format (`Save data to .csv file`).
    public static func exportHumidityCSV(
        data: DS1923MissionData,
        factoryCalibrated: Bool = true,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool = false,
        limitSaturationDrift: Bool
    ) -> String {
        let df = windowsDateFormatter()
        let rhValues = data.humidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )
        var lines: [String] = [
            "1-Wire/iButton Part Number: \(data.rom.partName)",
            "1-Wire/iButton Registration Number: \(data.rom.hexString)",
            "Date/Time,Unit,Value"
        ]
        for (idx, sample) in data.samples.enumerated() {
            guard let rh = rhValues[idx] else { continue }
            lines.append(String(format: "%@,%%RH,%.3f", df.string(from: sample.timestamp), rh))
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
        var lines: [String] = [
            "# Part Number: \(data.rom.partName)",
            "# Registration Number: \(data.rom.hexString)",
            "# Sample Rate (s): \(data.status.sampleRateSeconds)",
            "# Factory Humidity Calibration (Page 18): \(factoryCalibrated)",
            "# Temp Compensated Humidity: \(tempCompensated)",
            "# Saturation Drift Compensated: \(saturationDriftCompensated)",
            "# Limit %RH to 0% and 100%: \(limitSaturationDrift)",
            "Timestamp (ISO-8601),Temperature (\(unit.label)),Humidity (%RH)"
        ]
        for (idx, sample) in data.samples.enumerated() {
            let tStr = sample.calibratedTemperatureC.map { String(format: "%.3f", unit.convert(fromCelsius: $0)) } ?? ""
            let rhStr = rhValues[idx].map { String(format: "%.3f", $0) } ?? ""
            lines.append("\(iso.string(from: sample.timestamp)),\(tStr),\(rhStr)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
