using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.MathUtils;
using FAMEOneWire.Core.Transport;

namespace FAMEOneWire.Core.Devices;

/// <summary>
/// High-level driver for DS1921G / DS1921H / DS1921Z Thermochron iButtons (family 0x21).
/// </summary>
public sealed class DS1921Driver : IThermochronDriver
{
    public IOneWireTransport Transport { get; }
    public RomAddress Rom { get; }
    public ThermochronModel Model { get; }
    public int MaxPageRetries { get; }
    public bool SupportsPasswords => false;
    public bool SampleRateUnitIsMinutes => true;

    public DS1921Driver(IOneWireTransport transport, RomAddress rom, int maxPageRetries = 3)
    {
        Transport = transport;
        Rom = rom;
        Model = ThermochronModelExtensions.FromDS1921Rom(rom);
        MaxPageRetries = maxPageRetries;
    }

    public async Task<byte[]> ReadMemoryPageAsync(int page, CancellationToken ct = default)
    {
        ushort addr = (ushort)(page * 32);
        byte ta1 = (byte)(addr & 0xFF);
        byte ta2 = (byte)((addr >> 8) & 0xFF);

        for (int attempt = 1; attempt <= MaxPageRetries; attempt++)
        {
            try
            {
                await Transport.MatchRomAsync(Rom, ct);
                await Transport.WriteBytesAsync(new byte[] { 0xF0, ta1, ta2 }, ct);
                byte[] data = await Transport.ReadBytesAsync(32, ct);
                if (data.Length != 32)
                    throw OneWireException.ContactLost(page);
                return data;
            }
            catch (Exception ex) when (ex is not OperationCanceledException && attempt < MaxPageRetries)
            {
                await Task.Delay(50, ct);
            }
        }
        throw OneWireException.ContactLost(page);
    }

    public async Task<MissionStatus> ReadStatusAsync(CancellationToken ct = default)
    {
        byte[] regs = await ReadMemoryPageAsync(16, ct);
        int sampleRateMinutes = regs[0x0D];
        int sampleRateSeconds = Math.Max(60, sampleRateMinutes * 60);

        byte ctrl = regs[0x0E];
        bool isOscillatorEnabled = (ctrl & 0x80) == 0;
        bool rolloverEnabled = (ctrl & 0x08) != 0;
        bool tempLowAlarmEnabled = (ctrl & 0x04) != 0;
        bool tempHighAlarmEnabled = (ctrl & 0x02) != 0;

        byte statusReg = regs[0x14];
        bool isMemoryCleared = (statusReg & 0x40) != 0;
        bool isMissionActive = (statusReg & 0x20) != 0;

        int startDelay = regs[0x12] | (regs[0x13] << 8);
        DateTimeOffset? missionStart = DecodeMissionStartBcd(regs.AsSpan(0x15, 5));
        int sampleCount = regs[0x1A] | (regs[0x1B] << 8) | (regs[0x1C] << 16);
        int totalDeviceSamples = regs[0x1D] | (regs[0x1E] << 8) | (regs[0x1F] << 16);

        const int capacitySamples = 2048;
        bool rolloverOccurred = rolloverEnabled && sampleCount > capacitySamples;
        DateTimeOffset? firstSampleTimestamp = missionStart is DateTimeOffset ms
            ? (rolloverOccurred ? ms.AddSeconds((sampleCount - capacitySamples) * (double)sampleRateSeconds) : ms)
            : null;

        return new MissionStatus(
            DeviceModel: Model,
            IsMissionActive: isMissionActive,
            IsWaitingForTemperatureAlarm: false,
            IsOscillatorEnabled: isOscillatorEnabled,
            IsMemoryCleared: isMemoryCleared,
            RolloverEnabled: rolloverEnabled,
            SutaEnabled: false,
            TempLoggingEnabled: true,
            HumidityLoggingEnabled: false,
            TempHighResolution: Model != ThermochronModel.Ds1921G,
            HumidityHighResolution: false,
            SampleRateSeconds: sampleRateSeconds,
            StartDelayMinutes: startDelay,
            MissionStartDate: missionStart,
            FirstSampleTimestamp: firstSampleTimestamp,
            SampleCount: sampleCount,
            TotalDeviceSamples: totalDeviceSamples,
            RolloverOccurred: rolloverOccurred,
            TempAlarmLow: tempLowAlarmEnabled ? Model.DecodeDS1921Temperature(regs[0x0B]) : null,
            TempAlarmHigh: tempHighAlarmEnabled ? Model.DecodeDS1921Temperature(regs[0x0C]) : null,
            HumidityAlarmLow: null,
            HumidityAlarmHigh: null);
    }

    public async Task<(DateTimeOffset Date, bool IsRunning)> ReadClockStateAsync(CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        DateTimeOffset date = DecodeRtcDatetime(page16.AsSpan(0, 7)) ?? DateTimeOffset.Now;
        bool isRunning = (page16[0x0E] & 0x80) == 0;
        return (date, isRunning);
    }

    public Task<DS1923CalibrationData> ReadCalibrationAsync(ThermochronModel model, CancellationToken ct = default) =>
        Task.FromResult(DS1923CalibrationData.Identity);

    public async Task<MissionData> ReadMissionDataAsync(IProgress<double>? progress = null, CancellationToken ct = default)
    {
        MissionStatus status = await ReadStatusAsync(ct);
        const int capacitySamples = 2048;
        if (status.SampleCount == 0)
        {
            progress?.Report(1.0);
            return new MissionData(Rom, status, DS1923CalibrationData.Identity, Array.Empty<MissionSample>());
        }

        bool isRolledOver = status.RolloverEnabled && status.SampleCount > capacitySamples;
        int actualCount = isRolledOver ? capacitySamples : Math.Min(status.SampleCount, capacitySamples);
        int totalPages = Math.Min(64, Math.Max(1, (actualCount + 31) / 32));

        var rawBuffer = new List<byte>(totalPages * 32);
        for (int idx = 0; idx < totalPages; idx++)
        {
            rawBuffer.AddRange(await ReadMemoryPageAsync(128 + idx, ct));
            progress?.Report((double)(idx + 1) / totalPages);
        }

        byte[] slice = rawBuffer.Take(capacitySamples).ToArray();
        byte[] orderedBytes;
        if (isRolledOver)
        {
            int startOffset = status.SampleCount % capacitySamples;
            orderedBytes = (startOffset > 0 && startOffset < slice.Length)
                ? slice[startOffset..].Concat(slice[..startOffset]).ToArray()
                : slice;
        }
        else
        {
            orderedBytes = slice.Take(actualCount).ToArray();
        }

        DateTimeOffset baseDate = status.MissionStartDate ?? DateTimeOffset.Now;
        int firstSampleIndex = isRolledOver ? (status.SampleCount - capacitySamples) : 0;
        int count = Math.Min(actualCount, orderedBytes.Length);
        var samples = new List<MissionSample>(count);
        for (int i = 0; i < count; i++)
        {
            double tempC = Model.DecodeDS1921Temperature(orderedBytes[i]);
            DateTimeOffset ts = baseDate.AddSeconds((firstSampleIndex + i) * (double)status.SampleRateSeconds);
            samples.Add(new MissionSample(firstSampleIndex + i, ts, tempC, tempC, null));
        }
        return new MissionData(Rom, status, DS1923CalibrationData.Identity, samples);
    }

    public async Task<RealTimeReading> ForceConversionAsync(CancellationToken ct = default)
    {
        MissionStatus status = await ReadStatusAsync(ct);
        if (status.IsMissionActive) throw OneWireException.MissionActiveCannotForceConversion();

        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0x44 }, ct);
        await Transport.StrongPullupAsync(1000, ct);

        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        return new RealTimeReading(DateTimeOffset.Now, Model.DecodeDS1921Temperature(page16[0x11]), 0.0);
    }

    public async Task SyncClockAsync(DateTimeOffset date, CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        if ((page16[0x14] & 0x20) != 0)
            throw new OneWireException("Cannot sync the clock while a DS1921 mission is active.");

        static byte ToBcd(int v) => (byte)(((v / 10) << 4) | (v % 10));
        var local = date.LocalDateTime;
        page16[0x00] = ToBcd(local.Second);
        page16[0x01] = ToBcd(local.Minute);
        page16[0x02] = ToBcd(local.Hour);
        page16[0x03] = ToBcd((int)local.DayOfWeek + 1);
        page16[0x04] = ToBcd(local.Day);
        page16[0x05] = (byte)(ToBcd(local.Month) | (local.Year >= 2100 ? 0x80 : 0x00));
        page16[0x06] = ToBcd(local.Year % 100);
        page16[0x0E] &= 0x7F; // EOSC = 0 (running)
        await WriteRegisterPageAsync(page16, ct);
    }

    public async Task HaltClockAsync(CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        if ((page16[0x14] & 0x20) != 0)
            throw new OneWireException("Stop the active mission before halting the clock.");
        page16[0x0E] |= 0x80; // EOSC = 1 (halted)
        await WriteRegisterPageAsync(page16, ct);
    }

    public async Task StopMissionAsync(CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        page16[0x0D] = 0x00;
        page16[0x0E] |= 0x10;
        await WriteRegisterPageAsync(page16, ct);
    }

    public async Task ClearMemoryAsync(CancellationToken ct = default)
    {
        await StopMissionAsync(ct);
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        page16[0x0E] |= 0x40;
        await WriteRegisterPageAsync(page16, ct);

        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0x3C }, ct);
        await Transport.StrongPullupAsync(25, ct);
    }

    public async Task StartMissionAsync(MissionConfig config, CancellationToken ct = default)
    {
        int rateMinutes = Math.Clamp((int)Math.Round(config.SampleRateSeconds / 60.0), 1, 255);
        await StopMissionAsync(ct);
        await ClearMemoryAsync(ct);
        await SyncClockAsync(DateTimeOffset.Now, ct);

        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        page16[0x0B] = Model.EncodeDS1921Temperature(config.TempLowAlarmC);
        page16[0x0C] = Model.EncodeDS1921Temperature(config.TempHighAlarmC);
        page16[0x12] = (byte)(config.StartDelayMinutes & 0xFF);
        page16[0x13] = (byte)((config.StartDelayMinutes >> 8) & 0xFF);

        byte ctrl = 0x00;
        if (config.EnableRollover) ctrl |= 0x08;
        if (config.EnableTempAlarms) ctrl |= 0x06;
        page16[0x0E] = ctrl;
        page16[0x0D] = (byte)rateMinutes;

        await WriteRegisterPageAsync(page16, ct);

        byte[] verify = await ReadMemoryPageAsync(16, ct);
        if (verify[0x0D] != (byte)rateMinutes || (verify[0x0E] & 0x80) != 0)
            throw new OneWireException("The DS1921 did not accept the mission configuration.");
    }

    private async Task WriteRegisterPageAsync(byte[] bytes, CancellationToken ct)
    {
        const byte ta1 = 0x00;
        const byte ta2 = 0x02;
        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0x0F, ta1, ta2 }.Concat(bytes.Take(32)).ToArray(), ct);

        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0xAA }, ct);
        byte[] verify = await Transport.ReadBytesAsync(35, ct);
        byte es = verify.Length >= 3 ? verify[2] : (byte)0x1F;

        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0x55, ta1, ta2, es }, ct);
        await Transport.StrongPullupAsync(50, ct);
    }

    private static DateTimeOffset? DecodeRtcDatetime(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length < 7) return null;
        static int FromBcd(byte b) => (b >> 4) * 10 + (b & 0x0F);
        try
        {
            int sec = FromBcd((byte)(bytes[0] & 0x7F));
            int min = FromBcd((byte)(bytes[1] & 0x7F));
            byte hrByte = bytes[2];
            int hr = (hrByte & 0x40) != 0
                ? (((FromBcd((byte)(hrByte & 0x1F)) % 12) + ((hrByte & 0x20) != 0 ? 12 : 0)))
                : FromBcd((byte)(hrByte & 0x3F));
            int day = FromBcd((byte)(bytes[4] & 0x3F));
            int month = FromBcd((byte)(bytes[5] & 0x1F));
            int year = ((bytes[5] & 0x80) != 0 ? 2100 : 2000) + FromBcd(bytes[6]);
            return new DateTimeOffset(new DateTime(year, month, day, hr, min, sec, DateTimeKind.Local));
        }
        catch { return null; }
    }

    private static DateTimeOffset? DecodeMissionStartBcd(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length < 5 || bytes.ToArray().All(b => b == 0)) return null;
        static int FromBcd(byte b) => (b >> 4) * 10 + (b & 0x0F);
        try
        {
            int min = FromBcd((byte)(bytes[0] & 0x7F));
            byte hrByte = bytes[1];
            int hr = (hrByte & 0x40) != 0
                ? (((FromBcd((byte)(hrByte & 0x1F)) % 12) + ((hrByte & 0x20) != 0 ? 12 : 0)))
                : FromBcd((byte)(hrByte & 0x3F));
            int day = FromBcd((byte)(bytes[2] & 0x3F));
            int month = FromBcd((byte)(bytes[3] & 0x1F));
            int year = ((bytes[3] & 0x80) != 0 ? 2100 : 2000) + FromBcd(bytes[4]);
            return new DateTimeOffset(new DateTime(year, month, day, hr, min, 0, DateTimeKind.Local));
        }
        catch { return null; }
    }
}
