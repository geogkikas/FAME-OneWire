using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.MathUtils;
using FAMEOneWire.Core.Transport;

namespace FAMEOneWire.Core.Devices;

/// <summary>
/// High-level driver for the DS1925 / DS1925L High-Capacity Thermochron iButton (family 0x53, 122 KB).
/// Uses XPC (0x66) command framing, 24-bit addressing, and 32-bit Epoch-seconds RTC.
/// </summary>
public sealed class DS1925Driver : IThermochronDriver
{
    public IOneWireTransport Transport { get; }
    public RomAddress Rom { get; }
    public int MaxPageRetries { get; }
    public PasswordConfig Passwords { get; }
    public bool SupportsPasswords => true;
    public bool SampleRateUnitIsMinutes => false;

    public DS1925Driver(
        IOneWireTransport transport,
        RomAddress rom,
        int maxPageRetries = 5,
        PasswordConfig? passwords = null)
    {
        Transport = transport;
        Rom = rom;
        MaxPageRetries = maxPageRetries;
        Passwords = passwords ?? PasswordConfig.Default;
    }

    public static double DecodeTemperature(byte lowByte, byte highByte, bool highResolution)
    {
        if (highResolution)
        {
            short signedRaw = unchecked((short)((highByte << 8) | lowByte));
            return signedRaw * 0.0625;
        }
        return highByte * 0.5 - 40.0;
    }

    public static byte EncodeAlarmThreshold(double celsius) =>
        (byte)Math.Clamp((int)Math.Round((celsius + 40.0) * 2.0), 0, 255);

    public static DateTimeOffset? DecodeEpochDate(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length < 4) return null;
        uint seconds = (uint)(bytes[0] | (bytes[1] << 8) | (bytes[2] << 16) | (bytes[3] << 24));
        return seconds > 0 ? DateTimeOffset.FromUnixTimeSeconds(seconds) : null;
    }

    public static byte[] EncodeEpochDate(DateTimeOffset date)
    {
        uint seconds = (uint)Math.Max(0L, date.ToUnixTimeSeconds());
        return new[]
        {
            (byte)(seconds & 0xFF),
            (byte)((seconds >> 8) & 0xFF),
            (byte)((seconds >> 16) & 0xFF),
            (byte)((seconds >> 24) & 0xFF)
        };
    }

    public async Task<byte[]> ReadMemoryPageAsync(int page, CancellationToken ct = default)
    {
        uint addr = (uint)(page * 32);
        byte ta1 = (byte)(addr & 0xFF);
        byte ta2 = (byte)((addr >> 8) & 0xFF);
        byte ta3 = (byte)((addr >> 16) & 0xFF);
        byte[] readPw = Passwords.EffectiveReadOnlyBytes;

        int[] retryBackoffsMs = { 150, 250, 350, 500 };
        bool isSim = Transport is SimulatedThermochronTransport;

        for (int attempt = 1; attempt <= MaxPageRetries; attempt++)
        {
            try
            {
                await Transport.MatchRomAsync(Rom, ct);
                byte[] packet = new byte[] { 0x66, 0x0C, 0x44, ta1, ta2, ta3 }.Concat(readPw).Concat(new byte[] { 0xFF }).ToArray();
                await Transport.WriteBytesAsync(packet, ct);
                await Transport.StrongPullupAsync(2, ct);
                byte[] response = await Transport.ReadBytesAsync(34, ct);
                if (response.Length != 34)
                    throw OneWireException.ContactLost(page);

                byte[] data = response[..32];
                byte[] crcBytes = response[32..34];
                byte[] crcInput = new byte[] { 0x44, ta1, ta2, ta3 }.Concat(data).ToArray();
                if (!OneWireCrc.VerifyInvertedCrc16(crcInput, crcBytes))
                    throw new OneWireException($"CRC mismatch on page {page} (attempt {attempt}).");

                return data;
            }
            catch (Exception ex) when (ex is not OperationCanceledException && attempt < MaxPageRetries)
            {
                if (!isSim)
                {
                    int delayMs = retryBackoffsMs[Math.Min(attempt - 1, retryBackoffsMs.Length - 1)];
                    await Task.Delay(delayMs, ct);
                }
            }
        }
        throw OneWireException.ContactLost(page);
    }

    public async Task<MissionStatus> ReadStatusAsync(CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        byte[] page17 = await ReadMemoryPageAsync(17, ct);
        byte[] regs = page16.Concat(page17).ToArray();

        int rawRate = regs[0x06] | ((regs[0x07] & 0x3F) << 8);
        byte tempAlarmCtrl = regs[0x10];
        byte ctrl1 = regs[0x12];
        byte missionCtrl = regs[0x13];
        byte statusReg = regs[0x15];
        bool ehss = (ctrl1 & 0x02) != 0;
        int sampleRateSeconds = Math.Max(1, ehss ? rawRate : rawRate * 60);

        bool tempLoggingEnabled = (missionCtrl & 0x01) != 0;
        bool tempHighRes = (missionCtrl & 0x04) != 0;
        bool rolloverEnabled = (missionCtrl & 0x10) != 0;

        int startDelay = regs[0x16] | (regs[0x17] << 8) | (regs[0x18] << 16);
        DateTimeOffset? missionStart = DecodeEpochDate(regs.AsSpan(0x19, 4));
        int sampleCount = regs[0x20] | (regs[0x21] << 8) | (regs[0x22] << 16);
        int totalDeviceSamples = regs[0x23] | (regs[0x24] << 8) | (regs[0x25] << 16);

        int capacitySamples = new DataLogLayout(tempLoggingEnabled, false, tempHighRes, false, ThermochronModel.Ds1925.DataLogCapacityBytes()).CapacitySamples;
        bool rolloverOccurred = rolloverEnabled && capacitySamples > 0 && sampleCount > capacitySamples;
        DateTimeOffset? firstSampleTimestamp = missionStart is DateTimeOffset ms
            ? (rolloverOccurred ? ms.AddSeconds((sampleCount - capacitySamples) * (double)sampleRateSeconds) : ms)
            : null;

        return new MissionStatus(
            DeviceModel: ThermochronModel.Ds1925,
            IsMissionActive: (statusReg & 0x02) != 0,
            IsWaitingForTemperatureAlarm: (statusReg & 0x10) != 0,
            IsOscillatorEnabled: (ctrl1 & 0x01) != 0,
            IsMemoryCleared: (statusReg & 0x08) != 0,
            RolloverEnabled: rolloverEnabled,
            SutaEnabled: (missionCtrl & 0x20) != 0,
            TempLoggingEnabled: tempLoggingEnabled,
            HumidityLoggingEnabled: false,
            TempHighResolution: tempHighRes,
            HumidityHighResolution: false,
            SampleRateSeconds: sampleRateSeconds,
            StartDelayMinutes: startDelay,
            MissionStartDate: missionStart,
            FirstSampleTimestamp: firstSampleTimestamp,
            SampleCount: sampleCount,
            TotalDeviceSamples: totalDeviceSamples,
            RolloverOccurred: rolloverOccurred,
            TempAlarmLow: (tempAlarmCtrl & 0x01) != 0 ? DecodeTemperature(0, regs[0x08], false) : null,
            TempAlarmHigh: (tempAlarmCtrl & 0x02) != 0 ? DecodeTemperature(0, regs[0x09], false) : null,
            HumidityAlarmLow: null,
            HumidityAlarmHigh: null);
    }

    public async Task<(DateTimeOffset Date, bool IsRunning)> ReadClockStateAsync(CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        DateTimeOffset date = DecodeEpochDate(page16.AsSpan(0, 4)) ?? DateTimeOffset.Now;
        bool isRunning = (page16[0x12] & 0x01) != 0;
        return (date, isRunning);
    }

    public Task<DS1923CalibrationData> ReadCalibrationAsync(ThermochronModel model, CancellationToken ct = default) =>
        Task.FromResult(DS1923CalibrationData.Identity);

    public async Task<MissionData> ReadMissionDataAsync(IProgress<double>? progress = null, CancellationToken ct = default)
    {
        MissionStatus status = await ReadStatusAsync(ct);
        var layout = new DataLogLayout(status.TempLoggingEnabled, false, status.TempHighResolution, false, ThermochronModel.Ds1925.DataLogCapacityBytes());
        int bps = layout.TempBytesPerSample;
        int capacitySamples = layout.CapacitySamples;

        if (bps == 0 || status.SampleCount == 0)
        {
            progress?.Report(1.0);
            return new MissionData(Rom, status, DS1923CalibrationData.Identity, Array.Empty<MissionSample>());
        }

        bool isRolledOver = status.RolloverEnabled && status.SampleCount > capacitySamples;
        int actualCount = isRolledOver ? capacitySamples : Math.Min(status.SampleCount, capacitySamples);
        int totalPages = Math.Min(layout.TempPartitionBytes / 32, Math.Max(1, (actualCount * bps + 31) / 32));

        var tempBuffer = new List<byte>(totalPages * 32);
        for (int idx = 0; idx < totalPages; idx++)
        {
            tempBuffer.AddRange(await ReadMemoryPageAsync(layout.TempStartPage + idx, ct));
            progress?.Report((double)(idx + 1) / totalPages);
        }

        byte[] capped = tempBuffer.Take(capacitySamples * bps).ToArray();
        byte[] orderedTemp = capped;
        if (isRolledOver && capped.Length > 0)
        {
            int startOffset = (status.SampleCount % capacitySamples) * bps;
            if (startOffset > 0 && startOffset < capped.Length)
                orderedTemp = capped[startOffset..].Concat(capped[..startOffset]).ToArray();
        }

        DateTimeOffset baseDate = status.MissionStartDate ?? DateTimeOffset.Now;
        int firstSampleIndex = isRolledOver ? (status.SampleCount - capacitySamples) : 0;

        var samples = new List<MissionSample>(actualCount);
        for (int i = 0; i < actualCount; i++)
        {
            int tOff = i * bps;
            double? tempC = null;
            if (status.TempHighResolution && tOff + 1 < orderedTemp.Length)
                tempC = DecodeTemperature(orderedTemp[tOff + 1], orderedTemp[tOff], true);
            else if (!status.TempHighResolution && tOff < orderedTemp.Length)
                tempC = DecodeTemperature(0, orderedTemp[tOff], false);

            DateTimeOffset ts = baseDate.AddSeconds((firstSampleIndex + i) * (double)status.SampleRateSeconds);
            samples.Add(new MissionSample(firstSampleIndex + i, ts, tempC, tempC, null));
        }

        return new MissionData(Rom, status, DS1923CalibrationData.Identity, samples);
    }

    public async Task<RealTimeReading> ForceConversionAsync(CancellationToken ct = default)
    {
        MissionStatus status = await ReadStatusAsync(ct);
        if (status.IsMissionActive) throw OneWireException.MissionActiveCannotForceConversion();
        if (!status.IsOscillatorEnabled) throw new OneWireException("The DS1925 clock is halted. Use Sync Clock first.");

        await SendXpcControlAsync(0x55, 750, ct);
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        return new RealTimeReading(DateTimeOffset.Now, DecodeTemperature(page16[0x0C], page16[0x0D], true), 0.0);
    }

    public async Task SyncClockAsync(DateTimeOffset date, CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        if ((page16[0x15] & 0x02) != 0)
            throw new OneWireException("Cannot sync the clock while a DS1925 mission is active.");
        byte[] epoch = EncodeEpochDate(date);
        Array.Copy(epoch, 0, page16, 0, 4);
        page16[0x12] |= 0x01;
        await WriteRegisterPageAsync(16, page16, ct);
    }

    public async Task HaltClockAsync(CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        if ((page16[0x15] & 0x02) != 0)
            throw new OneWireException("Stop the active mission before halting the clock.");
        page16[0x12] &= 0xFE;
        await WriteRegisterPageAsync(16, page16, ct);
    }

    public async Task StopMissionAsync(CancellationToken ct = default)
    {
        bool isSim = Transport is SimulatedThermochronTransport;
        for (int attempt = 1; attempt <= 4; attempt++)
        {
            await SendXpcControlAsync(0x33, 50, ct);
            try
            {
                byte[] page16 = await ReadMemoryPageAsync(16, ct);
                if ((page16[0x15] & 0x02) == 0)
                    return;
            }
            catch (Exception ex) when (ex is not OperationCanceledException) { }

            if (attempt < 4 && !isSim)
                await Task.Delay(500, ct);
        }
        throw new OneWireException("Failed to stop active DS1925 mission (MIP bit remained set after 4 attempts).");
    }

    public async Task ClearMemoryAsync(CancellationToken ct = default)
    {
        await StopMissionAsync(ct);
        await SendXpcControlAsync(0x3C, 50, ct);
    }

    public async Task StartMissionAsync(MissionConfig config, CancellationToken ct = default)
    {
        int rateSec = config.EffectiveSampleRateSeconds;
        await ClearMemoryAsync(ct);
        if (config.SynchronizeClock)
            await SyncClockAsync(DateTimeOffset.Now, ct);

        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        bool useSeconds = (rateSec % 60 != 0) || (rateSec < 60);
        int encodedRate = useSeconds ? rateSec : (rateSec / 60);
        page16[0x06] = (byte)(encodedRate & 0xFF);
        page16[0x07] = (byte)((encodedRate >> 8) & 0x3F);
        page16[0x08] = EncodeAlarmThreshold(config.TempLowAlarmC);
        page16[0x09] = EncodeAlarmThreshold(config.TempHighAlarmC);
        page16[0x10] = config.EnableTempAlarms ? (byte)0x03 : (byte)0x00;
        page16[0x11] = 0x00;
        page16[0x12] |= 0x01;
        if (useSeconds) page16[0x12] |= 0x02;
        else page16[0x12] &= 0xFD;

        byte missionCtrl = 0x01;
        if (config.TemperatureResolution == SensorResolution.High11Or12Bit) missionCtrl |= 0x04;
        if (config.EnableRollover) missionCtrl |= 0x10;
        if (config.EnableSuta) missionCtrl |= 0x20;
        page16[0x13] = missionCtrl;

        page16[0x16] = (byte)(config.StartDelayMinutes & 0xFF);
        page16[0x17] = (byte)((config.StartDelayMinutes >> 8) & 0xFF);
        page16[0x18] = (byte)((config.StartDelayMinutes >> 16) & 0xFF);

        await WriteRegisterPageAsync(16, page16, ct);
        byte[] check = await ReadMemoryPageAsync(16, ct);
        if ((check[0x12] & 0x01) == 0 || (check[0x13] & 0x35) != (missionCtrl & 0x35))
            throw new OneWireException("The DS1925 did not accept the mission configuration.");

        await SendXpcControlAsync(0xCC, 50, ct);
    }

    private async Task WriteRegisterPageAsync(int page, byte[] bytes, CancellationToken ct)
    {
        ushort addr = (ushort)(page * 32);
        byte ta1 = (byte)(addr & 0xFF);
        byte ta2 = (byte)((addr >> 8) & 0xFF);
        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0x0F, ta1, ta2 }.Concat(bytes.Take(32)).ToArray(), ct);

        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0xAA }, ct);
        byte[] verify = await Transport.ReadBytesAsync(35, ct);
        byte es = verify.Length >= 3 ? verify[2] : (byte)0x1F;

        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0x66, 0x0C, 0x99, ta1, ta2, es }.Concat(Passwords.EffectiveFullAccessBytes).Concat(new byte[] { 0xFF }).ToArray(), ct);
        await Transport.StrongPullupAsync(50, ct);
    }

    private async Task SendXpcControlAsync(byte subcommand, int pullupMs, CancellationToken ct)
    {
        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0x66, 0x09, subcommand }.Concat(Passwords.EffectiveFullAccessBytes).Concat(new byte[] { 0xFF }).ToArray(), ct);
        await Transport.StrongPullupAsync(pullupMs, ct);
    }
}
