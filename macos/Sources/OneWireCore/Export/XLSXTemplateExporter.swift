import Foundation

public enum XLSXTemplateExporter {
    private static let numberFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "en_US_POSIX")
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = false
        nf.minimumFractionDigits = 0
        nf.maximumFractionDigits = 3
        return nf
    }()

    private static func numericString(_ value: Double) -> String {
        let rounded = (value * 1000.0).rounded() / 1000.0
        return numberFormatter.string(from: NSNumber(value: rounded)) ?? String(format: "%.3f", rounded)
    }

    private static func serialString(_ value: Double) -> String {
        String(format: "%.10f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// Computes Excel 1900-epoch serial numbers for Date/Time (`yyyy-mm-dd hh:mm`), Date (`yyyy-mm-dd`), and Time (`hh:mm`).
    static func excelDateSerials(
        for date: Date,
        calendar: Calendar
    ) -> (dateTime: Double, dateOnly: Int, timeOnly: Double) {
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let epoch = utcCal.date(from: DateComponents(year: 1899, month: 12, day: 30))!
        let targetDay = utcCal.date(from: DateComponents(year: comps.year, month: comps.month, day: comps.day))!
        let days = utcCal.dateComponents([.day], from: epoch, to: targetDay).day ?? 0
        let secondsInDay = Double((comps.hour ?? 0) * 3600 + (comps.minute ?? 0) * 60 + (comps.second ?? 0))
        let timeFrac = secondsInDay / 86_400.0
        return (Double(days) + timeFrac, days, timeFrac)
    }

    public static func suggestedTemplateFilename(
        participantID: String,
        partNumber: Int?,
        data: DS1923MissionData
    ) -> String {
        let csvName = CSVExporter.suggestedStudyFilename(
            participantID: participantID,
            partNumber: partNumber,
            suffix: "TEMPLATE",
            data: data
        )
        if csvName.hasSuffix(".csv") {
            return String(csvName.dropLast(4)) + ".xlsx"
        }
        return csvName + ".xlsx"
    }

    /// Exports a 2-sheet (`temperature`, `humidity`) `.xlsx` workbook matching `iButton Template.xlsx`
    /// with unified metadata lines at the top, real Excel date/time serials, and plain values (no formulas).
    public static func exportTemplateWorkbook(
        data: DS1923MissionData,
        unit: TemperatureUnit,
        factoryCalibrated: Bool = true,
        tempCompensated: Bool = true,
        saturationDriftCompensated: Bool = true,
        limitSaturationDrift: Bool = true,
        calendar: Calendar = .current
    ) -> Data {
        let meta = unifiedMetadataLines(
            data: data,
            unit: unit,
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )

        let tempXML = buildTemperatureSheetXML(
            data: data,
            unit: unit,
            metadataLines: meta,
            calendar: calendar
        )
        let hasHumidity = data.status.deviceModel.supportsHumidity
        var entries: [(name: String, data: Data)] = [
            ("[Content_Types].xml", Data(contentTypesXML(includeHumidity: hasHumidity).utf8)),
            ("_rels/.rels", Data(rootRelsXML.utf8)),
            ("xl/workbook.xml", Data(workbookXML(includeHumidity: hasHumidity).utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRelsXML(includeHumidity: hasHumidity).utf8)),
            ("xl/styles.xml", Data(stylesXML.utf8)),
            ("xl/worksheets/sheet1.xml", Data(tempXML.utf8))
        ]
        if hasHumidity {
            let humXML = buildHumiditySheetXML(
                data: data,
                metadataLines: meta,
                factoryCalibrated: factoryCalibrated,
                tempCompensated: tempCompensated,
                saturationDriftCompensated: saturationDriftCompensated,
                limitSaturationDrift: limitSaturationDrift,
                calendar: calendar
            )
            entries.append(("xl/worksheets/sheet2.xml", Data(humXML.utf8)))
        }
        return buildUncompressedZIP(entries: entries)
    }

    // MARK: - Worksheet Builders

    private static let tableHeaders = [
        "Date/Time", "Unit", "Value", "Date", "Time", "Year", "Month", "Day", "Hour", "Minute"
    ]

    private static func unifiedMetadataLines(
        data: DS1923MissionData,
        unit: TemperatureUnit,
        factoryCalibrated: Bool,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool,
        limitSaturationDrift: Bool
    ) -> [String] {
        var meta = CSVExporter.windowsStatusHeaderLines(data: data, unit: unit)
        meta.append("Exported By:  FAME OneWire (macOS)")
        meta.append("Date/Time Format:  yyyy-MM-dd HH:mm (local)")
        meta.append("Factory Temperature Calibration:  true")
        if data.status.deviceModel.supportsHumidity {
            meta.append("Factory Humidity Calibration (Page 18):  \(factoryCalibrated ? "true" : "false")")
            meta.append("Temperature Compensated Humidity:  \(tempCompensated ? "true" : "false")")
            meta.append("Saturation Drift Compensated:  \(saturationDriftCompensated ? "true" : "false")")
            meta.append("Limit Humidity to 0-100%:  \(limitSaturationDrift ? "true" : "false")")
            meta.append("Negative RH Handling:  blank (flagged INVALID_BELOW_0)")
        }
        return meta
    }

    private static func buildTemperatureSheetXML(
        data: DS1923MissionData,
        unit: TemperatureUnit,
        metadataLines: [String],
        calendar: Calendar
    ) -> String {
        var rows: [[CellValue]] = metadataLines.map { [.string($0)] }
        rows.append([]) // blank separator row
        rows.append(tableHeaders.map { .string($0) })

        for sample in data.samples {
            guard let tempC = sample.calibratedTemperatureC else { continue }
            let val = unit.convert(fromCelsius: tempC)
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: sample.timestamp)
            let serials = excelDateSerials(for: sample.timestamp, calendar: calendar)
            rows.append([
                .styledNumber(serialString(serials.dateTime), styleIndex: 1),
                .string(unit.rawValue),
                .number(numericString(val)),
                .styledNumber("\(serials.dateOnly)", styleIndex: 2),
                .styledNumber(serialString(serials.timeOnly), styleIndex: 3),
                .number("\(comps.year ?? 0)"),
                .number("\(comps.month ?? 0)"),
                .number("\(comps.day ?? 0)"),
                .number("\(comps.hour ?? 0)"),
                .number("\(comps.minute ?? 0)")
            ])
        }
        return renderWorksheetXML(rows: rows)
    }

    private static func buildHumiditySheetXML(
        data: DS1923MissionData,
        metadataLines: [String],
        factoryCalibrated: Bool,
        tempCompensated: Bool,
        saturationDriftCompensated: Bool,
        limitSaturationDrift: Bool,
        calendar: Calendar
    ) -> String {
        let evaluations = data.evaluatedHumidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: limitSaturationDrift
        )

        var rows: [[CellValue]] = metadataLines.map { [.string($0)] }
        rows.append([]) // blank separator row
        rows.append(tableHeaders.map { .string($0) })

        for (idx, sample) in data.samples.enumerated() {
            guard let eval = evaluations[idx] else { continue }
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: sample.timestamp)
            let serials = excelDateSerials(for: sample.timestamp, calendar: calendar)
            let valueCell: CellValue = eval.value.map { .number(numericString($0)) } ?? .empty
            rows.append([
                .styledNumber(serialString(serials.dateTime), styleIndex: 1),
                .string("%RH"),
                valueCell,
                .styledNumber("\(serials.dateOnly)", styleIndex: 2),
                .styledNumber(serialString(serials.timeOnly), styleIndex: 3),
                .number("\(comps.year ?? 0)"),
                .number("\(comps.month ?? 0)"),
                .number("\(comps.day ?? 0)"),
                .number("\(comps.hour ?? 0)"),
                .number("\(comps.minute ?? 0)")
            ])
        }
        return renderWorksheetXML(rows: rows)
    }

    private enum CellValue {
        case string(String)
        case number(String)
        case styledNumber(String, styleIndex: Int)
        case empty
    }

    private static func renderWorksheetXML(rows: [[CellValue]]) -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <sheetData>
        """
        for (rowIdx, cells) in rows.enumerated() {
            let rowNum = rowIdx + 1
            if cells.isEmpty {
                xml += "<row r=\"\(rowNum)\"/>\n"
                continue
            }
            xml += "<row r=\"\(rowNum)\">"
            for (colIdx, cell) in cells.enumerated() {
                let colLetter = columnName(colIdx)
                let ref = "\(colLetter)\(rowNum)"
                switch cell {
                case .empty:
                    continue
                case .number(let num):
                    xml += "<c r=\"\(ref)\" t=\"n\"><v>\(num)</v></c>"
                case .styledNumber(let num, let styleIndex):
                    xml += "<c r=\"\(ref)\" t=\"n\" s=\"\(styleIndex)\"><v>\(num)</v></c>"
                case .string(let text):
                    xml += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(xmlEscape(text))</t></is></c>"
                }
            }
            xml += "</row>\n"
        }
        xml += "</sheetData></worksheet>"
        return xml
    }

    private static func columnName(_ zeroBasedIndex: Int) -> String {
        let scalar = UnicodeScalar(65 + zeroBasedIndex)!
        return String(scalar)
    }

    private static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    // MARK: - OOXML Package Manifests

    private static func contentTypesXML(includeHumidity: Bool) -> String {
        let sheet2Override = includeHumidity
            ? "\n      <Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            : ""
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>\(sheet2Override)
          <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        </Types>
        """
    }

    private static let rootRelsXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
      <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
    </Relationships>
    """

    private static func workbookXML(includeHumidity: Bool) -> String {
        let sheet2 = includeHumidity
            ? "\n        <sheet name=\"humidity\" sheetId=\"2\" r:id=\"rId2\"/>"
            : ""
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets>
            <sheet name="temperature" sheetId="1" r:id="rId1"/>\(sheet2)
          </sheets>
        </workbook>
        """
    }

    private static func workbookRelsXML(includeHumidity: Bool) -> String {
        let sheet2Rel = includeHumidity
            ? "\n      <Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/>"
            : ""
        let stylesId = includeHumidity ? "rId3" : "rId2"
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>\(sheet2Rel)
          <Relationship Id="\(stylesId)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
        </Relationships>
        """
    }

    private static let stylesXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
      <numFmts count="3">
        <numFmt numFmtId="164" formatCode="yyyy-mm-dd hh:mm"/>
        <numFmt numFmtId="165" formatCode="yyyy-mm-dd"/>
        <numFmt numFmtId="166" formatCode="hh:mm"/>
      </numFmts>
      <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
      <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
      <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
      <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
      <cellXfs count="4">
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
        <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        <xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        <xf numFmtId="166" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
      </cellXfs>
    </styleSheet>
    """

    // MARK: - Minimal Uncompressed ZIP Writer (STORE + IEEE CRC-32)

    private static func buildUncompressedZIP(entries: [(name: String, data: Data)]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let localOffset = UInt32(archive.count)

            // Local file header (30 bytes + filename)
            archive.appendLE(UInt32(0x04034B50))
            archive.appendLE(UInt16(20)) // version needed
            archive.appendLE(UInt16(0x0800)) // UTF-8 filename flag
            archive.appendLE(UInt16(0)) // compression: STORE
            archive.appendLE(UInt16(0)) // mod time
            archive.appendLE(UInt16(0x5421)) // mod date
            archive.appendLE(crc)
            archive.appendLE(size)
            archive.appendLE(size)
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0)) // extra length
            archive.append(nameData)
            archive.append(entry.data)

            // Central directory header (46 bytes + filename)
            centralDirectory.appendLE(UInt32(0x02014B50))
            centralDirectory.appendLE(UInt16(20)) // version made by
            centralDirectory.appendLE(UInt16(20)) // version needed
            centralDirectory.appendLE(UInt16(0x0800)) // UTF-8 filename flag
            centralDirectory.appendLE(UInt16(0)) // STORE
            centralDirectory.appendLE(UInt16(0)) // mod time
            centralDirectory.appendLE(UInt16(0x5421)) // mod date
            centralDirectory.appendLE(crc)
            centralDirectory.appendLE(size)
            centralDirectory.appendLE(size)
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0)) // extra length
            centralDirectory.appendLE(UInt16(0)) // comment length
            centralDirectory.appendLE(UInt16(0)) // disk number start
            centralDirectory.appendLE(UInt16(0)) // internal attrs
            centralDirectory.appendLE(UInt32(0)) // external attrs
            centralDirectory.appendLE(localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory (22 bytes)
        archive.appendLE(UInt32(0x06054B50))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(cdSize)
        archive.appendLE(cdOffset)
        archive.appendLE(UInt16(0))
        return archive
    }

    private static let crcTable: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}
