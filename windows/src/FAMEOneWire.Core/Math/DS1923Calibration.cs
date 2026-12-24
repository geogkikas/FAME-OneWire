namespace FAMEOneWire.Core.MathUtils;

public sealed record DS1923CalibrationData
{
    public double CoeffA { get; }
    public double CoeffB { get; }
    public double CoeffC { get; }
    public double RhCoeffA { get; }
    public double RhCoeffB { get; }
    public double RhCoeffC { get; }
    public double Tr2 { get; }
    public double Tc2 { get; }
    public double Tr3 { get; }
    public double Tc3 { get; }
    public double Hr1 { get; }
    public double Hc1 { get; }
    public double Hr2 { get; }
    public double Hc2 { get; }
    public double Hr3 { get; }
    public double Hc3 { get; }

    public static readonly DS1923CalibrationData Identity = new(
        tr2: 0, tc2: 0, tr3: 50, tc3: 50, tr1: 60.0,
        hr1: 20, hc1: 20, hr2: 60, hc2: 60, hr3: 90, hc3: 90);

    public DS1923CalibrationData(
        double tr2, double tc2, double tr3, double tc3,
        double tr1 = 60.0,
        double hr1 = 20, double hc1 = 20,
        double hr2 = 60, double hc2 = 60,
        double hr3 = 90, double hc3 = 90)
    {
        Tr2 = tr2; Tc2 = tc2; Tr3 = tr3; Tc3 = tc3;

        double err2 = tc2 - tr2;
        double err3 = tc3 - tr3;
        double err1 = err2;

        double denom = (tr2 * tr2 - tr1 * tr1) * (tr3 - tr1) + (tr3 * tr3 - tr1 * tr1) * (tr1 - tr2);
        if (Math.Abs(denom) > 1e-9 && Math.Abs(tr2 * tr2 - tr1 * tr1) > 1e-9)
        {
            double b = ((tr2 * tr2 - tr1 * tr1) * (err3 - err1)) / denom;
            double a = (b * (tr1 - tr2)) / (tr2 * tr2 - tr1 * tr1);
            double c = err1 - a * tr1 * tr1 - b * tr1;
            CoeffA = a; CoeffB = b; CoeffC = c;
        }

        Hr1 = hr1; Hc1 = hc1; Hr2 = hr2; Hc2 = hc2; Hr3 = hr3; Hc3 = hc3;

        double rhErr1 = hc1 - hr1;
        double rhErr2 = hc2 - hr2;
        double rhErr3 = hc3 - hr3;
        double hr1Sq = hr1 * hr1;
        double hr2Sq = hr2 * hr2;
        double hr3Sq = hr3 * hr3;

        double rhDenom = (hr2Sq - hr1Sq) * (hr3 - hr1) + (hr3Sq - hr1Sq) * (hr1 - hr2);
        if (Math.Abs(rhDenom) > 1e-9 && Math.Abs(hr2Sq - hr1Sq) > 1e-9)
        {
            double rhNumB = (hr2Sq - hr1Sq) * (rhErr3 - rhErr1) + hr3Sq * (rhErr1 - rhErr2) + hr1Sq * (rhErr2 - rhErr1);
            double b = rhNumB / rhDenom;
            double a = (rhErr2 - rhErr1 + b * (hr1 - hr2)) / (hr2Sq - hr1Sq);
            double c = rhErr1 - a * hr1Sq - b * hr1;
            RhCoeffA = a; RhCoeffB = b; RhCoeffC = c;
        }
    }

    public static DS1923CalibrationData FromPage18(ReadOnlySpan<byte> page18, double offset = 41.0, double tr1 = 60.0)
    {
        if (page18.Length < 8) return Identity;

        double DecodeTemp(byte hi, byte lo) => hi / 2.0 + lo / 512.0 - offset;
        static double DecodeRh(byte hi, byte lo)
        {
            int word = (hi * 256) + lo;
            return ((word * 5.02 / 65536.0) - 0.958) / 0.0307;
        }

        double tr2 = DecodeTemp(page18[0], page18[1]);
        double tc2 = DecodeTemp(page18[2], page18[3]);
        double tr3 = DecodeTemp(page18[4], page18[5]);
        double tc3 = DecodeTemp(page18[6], page18[7]);

        if (page18.Length >= 20)
        {
            return new DS1923CalibrationData(
                tr2, tc2, tr3, tc3, tr1,
                DecodeRh(page18[8], page18[9]), DecodeRh(page18[10], page18[11]),
                DecodeRh(page18[12], page18[13]), DecodeRh(page18[14], page18[15]),
                DecodeRh(page18[16], page18[17]), DecodeRh(page18[18], page18[19]));
        }
        return new DS1923CalibrationData(tr2, tc2, tr3, tc3, tr1);
    }

    public double CorrectTemperature(double rawC) =>
        rawC - (CoeffA * rawC * rawC + CoeffB * rawC + CoeffC);

    public double CorrectHumidity(double rawRh) =>
        rawRh - (RhCoeffA * rawRh * rawRh + RhCoeffB * rawRh + RhCoeffC);
}

public static class DS1923Calibration
{
    public static double RawTemperatureCelsius(byte lowByte, byte highByte, bool highResolution, double offset = 41.0) =>
        highResolution
            ? highByte / 2.0 + lowByte / 512.0 - offset
            : highByte / 2.0 - offset;

    public static double RawHumidityPercent(byte lowByte, byte highByte, bool highResolution)
    {
        double adval = highResolution
            ? ((((highByte * 256) + lowByte) / 16) * 5.02) / 4096.0
            : (highByte * 5.02) / 256.0;
        return (adval - 0.958) / 0.0307;
    }

    public static double TemperatureCompensateHumidity(double correctedRh, double temperatureC)
    {
        const double k = 0.0307;
        const double alpha = 0.0035;
        const double beta = 0.000043;
        double gamma = temperatureC > 15.0 ? 0.00001 : -0.00005;
        const double delta = 0.000002;
        double dt = temperatureC - 25.0;

        double num = correctedRh * k + alpha * dt - beta * dt * dt;
        double den = k + gamma * dt - delta * dt * dt;
        return Math.Abs(den) > 1e-9 ? num / den : correctedRh;
    }

    public static IReadOnlyList<double> ApplySaturationDriftAndClamp(
        IReadOnlyList<double> humiditySeries,
        IReadOnlyList<double> temperaturesC,
        int sampleRateSeconds,
        bool applySaturationDrift,
        bool limitTo0And100Percent)
    {
        var result = new double[humiditySeries.Count];
        int rate = Math.Max(1, sampleRateSeconds);
        int elapsedHighSeconds = 0;
        double hourSumRh = 0.0;
        double hourSumT = 0.0;
        int hourSampleCount = 0;
        int completedHourIndex = 0;
        double accumulatedDrift = 0.0;

        for (int idx = 0; idx < humiditySeries.Count; idx++)
        {
            double rh = humiditySeries[idx];
            double temp = idx < temperaturesC.Count ? temperaturesC[idx] : 25.0;
            double adjusted = rh;

            if (applySaturationDrift)
            {
                if (rh >= 70.0)
                {
                    hourSumRh += rh;
                    hourSumT += temp;
                    hourSampleCount++;
                    elapsedHighSeconds += rate;

                    while (elapsedHighSeconds >= 3600)
                    {
                        completedHourIndex++;
                        double arh = hourSumRh / Math.Max(1, hourSampleCount);
                        double tk = hourSumT / Math.Max(1, hourSampleCount);
                        double term = (0.0156 * arh * Math.Pow(2.54, -0.3502 * completedHourIndex)) / (1.0 + (tk - 25.0) / 100.0);
                        accumulatedDrift += term;
                        elapsedHighSeconds -= 3600;
                        if (elapsedHighSeconds > 0)
                        {
                            hourSumRh = rh;
                            hourSumT = temp;
                            hourSampleCount = 1;
                        }
                        else
                        {
                            hourSumRh = 0;
                            hourSumT = 0;
                            hourSampleCount = 0;
                        }
                    }
                    adjusted = rh - accumulatedDrift;
                }
                else
                {
                    elapsedHighSeconds = 0;
                    hourSumRh = 0;
                    hourSumT = 0;
                    hourSampleCount = 0;
                    completedHourIndex = 0;
                    accumulatedDrift = 0;
                }
            }

            if (limitTo0And100Percent)
            {
                adjusted = Math.Min(100.0, Math.Max(0.0, adjusted));
            }
            result[idx] = adjusted;
        }
        return result;
    }
}
