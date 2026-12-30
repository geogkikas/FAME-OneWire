using System.Globalization;
using System.IO.Compression;
using System.Text;
using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.Devices;
using FAMEOneWire.Core.Diagnostics;
using FAMEOneWire.Core.Export;
using FAMEOneWire.Core.MathUtils;
using FAMEOneWire.Core.Transport;
using Xunit;

namespace FAMEOneWire.Core.Tests;

public sealed class CoreTests
{
    [Fact]
    public void Crc8AndRomParsingMatchDallasVectors()
    {
        // Official Dallas/Maxim AN27 CRC-8 test vector
        byte[] vector7 = { 0x02, 0x1C, 0xB8, 0x01, 0x00, 0x00, 0x00 };
        Assert.Equal(0xA2, OneWireCrc.Crc8(vector7));

        byte[] badRom = { 0x02, 0x1C, 0xB8, 0x01, 0x00, 0x00, 0x00, 0x00 };
        Assert.Throws<InvalidDataException>(() => new RomAddress(badRom));

        byte[] rom7 = { 0x41, 0xA2, 0x5B, 0x19, 0x00, 0x00, 0x00 };
        byte crc = OneWireCrc.Crc8(rom7);
        var rom = new RomAddress(rom7.Append(crc).ToArray());
        Assert.Equal(0x41, rom.FamilyCode);
        Assert.True(rom.IsSupportedLogger);
        Assert.False(rom.IsAdapterId);
        Assert.Equal("DS1922 / DS1923", rom.PartName);
        Assert.Equal(16, rom.HexString.Length);
    }

    [Fact]
    public async Task SimulatedDS1923DecodesCurrentYearMonthDay()
    {
        var sim = new SimulatedThermochronTransport(ThermochronModel.Ds1923);
        await sim.OpenAsync();
        var driver = new DS1923Driver(sim, sim.DeviceRom);
        var clock = await driver.ReadClockStateAsync();
        var now = DateTimeOffset.Now;
        Assert.Equal(now.Year, clock.Timestamp.Year);
        Assert.Equal(now.Month, clock.Timestamp.Month);
        Assert.Equal(now.Day, clock.Timestamp.Day);
    }

    [Fact]
    public void SaturationDriftDatasheetPage52AndBelow70Invariance()
    {
        // Datasheet p. 52 example: 8 hours at ~91..93.7 %RH -> ~90.24 %RH
        double[] series = { 91.1, 92.5, 92.9, 93.1, 93.2, 93.3, 93.6, 93.7 };
        double[] temps = { 25.1, 25.0, 24.9, 25.0, 25.1, 25.1, 25.0, 24.9 };
        var compensated = DS1923Calibration.ApplySaturationDriftAndClamp(series, temps, 3600, true, false);
        Assert.Equal(90.243, compensated[^1], 2);

        // < 70 %RH must never be modified
        double[] mixed = { 55.0, 69.9, 85.0, 85.0, 60.0 };
        double[] tMixed = { 25.0, 25.0, 25.0, 25.0, 25.0 };
        var noDrift = DS1923Calibration.ApplySaturationDriftAndClamp(mixed, tMixed, 3600, false, false);
        var withDrift = DS1923Calibration.ApplySaturationDriftAndClamp(mixed, tMixed, 3600, true, false);
        Assert.Equal(noDrift[0], withDrift[0], 6);
        Assert.Equal(noDrift[1], withDrift[1], 6);
        Assert.Equal(noDrift[4], withDrift[4], 6);
        Assert.True(withDrift[2] < noDrift[2]);
        Assert.True(withDrift[3] < withDrift[2]);
    }

    [Fact]
    public void DS1922TAndDS1921FormulasMatchDatasheets()
    {
        Assert.Equal(1.0, ThermochronModel.Ds1922T.TempOffsetC());
        Assert.Equal(90.0, ThermochronModel.Ds1922T.TempTr1());
        Assert.Equal(100.0, DS1923Calibration.RawTemperatureCelsius(0x00, 202, true, 1.0), 4);

        Assert.Equal(20.0, ThermochronModel.Ds1921G.DecodeDS1921Temperature(120), 3);
        Assert.Equal(36.5, ThermochronModel.Ds1921H.DecodeDS1921Temperature(176), 3);
        Assert.Equal(15.0, ThermochronModel.Ds1921Z.DecodeDS1921Temperature(164), 3);
    }

    [Fact]
    public void DS1925EpochAndSignedTemperatureDecoding()
    {
        Assert.Equal(25.5, DS1925Driver.DecodeTemperature(0x98, 0x01, true), 4);
        Assert.Equal(-10.25, DS1925Driver.DecodeTemperature(0x5C, 0xFF, true), 4);
        Assert.Equal(25.0, DS1925Driver.DecodeTemperature(0x00, 130, false), 4);

        var dt = DateTimeOffset.FromUnixTimeSeconds(1_780_000_123);
        byte[] encoded = DS1925Driver.EncodeEpochDate(dt);
        Assert.Equal(dt, DS1925Driver.DecodeEpochDate(encoded));
    }

    [Fact]
    public async Task All8SimulatedModelsWorkEndToEndWithCsvAndXlsx()
    {
        foreach (var model in Enum.GetValues<ThermochronModel>())
        {
            var sim = new SimulatedThermochronTransport(model);
            await sim.OpenAsync();
            var devices = await sim.SearchDevicesAsync();
            Assert.Equal(2, devices.Count);

            IThermochronDriver driver = sim.DeviceRom.FamilyCode switch
            {
                0x21 => new DS1921Driver(sim, sim.DeviceRom),
                0x53 => new DS1925Driver(sim, sim.DeviceRom),
                _ => new DS1923Driver(sim, sim.DeviceRom)
            };

            var status = await driver.ReadStatusAsync();
            Assert.Equal(model, status.DeviceModel);
            Assert.Equal(model.SupportsHumidity(), status.HumidityLoggingEnabled);

            var mission = await driver.ReadMissionDataAsync();
            Assert.Equal(24, mission.Samples.Count);
            Assert.NotNull(mission.Samples[0].CalibratedTemperatureC);

            string csv = CsvExporter.ExportTemperatureCsv(mission, TemperatureUnit.Celsius);
            Assert.Contains($"1-Wire/iButton Part Number: {model.DisplayName()}", csv);

            byte[] xlsx = XlsxTemplateExporter.ExportTemplateWorkbook(mission, TemperatureUnit.Celsius);
            using var ms = new MemoryStream(xlsx);
            using var zip = new ZipArchive(ms, ZipArchiveMode.Read);
            Assert.NotNull(zip.GetEntry("xl/worksheets/sheet1.xml"));
            Assert.Equal(model.SupportsHumidity(), zip.GetEntry("xl/worksheets/sheet2.xml") is not null);
        }
    }

    [Fact]
    public async Task DS1923Lifecycle_StopHaltSyncClear0x96AndStartMission()
    {
        var sim = new SimulatedThermochronTransport(ThermochronModel.Ds1923);
        await sim.OpenAsync();
        var driver = new DS1923Driver(sim, sim.DeviceRom);

        await driver.StopMissionAsync();
        var stopped = await driver.ReadStatusAsync();
        Assert.False(stopped.IsMissionActive);

        await driver.HaltClockAsync();
        var haltedClock = await driver.ReadClockStateAsync();
        Assert.False(haltedClock.IsRunning);

        await driver.SyncClockAsync(DateTimeOffset.Now);
        var runningClock = await driver.ReadClockStateAsync();
        Assert.True(runningClock.IsRunning);

        await driver.ClearMemoryAsync();
        var cleared = await driver.ReadStatusAsync();
        Assert.True(cleared.IsMemoryCleared);
        Assert.Equal(0, cleared.SampleCount);

        var cfg = new MissionConfig { SampleRateSeconds = 60, EnableTemperature = true, EnableHumidity = true };
        await driver.StartMissionAsync(cfg);
        var started = await driver.ReadStatusAsync();
        Assert.True(started.IsMissionActive);
        Assert.Equal(60, started.SampleRateSeconds);
    }

    [Fact]
    public async Task ExportersUseDotDecimalUnderGreekCulture()
    {
        var originalCulture = CultureInfo.CurrentCulture;
        var originalUiCulture = CultureInfo.CurrentUICulture;
        try
        {
            var greek = new CultureInfo("el-GR");
            CultureInfo.CurrentCulture = greek;
            CultureInfo.CurrentUICulture = greek;

            var sim = new SimulatedThermochronTransport(ThermochronModel.Ds1923);
            await sim.OpenAsync();
            var driver = new DS1923Driver(sim, sim.DeviceRom);
            var mission = await driver.ReadMissionDataAsync();

            string tempCsv = CsvExporter.ExportTemperatureCsv(mission, TemperatureUnit.Celsius);
            string humCsv = CsvExporter.ExportHumidityCsv(mission);
            string combinedCsv = CsvExporter.ExportCombinedCsv(mission, TemperatureUnit.Celsius);

            // Check data rows after header contain dot decimals and no comma decimal values
            var tempDataLines = tempCsv.Split('\n', StringSplitOptions.RemoveEmptyEntries)
                .SkipWhile(l => !l.StartsWith("Date/Time,")).Skip(1).ToList();
            Assert.NotEmpty(tempDataLines);
            Assert.Contains(tempDataLines, l => l.Split(',')[2].Contains('.'));
            Assert.All(tempDataLines, l => Assert.Equal(3, l.Split(',').Length));

            var humDataLines = humCsv.Split('\n', StringSplitOptions.RemoveEmptyEntries)
                .SkipWhile(l => !l.StartsWith("Date/Time,")).Skip(1).ToList();
            Assert.NotEmpty(humDataLines);
            Assert.Contains(humDataLines, l => l.Split(',')[2].Contains('.'));
            Assert.All(humDataLines, l => Assert.Equal(4, l.Split(',').Length));

            var combinedDataLines = combinedCsv.Split('\n', StringSplitOptions.RemoveEmptyEntries)
                .SkipWhile(l => !l.StartsWith("ISO8601_Timestamp,")).Skip(1).ToList();
            Assert.NotEmpty(combinedDataLines);
            Assert.Contains(combinedDataLines, l => l.Split(',')[1].Contains('.'));
            Assert.Contains(combinedDataLines, l => l.Split(',')[2].Contains('.'));
            Assert.All(combinedDataLines, l => Assert.Equal(4, l.Split(',').Length));
        }
        finally
        {
            CultureInfo.CurrentCulture = originalCulture;
            CultureInfo.CurrentUICulture = originalUiCulture;
        }
    }

    [Fact]
    public async Task DiagnosticsReadOnlySnapshotWorksForAll8Models()
    {
        foreach (var model in Enum.GetValues<ThermochronModel>())
        {
            var sim = new SimulatedThermochronTransport(model);
            await sim.OpenAsync();
            IThermochronDriver driver = sim.DeviceRom.FamilyCode switch
            {
                0x21 => new DS1921Driver(sim, sim.DeviceRom),
                0x53 => new DS1925Driver(sim, sim.DeviceRom),
                _ => new DS1923Driver(sim, sim.DeviceRom)
            };

            var report = await HardwareDiagnosticRunner.RunAsync(driver, "Sim", "2.3.0-test", DiagnosticMode.ReadOnly);
            Assert.Equal(1, report.SchemaVersion);
            Assert.Equal(model.DisplayName(), report.DetectedModel);
            Assert.NotNull(report.PreSnapshot);
            Assert.NotEmpty(report.PreSnapshot!.RawPages);
            Assert.DoesNotContain(report.Checks, c => c.Status == DiagnosticCheckStatus.Fail);
        }
    }

    [Fact]
    public async Task DiagnosticsActiveSelfTestAndReplayRoundTripForDS1922L()
    {
        var sim = new SimulatedThermochronTransport(ThermochronModel.Ds1922L);
        await sim.OpenAsync();
        var driver = new DS1923Driver(sim, sim.DeviceRom);

        var report = await HardwareDiagnosticRunner.RunAsync(
            driver, "Sim", "2.3.0-test", DiagnosticMode.ActiveFull, waitOverrideSeconds: 0);
        Assert.Equal("DS1922L", report.DetectedModel);
        Assert.NotNull(report.PreSnapshot);
        Assert.NotNull(report.PostSnapshot);
        Assert.Contains(report.Checks, c => c.Id == "active_stop_halt" && c.Status == DiagnosticCheckStatus.Pass);
        Assert.Contains(report.Checks, c => c.Id == "active_clear_memory" && c.Status == DiagnosticCheckStatus.Pass);
        Assert.Contains(report.Checks, c => c.Id == "active_export_verify" && c.Status == DiagnosticCheckStatus.Pass);
        Assert.Contains(report.Checks, c => c.Id == "active_lowres_mission" && c.Status == DiagnosticCheckStatus.Pass);
        Assert.Contains(report.Checks, c => c.Id == "active_minute_delay_rollover" && c.Status == DiagnosticCheckStatus.Pass);
        Assert.Contains(report.Checks, c => c.Id == "active_alarms_roundtrip" && c.Status == DiagnosticCheckStatus.Pass);
        Assert.Contains(report.Checks, c => c.Id == "active_suta_wfta" && c.Status == DiagnosticCheckStatus.Pass);

        string json = report.ToPrettyJson();
        var decoded = DiagnosticReport.FromJson(json);
        var replay = SimulatedThermochronTransport.FromDiagnosticReport(decoded);
        await replay.OpenAsync();
        Assert.Equal(ThermochronModel.Ds1922L, replay.Model);
        Assert.Equal(sim.DeviceRom, replay.DeviceRom);
        var replayStatus = await new DS1923Driver(replay, replay.DeviceRom).ReadStatusAsync();
        Assert.Equal(ThermochronModel.Ds1922L, replayStatus.DeviceModel);
        Assert.Equal(report.PreSnapshot!.SampleCount, replayStatus.SampleCount);
    }

    [Fact]
    public async Task WftaFlagUsesBit4PerDatasheet()
    {
        var sim = new SimulatedThermochronTransport(ThermochronModel.Ds1922L);
        await sim.OpenAsync();
        sim.Memory[0x0215] = 0x04; // bit 2 must NOT trigger WFTA
        var driver = new DS1923Driver(sim, sim.DeviceRom);
        var s1 = await driver.ReadStatusAsync();
        Assert.False(s1.IsWaitingForTemperatureAlarm);

        sim.Memory[0x0215] = 0x10; // bit 4 MUST trigger WFTA
        var s2 = await driver.ReadStatusAsync();
        Assert.True(s2.IsWaitingForTemperatureAlarm);
    }
}
