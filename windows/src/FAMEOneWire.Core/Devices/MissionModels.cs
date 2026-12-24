using System.Text;
using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.MathUtils;

namespace FAMEOneWire.Core.Devices;

public enum TemperatureUnit
{
    Celsius,
    Fahrenheit
}

public static class TemperatureUnitExtensions
{
    public static string Label(this TemperatureUnit unit) =>
        unit == TemperatureUnit.Celsius ? "°C" : "°F";

    public static string ShortName(this TemperatureUnit unit) =>
        unit == TemperatureUnit.Celsius ? "C" : "F";

    public static double ConvertFromCelsius(this TemperatureUnit unit, double celsius) =>
        unit == TemperatureUnit.Celsius ? celsius : celsius * 9.0 / 5.0 + 32.0;
}

public enum SensorResolution
{
    Low8Bit,
    High11Or12Bit
}

public sealed record MissionStatus(
    ThermochronModel DeviceModel,
    bool IsMissionActive,
    bool IsWaitingForTemperatureAlarm,
    bool IsOscillatorEnabled,
    bool IsMemoryCleared,
    bool RolloverEnabled,
    bool SutaEnabled,
    bool TempLoggingEnabled,
    bool HumidityLoggingEnabled,
    bool TempHighResolution,
    bool HumidityHighResolution,
    int SampleRateSeconds,
    int StartDelayMinutes,
    DateTimeOffset? MissionStartDate,
    DateTimeOffset? FirstSampleTimestamp,
    int SampleCount,
    int TotalDeviceSamples,
    bool RolloverOccurred,
    double? TempAlarmLow,
    double? TempAlarmHigh,
    double? HumidityAlarmLow,
    double? HumidityAlarmHigh);

public sealed class DataLogLayout
{
    public int TempStartPage { get; }
    public int RhStartPage { get; }
    public int TempPartitionBytes { get; }
    public int RhPartitionBytes { get; }
    public int TempBytesPerSample { get; }
    public int RhBytesPerSample { get; }
    public int CapacitySamples { get; }

    public DataLogLayout(bool tempEnabled, bool humidityEnabled, bool tempHighRes, bool humidityHighRes, int totalBytes = 8192)
    {
        TempBytesPerSample = tempEnabled ? (tempHighRes ? 2 : 1) : 0;
        RhBytesPerSample = humidityEnabled ? (humidityHighRes ? 2 : 1) : 0;
        TempStartPage = 128;

        if (!tempEnabled)
        {
            RhStartPage = 128;
        }
        else
        {
            RhStartPage = (tempHighRes, humidityHighRes) switch
            {
                (false, false) or (true, true) => 256,
                (false, true) => 208,
                (true, false) => 288
            };
        }

        int tempBytes = humidityEnabled ? ((RhStartPage - TempStartPage) * 32) : totalBytes;
        int rhBytes = totalBytes - (tempEnabled ? ((RhStartPage - TempStartPage) * 32) : 0);
        TempPartitionBytes = tempBytes;
        RhPartitionBytes = rhBytes;

        if (tempEnabled && humidityEnabled)
            CapacitySamples = Math.Min(tempBytes / TempBytesPerSample, rhBytes / RhBytesPerSample);
        else if (tempEnabled)
            CapacitySamples = tempBytes / TempBytesPerSample;
        else if (humidityEnabled)
            CapacitySamples = rhBytes / RhBytesPerSample;
        else
            CapacitySamples = 0;
    }
}

public sealed record MissionConfig
{
    public bool SynchronizeClock { get; set; } = true;
    public bool EnableRollover { get; set; } = true;
    public bool UseOneSecondTest { get; set; } = false;
    public int SampleRateSeconds { get; set; } = 600;
    public int StartDelayMinutes { get; set; } = 0;

    public bool EnableTemperature { get; set; } = true;
    public SensorResolution TemperatureResolution { get; set; } = SensorResolution.Low8Bit;
    public bool EnableTempAlarms { get; set; } = false;
    public double TempLowAlarmC { get; set; } = -10.0;
    public double TempHighAlarmC { get; set; } = 40.0;
    public bool EnableSuta { get; set; } = false;

    public bool EnableHumidity { get; set; } = true;
    public SensorResolution HumidityResolution { get; set; } = SensorResolution.Low8Bit;
    public bool EnableHumidityAlarms { get; set; } = false;
    public double HumidityLowAlarmRh { get; set; } = 20.0;
    public double HumidityHighAlarmRh { get; set; } = 80.0;

    public int EffectiveSampleRateSeconds => UseOneSecondTest ? 1 : Math.Max(1, SampleRateSeconds);

    public int MaxSamples(ThermochronModel model) => new DataLogLayout(
        tempEnabled: EnableTemperature,
        humidityEnabled: model.SupportsHumidity() && EnableHumidity,
        tempHighRes: !model.IsDS1921() && TemperatureResolution == SensorResolution.High11Or12Bit,
        humidityHighRes: model.SupportsHumidity() && HumidityResolution == SensorResolution.High11Or12Bit,
        totalBytes: model.DataLogCapacityBytes()).CapacitySamples;

    public TimeSpan MaxDuration(ThermochronModel model) =>
        TimeSpan.FromSeconds((double)MaxSamples(model) * EffectiveSampleRateSeconds);

    public static string FormatDuration(TimeSpan duration)
    {
        int total = Math.Max(0, (int)duration.TotalSeconds);
        int days = total / 86_400;
        int hours = (total % 86_400) / 3_600;
        int mins = (total % 3_600) / 60;
        if (days > 0) return $"{days}d {hours}h {mins}m";
        if (hours > 0) return $"{hours}h {mins}m";
        return $"{mins}m";
    }
}

public sealed record MissionSample(
    int Index,
    DateTimeOffset Timestamp,
    double? RawTemperatureC,
    double? CalibratedTemperatureC,
    double? RawHumidityPercent);

public sealed record RealTimeReading(
    DateTimeOffset Timestamp,
    double TemperatureC,
    double HumidityPercent);

public enum HumidityQcFlag
{
    Ok,
    ClampedOver100,
    InvalidBelow0
}

public static class HumidityQcFlagExtensions
{
    public static string WireValue(this HumidityQcFlag flag) => flag switch
    {
        HumidityQcFlag.Ok => "OK",
        HumidityQcFlag.ClampedOver100 => "CLAMPED_OVER_100",
        HumidityQcFlag.InvalidBelow0 => "INVALID_BELOW_0",
        _ => "OK"
    };
}

public sealed record HumidityEvaluation(double? Value, HumidityQcFlag QcFlag);

public sealed record MissionData(
    RomAddress Rom,
    MissionStatus Status,
    DS1923CalibrationData Calibration,
    IReadOnlyList<MissionSample> Samples)
{
    public IReadOnlyList<HumidityEvaluation?> EvaluatedHumidityValues(
        bool factoryCalibrated = true,
        bool tempCompensated = true,
        bool saturationDriftCompensated = true,
        bool limitSaturationDrift = true)
    {
        var unclamped = HumidityValues(
            factoryCalibrated: factoryCalibrated,
            tempCompensated: tempCompensated,
            saturationDriftCompensated: saturationDriftCompensated,
            limitSaturationDrift: false);

        var result = new HumidityEvaluation?[unclamped.Count];
        for (int i = 0; i < unclamped.Count; i++)
        {
            double? maybe = unclamped[i];
            if (maybe is not double rh)
            {
                result[i] = null;
            }
            else if (rh < 0.0)
            {
                result[i] = new HumidityEvaluation(null, HumidityQcFlag.InvalidBelow0);
            }
            else if (limitSaturationDrift && rh > 100.0)
            {
                result[i] = new HumidityEvaluation(100.0, HumidityQcFlag.ClampedOver100);
            }
            else
            {
                result[i] = new HumidityEvaluation(rh, HumidityQcFlag.Ok);
            }
        }
        return result;
    }

    public IReadOnlyList<double?> HumidityValues(
        bool factoryCalibrated = true,
        bool tempCompensated = true,
        bool saturationDriftCompensated = false,
        bool limitSaturationDrift = true)
    {
        var rawList = new double?[Samples.Count];
        var validIndices = new List<int>();
        var validRh = new List<double>();
        var validT = new List<double>();

        for (int i = 0; i < Samples.Count; i++)
        {
            MissionSample s = Samples[i];
            if (s.RawHumidityPercent is not double rawRh)
            {
                rawList[i] = null;
                continue;
            }
            double hCorr = factoryCalibrated ? Calibration.CorrectHumidity(rawRh) : rawRh;
            if (tempCompensated && s.CalibratedTemperatureC is double t)
            {
                hCorr = DS1923Calibration.TemperatureCompensateHumidity(hCorr, t);
            }
            rawList[i] = hCorr;
            validIndices.Add(i);
            validRh.Add(hCorr);
            validT.Add(s.CalibratedTemperatureC ?? 25.0);
        }

        var adjusted = DS1923Calibration.ApplySaturationDriftAndClamp(
            validRh,
            validT,
            Status.SampleRateSeconds,
            saturationDriftCompensated,
            limitSaturationDrift);

        for (int k = 0; k < validIndices.Count; k++)
        {
            rawList[validIndices[k]] = adjusted[k];
        }
        return rawList;
    }
}

public sealed record PasswordConfig(byte[]? ReadOnlyPassword = null, byte[]? FullAccessPassword = null)
{
    public static readonly PasswordConfig Default = new();

    public byte[] EffectiveReadOnlyBytes =>
        ReadOnlyPassword is { Length: 8 } ? ReadOnlyPassword : Enumerable.Repeat((byte)0xFF, 8).ToArray();

    public byte[] EffectiveFullAccessBytes =>
        FullAccessPassword is { Length: 8 } ? FullAccessPassword : Enumerable.Repeat((byte)0xFF, 8).ToArray();

    public static byte[] ParsePassword(string input)
    {
        string trimmed = input.Trim();
        if (trimmed.Length == 16 && trimmed.All(Uri.IsHexDigit))
        {
            return Convert.FromHexString(trimmed);
        }
        byte[] ascii = Encoding.ASCII.GetBytes(trimmed);
        if (ascii.Length > 8)
            throw new ArgumentException("Password must be at most 8 ASCII characters or 16 hex digits.", nameof(input));
        byte[] padded = new byte[8];
        Array.Copy(ascii, padded, ascii.Length);
        return padded;
    }
}
