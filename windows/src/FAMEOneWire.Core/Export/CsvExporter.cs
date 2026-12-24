using System.Globalization;
using FAMEOneWire.Core.Devices;

namespace FAMEOneWire.Core.Export;

public static class CsvExporter
{
    public static string SuggestedStudyFilename(
        string participantId,
        int? partNumber,
        string suffix,
        MissionData data)
    {
        string cleanId = AliasSanitizer.SanitizeForFilename(participantId);
        if (string.IsNullOrEmpty(cleanId))
        {
            return $"{data.Status.DeviceModel.DisplayName()}_{data.Rom.HexString}_{suffix.ToLowerInvariant()}.csv";
        }
        string startStr = (data.Samples.FirstOrDefault()?.Timestamp ?? DateTimeOffset.Now).LocalDateTime.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        string endStr = (data.Samples.LastOrDefault()?.Timestamp ?? DateTimeOffset.Now).LocalDateTime.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        string partSegment = partNumber is int part ? $"_part{part}" : "";
        return $"{cleanId}_ibutton_{suffix}{partSegment}_{startStr}_to_{endStr}.csv";
    }

    public static List<string> WindowsStatusHeaderLines(MissionData data, TemperatureUnit unit)
    {
        MissionStatus s = data.Status;
        static string Fmt(double v) => v.ToString("0.###", CultureInfo.InvariantCulture);
        static string FmtDate(DateTimeOffset? dt) => dt is DateTimeOffset d ? d.LocalDateTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) : "N/A";

        string tempLogging = s.TempLoggingEnabled ? (s.TempHighResolution ? "0.0625 C" : "0.5 C") : "disabled";
        string humLogging = s.HumidityLoggingEnabled ? (s.HumidityHighResolution ? "0.04 %RH" : "0.6 %RH") : "disabled";
        string tempHighAlarm = s.TempAlarmHigh is double th ? $"{Fmt(unit.ConvertFromCelsius(th))} {unit.ShortName()}" : "disabled";
        string tempLowAlarm = s.TempAlarmLow is double tl ? $"{Fmt(unit.ConvertFromCelsius(tl))} {unit.ShortName()}" : "disabled";
        string humHighAlarm = s.HumidityAlarmHigh is double hh ? $"{Fmt(hh)} %RH" : "disabled";
        string humLowAlarm = s.HumidityAlarmLow is double hl ? $"{Fmt(hl)} %RH" : "disabled";
        string rolloverText = $"{(s.RolloverEnabled ? "true" : "false")}({(s.RolloverOccurred ? "rollover occurred" : "no rollover occurred")})";

        return new List<string>
        {
            $"1-Wire/iButton Part Number: {s.DeviceModel.DisplayName()}",
            $"1-Wire/iButton Registration Number: {data.Rom.HexString}",
            $"Mission in Progress?  {(s.IsMissionActive ? "true" : "false")}",
            $"SUTA Mission?  {(s.SutaEnabled ? "true" : "false")}",
            $"Waiting for Temperature Alarm?  {(s.IsWaitingForTemperatureAlarm ? "true" : "false")}",
            $"Sample Rate:  Every {s.SampleRateSeconds} second(s)",
            $"Mission Start Time:  {FmtDate(s.MissionStartDate)}",
            $"Mission Sample Count:  {s.SampleCount}",
            $"Roll Over Enabled?  {rolloverText}",
            $"First Sample Timestamp:  {FmtDate(s.FirstSampleTimestamp)}",
            $"Total Mission Samples:  {s.SampleCount}",
            $"Total Device Samples:  {s.TotalDeviceSamples}",
            $"Temperature Logging:  {tempLogging}",
            $"Temperature High Alarm:  {tempHighAlarm}",
            $"Temperature Low Alarm:  {tempLowAlarm}",
            $"Data Logging:  {humLogging}",
            $"Data High Alarm:  {humHighAlarm}",
            $"Data Low Alarm:  {humLowAlarm}"
        };
    }

    public static string ExportTemperatureCsv(MissionData data, TemperatureUnit unit)
    {
        var lines = WindowsStatusHeaderLines(data, unit);
        lines.Add("Exported By:  FAME OneWire (Windows)");
        lines.Add("Date/Time,Unit,Value");
        foreach (var sample in data.Samples)
        {
            if (sample.CalibratedTemperatureC is not double tempC) continue;
            string ts = sample.Timestamp.LocalDateTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);
            string val = unit.ConvertFromCelsius(tempC).ToString("0.###", CultureInfo.InvariantCulture);
            lines.Add($"{ts},{unit.ShortName()},{val}");
        }
        return string.Join("\n", lines) + "\n";
    }

    public static string ExportHumidityCsv(
        MissionData data,
        bool factoryCalibrated = true,
        bool tempCompensated = true,
        bool saturationDriftCompensated = true,
        bool limitSaturationDrift = true)
    {
        var lines = WindowsStatusHeaderLines(data, TemperatureUnit.Celsius);
        var evals = data.EvaluatedHumidityValues(factoryCalibrated, tempCompensated, saturationDriftCompensated, limitSaturationDrift);
        lines.Add("Exported By:  FAME OneWire (Windows)");
        lines.Add($"Factory Humidity Calibration (Page 18):  {(factoryCalibrated ? "true" : "false")}");
        lines.Add($"Temperature Compensated Humidity:  {(tempCompensated ? "true" : "false")}");
        lines.Add($"Saturation Drift Compensated:  {(saturationDriftCompensated ? "true" : "false")}");
        lines.Add($"Limit Humidity to 0-100%:  {(limitSaturationDrift ? "true" : "false")}");
        lines.Add("Date/Time,Unit,Value,QC_Flag");

        for (int i = 0; i < data.Samples.Count; i++)
        {
            if (evals[i] is not HumidityEvaluation ev) continue;
            string ts = data.Samples[i].Timestamp.LocalDateTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);
            string valStr = ev.Value is double v ? v.ToString("0.###", CultureInfo.InvariantCulture) : "";
            lines.Add($"{ts},%RH,{valStr},{ev.QcFlag.WireValue()}");
        }
        return string.Join("\n", lines) + "\n";
    }

    public static string ExportCombinedCsv(
        MissionData data,
        TemperatureUnit unit,
        bool factoryCalibrated = true,
        bool tempCompensated = true,
        bool saturationDriftCompensated = true,
        bool limitSaturationDrift = true)
    {
        var lines = WindowsStatusHeaderLines(data, unit);
        var evals = data.EvaluatedHumidityValues(factoryCalibrated, tempCompensated, saturationDriftCompensated, limitSaturationDrift);
        lines.Add("Exported By:  FAME OneWire (Windows)");
        lines.Add($"Factory Humidity Calibration (Page 18):  {(factoryCalibrated ? "true" : "false")}");
        lines.Add($"Temperature Compensated Humidity:  {(tempCompensated ? "true" : "false")}");
        lines.Add($"Saturation Drift Compensated:  {(saturationDriftCompensated ? "true" : "false")}");
        lines.Add($"Limit Humidity to 0-100%:  {(limitSaturationDrift ? "true" : "false")}");
        lines.Add($"ISO8601_Timestamp,Temperature_{unit.ShortName()},Humidity_PercentRH,DewPoint_{unit.ShortName()},QC_Flag");

        for (int i = 0; i < data.Samples.Count; i++)
        {
            var s = data.Samples[i];
            string iso = s.Timestamp.ToString("O", CultureInfo.InvariantCulture);
            string tempStr = s.CalibratedTemperatureC is double tc
                ? unit.ConvertFromCelsius(tc).ToString("0.###", CultureInfo.InvariantCulture)
                : "";
            var ev = evals[i];
            string rhStr = ev?.Value is double rh ? rh.ToString("0.###", CultureInfo.InvariantCulture) : "";
            string dpStr = (s.CalibratedTemperatureC is double t && ev?.Value is double r && MissionSummary.DewPointCelsius(t, r) is double dpC)
                ? unit.ConvertFromCelsius(dpC).ToString("0.###", CultureInfo.InvariantCulture)
                : "";
            string qcStr = ev?.QcFlag.WireValue() ?? "";
            lines.Add($"{iso},{tempStr},{rhStr},{dpStr},{qcStr}");
        }
        return string.Join("\n", lines) + "\n";
    }
}
