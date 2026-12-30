using System.Text.RegularExpressions;

namespace FAMEOneWire.Core.Devices;

public enum BatteryHealthTier
{
    Good,
    Moderate,
    ReplaceSoon
}

public sealed record BatteryEstimate(
    int TotalDeviceSamples,
    int ReferenceBudgetSamples,
    double EstimatedUsedPercent,
    BatteryHealthTier Tier,
    bool IdleClockWarning)
{
    public string TierLabel => Tier switch
    {
        BatteryHealthTier.Good => "Good",
        BatteryHealthTier.Moderate => "Moderate",
        BatteryHealthTier.ReplaceSoon => "Replace Soon",
        _ => "Good"
    };

    public static BatteryEstimate FromStatus(MissionStatus status, bool isHighResolution)
    {
        int budget = status.DeviceModel == ThermochronModel.Ds1925
            ? 2_000_000
            : (isHighResolution ? 500_000 : 1_000_000);
        double pct = Math.Min(100.0, Math.Max(0.0, (double)status.TotalDeviceSamples / budget * 100.0));
        BatteryHealthTier tier = pct < 50.0 ? BatteryHealthTier.Good
            : (pct < 80.0 ? BatteryHealthTier.Moderate : BatteryHealthTier.ReplaceSoon);
        bool idleWarning = !status.IsMissionActive && status.IsOscillatorEnabled;
        return new BatteryEstimate(status.TotalDeviceSamples, budget, pct, tier, idleWarning);
    }
}

public sealed record MissionSummary(
    int SampleCount,
    DateTimeOffset? FirstTimestamp,
    DateTimeOffset? LastTimestamp,
    double? TempMin,
    double? TempMax,
    double? TempMean,
    double? TempSD,
    double? RhMin,
    double? RhMax,
    double? RhMean,
    double? RhSD,
    double? DewPointMeanC,
    double? DewPointMaxC,
    int TempAlarmBreachCount,
    int RhAlarmBreachCount,
    int Over100RhCount,
    int NegativeRhCount,
    double? TempQ25 = null,
    double? TempQ75 = null,
    double? RhQ25 = null,
    double? RhQ75 = null)
{
    public TimeSpan? Span => (FirstTimestamp, LastTimestamp) is (DateTimeOffset a, DateTimeOffset b) ? b - a : null;

    public static double? DewPointCelsius(double tempC, double rh)
    {
        if (rh <= 0 || rh > 100.0) return null;
        const double a = 17.625;
        const double b = 243.04;
        double alpha = Math.Log(rh / 100.0) + (a * tempC) / (b + tempC);
        return (b * alpha) / (a - alpha);
    }

    public static MissionSummary Compute(
        MissionData data,
        TemperatureUnit unit,
        bool factoryCalibrated = true,
        bool tempCompensated = true,
        bool saturationDriftCompensated = true,
        bool limitSaturationDrift = true)
    {
        var temps = new List<double>();
        int tempBreaches = 0;
        foreach (var s in data.Samples)
        {
            if (s.CalibratedTemperatureC is not double tC) continue;
            temps.Add(unit.ConvertFromCelsius(tC));
            if (data.Status.TempAlarmLow is double low && tC < low) tempBreaches++;
            else if (data.Status.TempAlarmHigh is double high && tC > high) tempBreaches++;
        }

        var evals = data.EvaluatedHumidityValues(factoryCalibrated, tempCompensated, saturationDriftCompensated, limitSaturationDrift);
        var rhs = new List<double>();
        int over100 = 0, neg = 0, rhBreaches = 0;
        var dewPoints = new List<double>();

        for (int i = 0; i < data.Samples.Count; i++)
        {
            if (evals[i] is not HumidityEvaluation ev) continue;
            if (ev.QcFlag == HumidityQcFlag.ClampedOver100) over100++;
            if (ev.QcFlag == HumidityQcFlag.InvalidBelow0) { neg++; continue; }
            if (ev.Value is not double rh) continue;

            rhs.Add(rh);
            if (data.Status.HumidityAlarmLow is double hLow && rh < hLow) rhBreaches++;
            else if (data.Status.HumidityAlarmHigh is double hHigh && rh > hHigh) rhBreaches++;

            if (data.Samples[i].CalibratedTemperatureC is double tC && DewPointCelsius(tC, rh) is double dp)
            {
                dewPoints.Add(dp);
            }
        }

        static double? Percentile(double p, double[] sorted)
        {
            if (sorted.Length == 0) return null;
            if (sorted.Length == 1) return sorted[0];
            double idx = Math.Max(0.0, Math.Min(1.0, p)) * (sorted.Length - 1);
            int lo = (int)Math.Floor(idx);
            int hi = (int)Math.Ceiling(idx);
            double frac = idx - lo;
            return sorted[lo] + frac * (sorted[hi] - sorted[lo]);
        }

        static (double? min, double? max, double? mean, double? sd, double? q25, double? q75) Stats(List<double> values)
        {
            if (values.Count == 0) return (null, null, null, null, null, null);
            var sorted = values.OrderBy(v => v).ToArray();
            double min = sorted[0], max = sorted[^1], mean = values.Average();
            double? q25 = Percentile(0.25, sorted);
            double? q75 = Percentile(0.75, sorted);
            if (values.Count < 2) return (min, max, mean, 0.0, q25, q75);
            double variance = values.Sum(v => (v - mean) * (v - mean)) / (values.Count - 1);
            return (min, max, mean, Math.Sqrt(variance), q25, q75);
        }

        var tStats = Stats(temps);
        var rStats = Stats(rhs);

        return new MissionSummary(
            SampleCount: data.Samples.Count,
            FirstTimestamp: data.Samples.FirstOrDefault()?.Timestamp,
            LastTimestamp: data.Samples.LastOrDefault()?.Timestamp,
            TempMin: tStats.min, TempMax: tStats.max, TempMean: tStats.mean, TempSD: tStats.sd,
            RhMin: rStats.min, RhMax: rStats.max, RhMean: rStats.mean, RhSD: rStats.sd,
            DewPointMeanC: dewPoints.Count > 0 ? dewPoints.Average() : null,
            DewPointMaxC: dewPoints.Count > 0 ? dewPoints.Max() : null,
            TempAlarmBreachCount: tempBreaches,
            RhAlarmBreachCount: rhBreaches,
            Over100RhCount: over100,
            NegativeRhCount: neg,
            TempQ25: tStats.q25, TempQ75: tStats.q75,
            RhQ25: rStats.q25, RhQ75: rStats.q75);
    }
}

public sealed record StudyPreset(Guid Id, string Name, MissionConfig Config)
{
    public static IReadOnlyList<StudyPreset> BuiltInDefaults { get; } = new[]
    {
        new StudyPreset(
            Guid.Parse("11111111-1111-1111-1111-111111111101"),
            "High-Res Short (1 min, 0.0625°C / 0.04%RH)",
            new MissionConfig
            {
                SampleRateSeconds = 60,
                EnableRollover = false,
                TemperatureResolution = SensorResolution.High11Or12Bit,
                HumidityResolution = SensorResolution.High11Or12Bit
            }),
        new StudyPreset(
            Guid.Parse("11111111-1111-1111-1111-111111111102"),
            "Standard Field Study (5 min, 8-bit)",
            new MissionConfig
            {
                SampleRateSeconds = 300,
                EnableRollover = false,
                TemperatureResolution = SensorResolution.Low8Bit,
                HumidityResolution = SensorResolution.Low8Bit
            }),
        new StudyPreset(
            Guid.Parse("11111111-1111-1111-1111-111111111103"),
            "Extended 28-Day (10 min, 8-bit)",
            new MissionConfig
            {
                SampleRateSeconds = 600,
                EnableRollover = false,
                TemperatureResolution = SensorResolution.Low8Bit,
                HumidityResolution = SensorResolution.Low8Bit
            })
    };
}

public static partial class AliasSanitizer
{
    [GeneratedRegex("[^A-Za-z0-9_-]")]
    private static partial Regex InvalidCharsRegex();

    public static string SanitizeForFilename(string input)
    {
        string trimmed = input.Trim().Replace(' ', '_');
        return InvalidCharsRegex().Replace(trimmed, "");
    }
}
