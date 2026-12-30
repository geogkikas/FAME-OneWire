using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.Devices;

namespace FAMEOneWire.Core.Diagnostics;

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum DiagnosticMode
{
    [JsonPropertyName("readOnly")]
    ReadOnly,
    [JsonPropertyName("activeFull")]
    ActiveFull
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum DiagnosticCheckStatus
{
    [JsonPropertyName("pass")]
    Pass,
    [JsonPropertyName("warn")]
    Warn,
    [JsonPropertyName("fail")]
    Fail,
    [JsonPropertyName("skipped")]
    Skipped
}

public sealed record DiagnosticCheck(
    string Id,
    string Title,
    DiagnosticCheckStatus Status,
    int DurationMs,
    string Detail,
    string? RawHex = null);

public sealed record DiagnosticSnapshot(
    Dictionary<string, string> RawPages,
    string DecodedModel,
    string ModelEvidence,
    bool IsMissionActive,
    bool IsOscillatorEnabled,
    bool IsMemoryCleared,
    bool IsWaitingForTempAlarm,
    int SampleRateSeconds,
    int SampleCount,
    int TotalDeviceSamples,
    string? ClockDateUtc,
    int? DriftSeconds,
    string? CalibrationSummary,
    List<string> SamplePreview);

public sealed record DiagnosticReport(
    int SchemaVersion,
    string TimestampUtc,
    string AppVersion,
    string Os,
    string Transport,
    DiagnosticMode Mode,
    string RomHex,
    string RomWireBytesHex,
    string FamilyCodeHex,
    string DetectedModel,
    string ModelEvidence,
    DiagnosticSnapshot? PreSnapshot,
    DiagnosticSnapshot? PostSnapshot,
    List<DiagnosticCheck> Checks)
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase) }
    };

    public string ToPrettyJson() => JsonSerializer.Serialize(this, JsonOptions);

    public static DiagnosticReport FromJson(string json) =>
        JsonSerializer.Deserialize<DiagnosticReport>(json, JsonOptions)
        ?? throw new InvalidDataException("Invalid diagnostic report JSON.");

    public string SummaryText()
    {
        var lines = new List<string>
        {
            $"FAME OneWire Diagnostic Report (v{SchemaVersion})",
            $"OS: {Os} | App: {AppVersion} | Transport: {Transport}",
            $"Mode: {Mode} | Timestamp: {TimestampUtc}",
            $"Device: {DetectedModel} | ROM: {RomHex} | Family: {FamilyCodeHex} | Evidence: {ModelEvidence}",
            ""
        };
        foreach (var c in Checks)
        {
            string tag = c.Status switch
            {
                DiagnosticCheckStatus.Pass => "[PASS]",
                DiagnosticCheckStatus.Warn => "[WARN]",
                DiagnosticCheckStatus.Fail => "[FAIL]",
                DiagnosticCheckStatus.Skipped => "[SKIP]",
                _ => "[INFO]"
            };
            lines.Add($"{tag} {c.Title} ({c.DurationMs} ms) — {c.Detail}");
        }
        return string.Join("\n", lines);
    }
}

public static class HardwareDiagnosticRunner
{
    private static string IsoNow(DateTimeOffset? dt = null) =>
        (dt ?? DateTimeOffset.UtcNow).ToUniversalTime().ToString("O", CultureInfo.InvariantCulture);

    private static string ToHex(ReadOnlySpan<byte> bytes) => Convert.ToHexString(bytes);

    public static async Task<DiagnosticReport> RunAsync(
        IThermochronDriver driver,
        string transportName,
        string appVersion,
        DiagnosticMode mode,
        int? waitOverrideSeconds = null,
        Func<bool>? shouldSkipWait = null,
        Action<DiagnosticCheck>? onProgress = null,
        Action<int>? onCountdown = null,
        CancellationToken ct = default)
    {
        var checks = new List<DiagnosticCheck>();
        void Emit(DiagnosticCheck check)
        {
            checks.Add(check);
            onProgress?.Invoke(check);
        }

        var (preSnapshot, model, evidence) = await CaptureSnapshotAsync(driver, Emit, ct);
        DiagnosticSnapshot? postSnapshot = null;

        if (mode == DiagnosticMode.ActiveFull)
        {
            bool isDS1921 = model.IsDS1921();

            // Active 1: Stop & Halt
            var sw = Stopwatch.StartNew();
            try
            {
                await driver.StopMissionAsync(ct);
                await driver.HaltClockAsync(ct);
                var st = await driver.ReadStatusAsync(ct);
                bool ok = !st.IsMissionActive && !st.IsOscillatorEnabled;
                Emit(new DiagnosticCheck("active_stop_halt", "Active: Stop Mission & Halt RTC",
                    ok ? DiagnosticCheckStatus.Pass : DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds,
                    ok ? "MIP=0, EOSC=0 verified." : $"Unexpected state: MIP={(st.IsMissionActive ? 1 : 0)}, EOSC={(st.IsOscillatorEnabled ? 1 : 0)}"));
            }
            catch (Exception ex)
            {
                Emit(new DiagnosticCheck("active_stop_halt", "Active: Stop Mission & Halt RTC", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
            }

            // Active 2: Sync Clock
            sw.Restart();
            try
            {
                await driver.SyncClockAsync(DateTimeOffset.Now, ct);
                var (dt, running) = await driver.ReadClockStateAsync(ct);
                int drift = (int)Math.Round((dt - DateTimeOffset.Now).TotalSeconds);
                bool ok = running && Math.Abs(drift) <= 3;
                Emit(new DiagnosticCheck("active_sync_clock", "Active: Sync Clock",
                    ok ? DiagnosticCheckStatus.Pass : DiagnosticCheckStatus.Warn, (int)sw.ElapsedMilliseconds,
                    $"EOSC={(running ? 1 : 0)}, drift {(drift >= 0 ? "+" : "")}{drift}s"));
            }
            catch (Exception ex)
            {
                Emit(new DiagnosticCheck("active_sync_clock", "Active: Sync Clock", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
            }

            // Active 3: Clear Memory
            sw.Restart();
            try
            {
                await driver.ClearMemoryAsync(ct);
                var st = await driver.ReadStatusAsync(ct);
                bool ok = st.IsMemoryCleared && st.SampleCount == 0;
                Emit(new DiagnosticCheck("active_clear_memory", "Active: Clear Memory",
                    ok ? DiagnosticCheckStatus.Pass : DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds,
                    ok ? "MEMCLR=1, sampleCount=0 verified." : $"MEMCLR={(st.IsMemoryCleared ? 1 : 0)}, sampleCount={st.SampleCount}"));
            }
            catch (Exception ex)
            {
                Emit(new DiagnosticCheck("active_clear_memory", "Active: Clear Memory", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
            }

            // Active 4: Force Conversion
            sw.Restart();
            try
            {
                var reading = await driver.ForceConversionAsync(ct);
                bool tempOk = reading.TemperatureC is >= -45.0 and <= 145.0;
                bool rhOk = !model.SupportsHumidity() || reading.HumidityPercent is >= -5.0 and <= 110.0;
                string detail = model.SupportsHumidity()
                    ? string.Format(CultureInfo.InvariantCulture, "{0:F2}°C, {1:F1}%RH", reading.TemperatureC, reading.HumidityPercent)
                    : string.Format(CultureInfo.InvariantCulture, "{0:F2}°C", reading.TemperatureC);
                Emit(new DiagnosticCheck("active_force_conversion", "Active: Forced Conversion",
                    (tempOk && rhOk) ? DiagnosticCheckStatus.Pass : DiagnosticCheckStatus.Warn, (int)sw.ElapsedMilliseconds, detail));
            }
            catch (Exception ex)
            {
                Emit(new DiagnosticCheck("active_force_conversion", "Active: Forced Conversion", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
            }

            // Active 5: Start Test Mission & Wait
            sw.Restart();
            int waitSec = waitOverrideSeconds ?? (isDS1921 ? 65 : 4);
            bool skippedWait = false;
            try
            {
                var cfg = new MissionConfig
                {
                    SampleRateSeconds = isDS1921 ? 60 : 1,
                    StartDelayMinutes = 0,
                    EnableTemperature = true,
                    EnableHumidity = model.SupportsHumidity(),
                    TemperatureResolution = SensorResolution.High11Or12Bit,
                    HumidityResolution = SensorResolution.High11Or12Bit,
                    EnableRollover = false,
                    UseOneSecondTest = !isDS1921
                };
                await driver.StartMissionAsync(cfg, ct);
                for (int rem = waitSec; rem >= 1; rem--)
                {
                    if (shouldSkipWait?.Invoke() == true) { skippedWait = true; break; }
                    onCountdown?.Invoke(rem);
                    await Task.Delay(1000, ct);
                }
                onCountdown?.Invoke(0);
                Emit(new DiagnosticCheck("active_start_mission", "Active: Start Test Mission",
                    DiagnosticCheckStatus.Pass, (int)sw.ElapsedMilliseconds,
                    skippedWait
                        ? $"Started ({(isDS1921 ? "60s" : "1s")} rate). Wait skipped by user."
                        : $"Started ({(isDS1921 ? "60s" : "1s")} rate) and waited {waitSec}s."));
            }
            catch (Exception ex)
            {
                onCountdown?.Invoke(0);
                Emit(new DiagnosticCheck("active_start_mission", "Active: Start Test Mission", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
            }

            // Active 6: Readback Verification
            sw.Restart();
            try
            {
                var mission = await driver.ReadMissionDataAsync(null, ct);
                int count = mission.Samples.Count;
                var st = !mission.Status.IsMissionActive
                    ? DiagnosticCheckStatus.Fail
                    : (count >= 1 ? DiagnosticCheckStatus.Pass : DiagnosticCheckStatus.Warn);
                Emit(new DiagnosticCheck("active_readback", "Active: Readback Verification", st, (int)sw.ElapsedMilliseconds,
                    $"MIP={(mission.Status.IsMissionActive ? 1 : 0)}, read {count} sample(s)."));
            }
            catch (Exception ex)
            {
                Emit(new DiagnosticCheck("active_readback", "Active: Readback Verification", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
            }

            // Active 7: Cleanup (Stop & Halt) + Post-Snapshot
            sw.Restart();
            try
            {
                await driver.StopMissionAsync(ct);
                await driver.HaltClockAsync(ct);
                Emit(new DiagnosticCheck("active_cleanup", "Active: Cleanup (Stop & Halt)",
                    DiagnosticCheckStatus.Pass, (int)sw.ElapsedMilliseconds,
                    "Stopped mission and halted RTC to preserve battery."));
            }
            catch (Exception ex)
            {
                Emit(new DiagnosticCheck("active_cleanup", "Active: Cleanup (Stop & Halt)", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
            }

            var post = await CaptureSnapshotAsync(driver, _ => { }, ct);
            postSnapshot = post.Snapshot;
        }

        return new DiagnosticReport(
            SchemaVersion: 1,
            TimestampUtc: IsoNow(),
            AppVersion: appVersion,
            Os: "Windows",
            Transport: transportName,
            Mode: mode,
            RomHex: driver.Rom.HexString,
            RomWireBytesHex: ToHex(driver.Rom.WireBytes),
            FamilyCodeHex: $"0x{driver.Rom.FamilyCode:X2}",
            DetectedModel: model.DisplayName(),
            ModelEvidence: evidence,
            PreSnapshot: preSnapshot,
            PostSnapshot: postSnapshot,
            Checks: checks);
    }

    private static async Task<(DiagnosticSnapshot Snapshot, ThermochronModel Model, string Evidence)> CaptureSnapshotAsync(
        IThermochronDriver driver,
        Action<DiagnosticCheck> emit,
        CancellationToken ct)
    {
        var rom = driver.Rom;
        byte family = rom.FamilyCode;
        string familyHex = $"0x{family:X2}";

        // 1. ROM Identity
        var sw = Stopwatch.StartNew();
        bool crcValid = rom.WireBytes.Length == 8 && OneWireCrc.Crc8(rom.WireBytes.AsSpan(0, 7)) == rom.WireBytes[7];
        bool supported = family is 0x41 or 0x21 or 0x53;
        emit(new DiagnosticCheck("rom_identity", "ROM & Bus Discovery",
            (crcValid && supported) ? DiagnosticCheckStatus.Pass : DiagnosticCheckStatus.Fail,
            (int)sw.ElapsedMilliseconds,
            $"Family {familyHex}, CRC-8 {(crcValid ? "valid" : "INVALID")}, ROM {rom.HexString}",
            ToHex(rom.WireBytes)));

        // 2. Raw Pages Capture
        sw.Restart();
        var rawPages = new Dictionary<string, string>();
        var pageErrors = new List<string>();
        var pagesToRead = new List<int>();
        if (family == 0x41)
        {
            pagesToRead.AddRange(new[] { 16, 17, 18 });
            pagesToRead.AddRange(Enumerable.Range(128, 8));
            pagesToRead.AddRange(Enumerable.Range(256, 8));
        }
        else if (family == 0x21)
        {
            pagesToRead.Add(16);
            pagesToRead.AddRange(Enumerable.Range(128, 8));
        }
        else if (family == 0x53)
        {
            pagesToRead.AddRange(new[] { 16, 17, 18 });
            pagesToRead.AddRange(Enumerable.Range(128, 8));
        }
        else
        {
            pagesToRead.Add(16);
        }

        foreach (int p in pagesToRead)
        {
            try
            {
                byte[] bytes = await driver.ReadMemoryPageAsync(p, ct);
                rawPages[p.ToString(CultureInfo.InvariantCulture)] = ToHex(bytes);
            }
            catch (Exception ex)
            {
                pageErrors.Add($"p{p}: {ex.Message}");
            }
        }
        var pageStatus = pageErrors.Count == 0
            ? DiagnosticCheckStatus.Pass
            : (rawPages.Count == 0 ? DiagnosticCheckStatus.Fail : DiagnosticCheckStatus.Warn);
        emit(new DiagnosticCheck("raw_pages", "Raw Memory Page Dump", pageStatus, (int)sw.ElapsedMilliseconds,
            pageErrors.Count == 0
                ? $"Read {rawPages.Count} page(s) cleanly with CRC-16 verification."
                : $"Read {rawPages.Count} page(s), {pageErrors.Count} error(s): {string.Join("; ", pageErrors.Take(3))}"));

        // 3. Status & Model Identification
        sw.Restart();
        var model = family switch
        {
            0x21 => ThermochronModelExtensions.FromDS1921Rom(rom),
            0x53 => ThermochronModel.Ds1925,
            _ => ThermochronModel.Ds1923
        };
        string evidence = $"family={familyHex}";
        MissionStatus? statusObj = null;
        try
        {
            statusObj = await driver.ReadStatusAsync(ct);
            model = statusObj.DeviceModel;
            if (family == 0x41 && rawPages.TryGetValue("17", out string? p17Hex) && p17Hex.Length >= 14)
                evidence = $"reg_0x0226=0x{p17Hex.Substring(12, 2)}";
            else if (family == 0x21)
                evidence = $"DS1921_rom_code=0x{((rom.WireBytes[6] << 4) | (rom.WireBytes[5] >> 4)):X3}";
            else if (family == 0x53)
                evidence = "family=0x53 (DS1925)";

            bool borWarning = false;
            var flags = new List<string>
            {
                $"MIP={(statusObj.IsMissionActive ? 1 : 0)}",
                $"EOSC={(statusObj.IsOscillatorEnabled ? 1 : 0)}",
                $"MEMCLR={(statusObj.IsMemoryCleared ? 1 : 0)}",
                $"WFTA={(statusObj.IsWaitingForTemperatureAlarm ? 1 : 0)}"
            };
            if (family is 0x41 or 0x53 && rawPages.TryGetValue("16", out string? p16Hex) && p16Hex.Length >= 42)
            {
                byte alarmByte = Convert.ToByte(p16Hex.Substring(40, 2), 16);
                if ((alarmByte & 0x80) != 0) { borWarning = true; flags.Add("BOR=1!"); }
            }
            emit(new DiagnosticCheck("status_and_model", "Status & Model Identification",
                borWarning ? DiagnosticCheckStatus.Warn : DiagnosticCheckStatus.Pass, (int)sw.ElapsedMilliseconds,
                $"{model.DisplayName()} ({evidence}) | {string.Join(" ", flags)} | Samples {statusObj.SampleCount} / Rate {statusObj.SampleRateSeconds}s"));
        }
        catch (Exception ex)
        {
            emit(new DiagnosticCheck("status_and_model", "Status & Model Identification", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
        }

        // 4. Clock State
        sw.Restart();
        string? clockIso = null;
        int? driftSec = null;
        try
        {
            var (dt, running) = await driver.ReadClockStateAsync(ct);
            clockIso = IsoNow(dt);
            driftSec = (int)Math.Round((dt - DateTimeOffset.Now).TotalSeconds);
            emit(new DiagnosticCheck("clock_state", "Real-Time Clock State",
                (running && Math.Abs(driftSec.Value) > 60) ? DiagnosticCheckStatus.Warn : DiagnosticCheckStatus.Pass,
                (int)sw.ElapsedMilliseconds,
                running ? $"Running (drift {(driftSec >= 0 ? "+" : "")}{driftSec}s)" : "Halted (Low-Power Mode)"));
        }
        catch (Exception ex)
        {
            emit(new DiagnosticCheck("clock_state", "Real-Time Clock State", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
        }

        // 5. Calibration & Data Sanity
        sw.Restart();
        string? calSummary = null;
        var preview = new List<string>();
        try
        {
            var cal = await driver.ReadCalibrationAsync(model, ct);
            calSummary = string.Format(CultureInfo.InvariantCulture, "coeffA={0:F6} coeffB={1:F6} coeffC={2:F6}", cal.CoeffA, cal.CoeffB, cal.CoeffC);
            var mission = await driver.ReadMissionDataAsync(null, ct);
            var temps = mission.Samples.Where(s => s.CalibratedTemperatureC.HasValue).Select(s => s.CalibratedTemperatureC!.Value).ToList();
            var rhs = model.SupportsHumidity()
                ? mission.Samples.Where(s => s.RawHumidityPercent.HasValue).Select(s => s.RawHumidityPercent!.Value).ToList()
                : new List<double>();
            bool badTemp = temps.Any(t => t < -45.0 || t > 145.0 || double.IsNaN(t));
            bool badRh = rhs.Any(h => h < -5.0 || h > 110.0 || double.IsNaN(h));

            var headTail = mission.Samples.Take(5).Concat(mission.Samples.Count > 5 ? mission.Samples.TakeLast(5) : Enumerable.Empty<MissionSample>());
            foreach (var s in headTail)
            {
                string tStr = s.CalibratedTemperatureC is double t ? t.ToString("F2", CultureInfo.InvariantCulture) + "°C" : "nil";
                string hStr = model.SupportsHumidity()
                    ? (s.RawHumidityPercent is double h ? " " + h.ToString("F1", CultureInfo.InvariantCulture) + "%" : " nil")
                    : "";
                preview.Add($"#{s.Index} {IsoNow(s.Timestamp)} {tStr}{hStr}");
            }

            string detail = mission.Samples.Count == 0
                ? "No stored samples (calibration loaded)."
                : string.Format(CultureInfo.InvariantCulture, "{0} sample(s) decoded | Temp [{1:F2}, {2:F2}]°C{3}",
                    mission.Samples.Count, temps.Count > 0 ? temps.Min() : 0, temps.Count > 0 ? temps.Max() : 0,
                    (badTemp || badRh) ? " — OUT OF RANGE!" : "");
            emit(new DiagnosticCheck("calibration_and_data", "Calibration & Sample Sanity",
                (badTemp || badRh) ? DiagnosticCheckStatus.Warn : DiagnosticCheckStatus.Pass, (int)sw.ElapsedMilliseconds, detail));
        }
        catch (Exception ex)
        {
            emit(new DiagnosticCheck("calibration_and_data", "Calibration & Sample Sanity", DiagnosticCheckStatus.Fail, (int)sw.ElapsedMilliseconds, ex.Message));
        }

        var snapshot = new DiagnosticSnapshot(
            rawPages, model.DisplayName(), evidence,
            statusObj?.IsMissionActive ?? false, statusObj?.IsOscillatorEnabled ?? false,
            statusObj?.IsMemoryCleared ?? false, statusObj?.IsWaitingForTemperatureAlarm ?? false,
            statusObj?.SampleRateSeconds ?? 0, statusObj?.SampleCount ?? 0, statusObj?.TotalDeviceSamples ?? 0,
            clockIso, driftSec, calSummary, preview);

        return (snapshot, model, evidence);
    }
}
