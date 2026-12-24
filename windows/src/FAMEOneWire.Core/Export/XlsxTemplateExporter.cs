using System.Globalization;
using System.IO.Compression;
using System.Security;
using System.Text;
using FAMEOneWire.Core.Devices;

namespace FAMEOneWire.Core.Export;

public static class XlsxTemplateExporter
{
    private static readonly string[] TableHeaders =
    {
        "Date/Time", "Unit", "Value", "Date", "Time", "Year", "Month", "Day", "Hour", "Minute"
    };

    public static string SuggestedTemplateFilename(string participantId, int? partNumber, MissionData data)
    {
        string csv = CsvExporter.SuggestedStudyFilename(participantId, partNumber, "TEMPLATE", data);
        return csv.EndsWith(".csv", StringComparison.OrdinalIgnoreCase)
            ? csv[..^4] + ".xlsx"
            : csv + ".xlsx";
    }

    public static (double DateTimeSerial, int DateOnly, double TimeOnly) ExcelDateSerials(DateTime localTime)
    {
        var epoch = new DateTime(1899, 12, 30, 0, 0, 0, DateTimeKind.Unspecified);
        var targetDay = new DateTime(localTime.Year, localTime.Month, localTime.Day, 0, 0, 0, DateTimeKind.Unspecified);
        int days = (int)(targetDay - epoch).TotalDays;
        double seconds = localTime.Hour * 3600.0 + localTime.Minute * 60.0 + localTime.Second;
        double timeFrac = seconds / 86_400.0;
        return (days + timeFrac, days, timeFrac);
    }

    public static byte[] ExportTemplateWorkbook(
        MissionData data,
        TemperatureUnit unit,
        bool factoryCalibrated = true,
        bool tempCompensated = true,
        bool saturationDriftCompensated = true,
        bool limitSaturationDrift = true)
    {
        bool hasHumidity = data.Status.DeviceModel.SupportsHumidity();
        var meta = UnifiedMetadataLines(data, unit, factoryCalibrated, tempCompensated, saturationDriftCompensated, limitSaturationDrift);
        string tempXml = BuildTemperatureSheetXml(data, unit, meta);

        using var ms = new MemoryStream();
        using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
        {
            WriteEntry(zip, "[Content_Types].xml", ContentTypesXml(hasHumidity));
            WriteEntry(zip, "_rels/.rels", RootRelsXml);
            WriteEntry(zip, "xl/workbook.xml", WorkbookXml(hasHumidity));
            WriteEntry(zip, "xl/_rels/workbook.xml.rels", WorkbookRelsXml(hasHumidity));
            WriteEntry(zip, "xl/styles.xml", StylesXml);
            WriteEntry(zip, "xl/worksheets/sheet1.xml", tempXml);
            if (hasHumidity)
            {
                string humXml = BuildHumiditySheetXml(data, meta, factoryCalibrated, tempCompensated, saturationDriftCompensated, limitSaturationDrift);
                WriteEntry(zip, "xl/worksheets/sheet2.xml", humXml);
            }
        }
        return ms.ToArray();
    }

    private static List<string> UnifiedMetadataLines(
        MissionData data, TemperatureUnit unit,
        bool factoryCalibrated, bool tempCompensated, bool saturationDriftCompensated, bool limitSaturationDrift)
    {
        var meta = CsvExporter.WindowsStatusHeaderLines(data, unit);
        meta.Add("Exported By:  FAME OneWire (Windows)");
        meta.Add("Date/Time Format:  yyyy-mm-dd HH:mm (local)");
        meta.Add("Factory Temperature Calibration:  true");
        if (data.Status.DeviceModel.SupportsHumidity())
        {
            meta.Add($"Factory Humidity Calibration (Page 18):  {(factoryCalibrated ? "true" : "false")}");
            meta.Add($"Temperature Compensated Humidity:  {(tempCompensated ? "true" : "false")}");
            meta.Add($"Saturation Drift Compensated:  {(saturationDriftCompensated ? "true" : "false")}");
            meta.Add($"Limit Humidity to 0-100%:  {(limitSaturationDrift ? "true" : "false")}");
            meta.Add("Negative RH Handling:  blank (flagged INVALID_BELOW_0)");
        }
        return meta;
    }

    private static string BuildTemperatureSheetXml(MissionData data, TemperatureUnit unit, List<string> meta)
    {
        var rows = new List<List<CellValue>>(meta.Count + data.Samples.Count + 2);
        foreach (string m in meta) rows.Add(new List<CellValue> { CellValue.Text(m) });
        rows.Add(new List<CellValue>());
        rows.Add(TableHeaders.Select(CellValue.Text).ToList());

        foreach (var s in data.Samples)
        {
            if (s.CalibratedTemperatureC is not double tempC) continue;
            DateTime local = s.Timestamp.LocalDateTime;
            var (dt, d, t) = ExcelDateSerials(local);
            double val = unit.ConvertFromCelsius(tempC);
            rows.Add(new List<CellValue>
            {
                CellValue.StyledNum(dt.ToString("0.0000000000", CultureInfo.InvariantCulture), 1),
                CellValue.Text(unit.ShortName()),
                CellValue.Num(val.ToString("0.###", CultureInfo.InvariantCulture)),
                CellValue.StyledNum(d.ToString(CultureInfo.InvariantCulture), 2),
                CellValue.StyledNum(t.ToString("0.0000000000", CultureInfo.InvariantCulture), 3),
                CellValue.Num(local.Year.ToString(CultureInfo.InvariantCulture)),
                CellValue.Num(local.Month.ToString(CultureInfo.InvariantCulture)),
                CellValue.Num(local.Day.ToString(CultureInfo.InvariantCulture)),
                CellValue.Num(local.Hour.ToString(CultureInfo.InvariantCulture)),
                CellValue.Num(local.Minute.ToString(CultureInfo.InvariantCulture))
            });
        }
        return RenderWorksheetXml(rows);
    }

    private static string BuildHumiditySheetXml(
        MissionData data, List<string> meta,
        bool factoryCalibrated, bool tempCompensated, bool saturationDriftCompensated, bool limitSaturationDrift)
    {
        var evals = data.EvaluatedHumidityValues(factoryCalibrated, tempCompensated, saturationDriftCompensated, limitSaturationDrift);
        var rows = new List<List<CellValue>>(meta.Count + data.Samples.Count + 2);
        foreach (string m in meta) rows.Add(new List<CellValue> { CellValue.Text(m) });
        rows.Add(new List<CellValue>());
        rows.Add(TableHeaders.Select(CellValue.Text).ToList());

        for (int i = 0; i < data.Samples.Count; i++)
        {
            if (evals[i] is not HumidityEvaluation ev) continue;
            DateTime local = data.Samples[i].Timestamp.LocalDateTime;
            var (dt, d, t) = ExcelDateSerials(local);
            rows.Add(new List<CellValue>
            {
                CellValue.StyledNum(dt.ToString("0.0000000000", CultureInfo.InvariantCulture), 1),
                CellValue.Text("%RH"),
                ev.Value is double v ? CellValue.Num(v.ToString("0.###", CultureInfo.InvariantCulture)) : CellValue.EmptyCell,
                CellValue.StyledNum(d.ToString(CultureInfo.InvariantCulture), 2),
                CellValue.StyledNum(t.ToString("0.0000000000", CultureInfo.InvariantCulture), 3),
                CellValue.Num(local.Year.ToString(CultureInfo.InvariantCulture)),
                CellValue.Num(local.Month.ToString(CultureInfo.InvariantCulture)),
                CellValue.Num(local.Day.ToString(CultureInfo.InvariantCulture)),
                CellValue.Num(local.Hour.ToString(CultureInfo.InvariantCulture)),
                CellValue.Num(local.Minute.ToString(CultureInfo.InvariantCulture))
            });
        }
        return RenderWorksheetXml(rows);
    }

    private readonly record struct CellValue(string Kind, string Value, int StyleIndex)
    {
        public static CellValue EmptyCell => new("empty", "", 0);
        public static CellValue Text(string text) => new("string", text, 0);
        public static CellValue Num(string num) => new("number", num, 0);
        public static CellValue StyledNum(string num, int style) => new("styled", num, style);
    }

    private static string RenderWorksheetXml(List<List<CellValue>> rows)
    {
        var sb = new StringBuilder();
        sb.Append("""<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>""");
        for (int r = 0; r < rows.Count; r++)
        {
            int rowNum = r + 1;
            var cells = rows[r];
            if (cells.Count == 0) { sb.Append($"<row r=\"{rowNum}\"/>\n"); continue; }
            sb.Append($"<row r=\"{rowNum}\">");
            for (int c = 0; c < cells.Count; c++)
            {
                string col = ((char)('A' + c)).ToString();
                string rref = $"{col}{rowNum}";
                var cell = cells[c];
                switch (cell.Kind)
                {
                    case "number": sb.Append($"<c r=\"{rref}\" t=\"n\"><v>{cell.Value}</v></c>"); break;
                    case "styled": sb.Append($"<c r=\"{rref}\" t=\"n\" s=\"{cell.StyleIndex}\"><v>{cell.Value}</v></c>"); break;
                    case "string": sb.Append($"<c r=\"{rref}\" t=\"inlineStr\"><is><t>{SecurityElement.Escape(cell.Value)}</t></is></c>"); break;
                }
            }
            sb.Append("</row>\n");
        }
        sb.Append("</sheetData></worksheet>");
        return sb.ToString();
    }

    private static void WriteEntry(ZipArchive zip, string path, string content)
    {
        var entry = zip.CreateEntry(path, CompressionLevel.Optimal);
        using var writer = new StreamWriter(entry.Open(), new UTF8Encoding(false));
        writer.Write(content);
    }

    private static string ContentTypesXml(bool includeHumidity)
    {
        string s2 = includeHumidity ? "\n  <Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" : "";
        return $"""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Default Extension="xml" ContentType="application/xml"/>
              <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.main+xml"/>
              <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>{s2}
              <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
            </Types>
            """;
    }

    private const string RootRelsXml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """;

    private static string WorkbookXml(bool includeHumidity)
    {
        string s2 = includeHumidity ? "\n    <sheet name=\"humidity\" sheetId=\"2\" r:id=\"rId2\"/>" : "";
        return $"""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
              <sheets>
                <sheet name="temperature" sheetId="1" r:id="rId1"/>{s2}
              </sheets>
            </workbook>
            """;
    }

    private static string WorkbookRelsXml(bool includeHumidity)
    {
        string s2 = includeHumidity ? "\n  <Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/>" : "";
        string stylesId = includeHumidity ? "rId3" : "rId2";
        return $"""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>{s2}
              <Relationship Id="{stylesId}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
            </Relationships>
            """;
    }

    private const string StylesXml = """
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
        """;
}
