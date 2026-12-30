using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.MathUtils;
using FAMEOneWire.Core.Transport;

namespace FAMEOneWire.Core.Devices;

/// <summary>
/// High-level driver for Family 0x41 loggers: DS1923, DS1922L, DS1922T, DS1922E.
/// </summary>
public sealed class DS1923Driver : IThermochronDriver
{
    public IOneWireTransport Transport { get; }
    public RomAddress Rom { get; }
    public int MaxPageRetries { get; }
    public PasswordConfig Passwords { get; }
    public bool SupportsPasswords => true;
    public bool SampleRateUnitIsMinutes => false;

    public DS1923Driver(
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

    public async Task<byte[]> ReadMemoryPageAsync(int page, CancellationToken ct = default)
    {
        ushort addr = (ushort)(page * 32);
        byte ta1 = (byte)(addr & 0xFF);
        byte ta2 = (byte)((addr >> 8) & 0xFF);
        byte[] readPw = Passwords.EffectiveReadOnlyBytes;

        int[] retryBackoffsMs = { 150, 250, 350, 500 };
        bool isSim = Transport is SimulatedThermochronTransport;

        for (int attempt = 1; attempt <= MaxPageRetries; attempt++)
        {
            try
            {
                await Transport.MatchRomAsync(Rom, ct);
                byte[] header = new byte[] { 0x69, ta1, ta2 }.Concat(readPw).ToArray();
                await Transport.WriteBytesAsync(header, ct);
                byte[] response = await Transport.ReadBytesAsync(34, ct);
                if (response.Length != 34)
                    throw OneWireException.ContactLost(page);

                byte[] data = response[..32];
                byte[] crcBytes = response[32..34];
                byte[] crcInput = new byte[] { 0x69, ta1, ta2 }.Concat(data).ToArray();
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
        byte rhAlarmCtrl = regs[0x11];
        byte ctrl1 = regs[0x12];
        byte missionCtrl = regs[0x13];
        byte statusReg = regs[0x15];
        bool ehss = (ctrl1 & 0x02) != 0;
        int sampleRateSeconds = Math.Max(1, ehss ? rawRate : rawRate * 60);

        ThermochronModel model = ThermochronModelExtensions.FromDeviceConfigByte(regs[0x26]);
        bool tempLoggingEnabled = (missionCtrl & 0x01) != 0;
        bool humidityLoggingEnabled = model.SupportsHumidity() && (missionCtrl & 0x02) != 0;
        bool tempHighRes = (missionCtrl & 0x04) != 0;
        bool humidityHighRes = (missionCtrl & 0x08) != 0;
        bool rolloverEnabled = (missionCtrl & 0x10) != 0;

        int startDelay = regs[0x16] | (regs[0x17] << 8) | (regs[0x18] << 16);
        DateTimeOffset? missionStart = DecodeBcdDate(regs.AsSpan(0x19, 6));
        int sampleCount = regs[0x20] | (regs[0x21] << 8) | (regs[0x22] << 16);
        int totalDeviceSamples = regs[0x23] | (regs[0x24] << 8) | (regs[0x25] << 16);

        int capacitySamples = new DataLogLayout(tempLoggingEnabled, humidityLoggingEnabled, tempHighRes, humidityHighRes).CapacitySamples;
        bool rolloverOccurred = rolloverEnabled && capacitySamples > 0 && sampleCount > capacitySamples;
        DateTimeOffset? firstSampleTimestamp = missionStart is DateTimeOffset ms
            ? (rolloverOccurred ? ms.AddSeconds((sampleCount - capacitySamples) * (double)sampleRateSeconds) : ms)
            : null;

        double? tempLowAlarm = (tempAlarmCtrl & 0x01) != 0
            ? DS1923Calibration.RawTemperatureCelsius(0, regs[0x08], false, model.TempOffsetC())
            : null;
        double? tempHighAlarm = (tempAlarmCtrl & 0x02) != 0
            ? DS1923Calibration.RawTemperatureCelsius(0, regs[0x09], false, model.TempOffsetC())
            : null;
        double? rhLowAlarm = (model.SupportsHumidity() && (rhAlarmCtrl & 0x01) != 0)
            ? DS1923Calibration.RawHumidityPercent(0, regs[0x0A], false)
            : null;
        double? rhHighAlarm = (model.SupportsHumidity() && (rhAlarmCtrl & 0x02) != 0)
            ? DS1923Calibration.RawHumidityPercent(0, regs[0x0B], false)
            : null;

        return new MissionStatus(
            DeviceModel: model,
            IsMissionActive: (statusReg & 0x02) != 0,
            IsWaitingForTemperatureAlarm: (statusReg & 0x10) != 0,
            IsOscillatorEnabled: (ctrl1 & 0x01) != 0,
            IsMemoryCleared: (statusReg & 0x08) != 0,
            RolloverEnabled: rolloverEnabled,
            SutaEnabled: (missionCtrl & 0x20) != 0,
            TempLoggingEnabled: tempLoggingEnabled,
            HumidityLoggingEnabled: humidityLoggingEnabled,
            TempHighResolution: tempHighRes,
            HumidityHighResolution: humidityHighRes,
            SampleRateSeconds: sampleRateSeconds,
            StartDelayMinutes: startDelay,
            MissionStartDate: missionStart,
            FirstSampleTimestamp: firstSampleTimestamp,
            SampleCount: sampleCount,
            TotalDeviceSamples: totalDeviceSamples,
            RolloverOccurred: rolloverOccurred,
            TempAlarmLow: tempLowAlarm,
            TempAlarmHigh: tempHighAlarm,
            HumidityAlarmLow: rhLowAlarm,
            HumidityAlarmHigh: rhHighAlarm);
    }

    public async Task<(DateTimeOffset Date, bool IsRunning)> ReadClockStateAsync(CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        DateTimeOffset date = DecodeBcdDate(page16.AsSpan(0, 6)) ?? DateTimeOffset.Now;
        bool isRunning = (page16[0x12] & 0x01) != 0;
        return (date, isRunning);
    }

    public async Task<DS1923CalibrationData> ReadCalibrationAsync(ThermochronModel model, CancellationToken ct = default)
    {
        byte[] page18 = await ReadMemoryPageAsync(18, ct);
        return DS1923CalibrationData.FromPage18(page18, model.TempOffsetC(), model.TempTr1());
    }

    public async Task<MissionData> ReadMissionDataAsync(IProgress<double>? progress = null, CancellationToken ct = default)
    {
        MissionStatus status = await ReadStatusAsync(ct);
        DS1923CalibrationData calibration = await ReadCalibrationAsync(status.DeviceModel, ct);
        var layout = new DataLogLayout(
            status.TempLoggingEnabled, status.HumidityLoggingEnabled,
            status.TempHighResolution, status.HumidityHighResolution);

        if ((layout.TempBytesPerSample + layout.RhBytesPerSample) == 0 || status.SampleCount == 0)
        {
            progress?.Report(1.0);
            return new MissionData(Rom, status, calibration, Array.Empty<MissionSample>());
        }

        int totalTempPages = status.TempLoggingEnabled
            ? Math.Min(layout.TempPartitionBytes / 32, Math.Max(1, (status.SampleCount * layout.TempBytesPerSample + 31) / 32))
            : 0;
        int totalRhPages = status.HumidityLoggingEnabled
            ? Math.Min(layout.RhPartitionBytes / 32, Math.Max(1, (status.SampleCount * layout.RhBytesPerSample + 31) / 32))
            : 0;
        int totalPagesToRead = Math.Max(1, totalTempPages + totalRhPages);
        int pagesRead = 0;

        var tempBuffer = new List<byte>(totalTempPages * 32);
        for (int idx = 0; idx < totalTempPages; idx++)
        {
            tempBuffer.AddRange(await ReadMemoryPageAsync(layout.TempStartPage + idx, ct));
            pagesRead++;
            progress?.Report((double)pagesRead / totalPagesToRead);
        }

        var rhBuffer = new List<byte>(totalRhPages * 32);
        for (int idx = 0; idx < totalRhPages; idx++)
        {
            rhBuffer.AddRange(await ReadMemoryPageAsync(layout.RhStartPage + idx, ct));
            pagesRead++;
            progress?.Report((double)pagesRead / totalPagesToRead);
        }

        int capacitySamples = layout.CapacitySamples;
        bool isRolledOver = status.RolloverEnabled && status.SampleCount > capacitySamples;
        int actualCount = isRolledOver ? capacitySamples : Math.Min(status.SampleCount, capacitySamples);
        DateTimeOffset baseDate = status.MissionStartDate ?? DateTimeOffset.Now;
        int firstSampleIndex = isRolledOver ? (status.SampleCount - capacitySamples) : 0;

        byte[] Reorder(List<byte> buf, int bps)
        {
            byte[] arr = buf.ToArray();
            if (!isRolledOver || arr.Length == 0) return arr;
            int offset = (status.SampleCount % capacitySamples) * bps;
            if (offset <= 0 || offset >= arr.Length) return arr;
            return arr[offset..].Concat(arr[..offset]).ToArray();
        }

        byte[] orderedTemp = Reorder(tempBuffer, layout.TempBytesPerSample);
        byte[] orderedRh = Reorder(rhBuffer, layout.RhBytesPerSample);

        var samples = new List<MissionSample>(actualCount);
        for (int i = 0; i < actualCount; i++)
        {
            double? rawTemp = null, calTemp = null, rawRh = null;
            if (status.TempLoggingEnabled)
            {
                int tOff = i * layout.TempBytesPerSample;
                if (status.TempHighResolution && tOff + 1 < orderedTemp.Length)
                {
                    double t = DS1923Calibration.RawTemperatureCelsius(orderedTemp[tOff + 1], orderedTemp[tOff], true, status.DeviceModel.TempOffsetC());
                    rawTemp = t;
                    calTemp = calibration.CorrectTemperature(t);
                }
                else if (!status.TempHighResolution && tOff < orderedTemp.Length)
                {
                    double t = DS1923Calibration.RawTemperatureCelsius(0, orderedTemp[tOff], false, status.DeviceModel.TempOffsetC());
                    rawTemp = t;
                    calTemp = calibration.CorrectTemperature(t);
                }
            }

            if (status.HumidityLoggingEnabled)
            {
                int hOff = i * layout.RhBytesPerSample;
                if (status.HumidityHighResolution && hOff + 1 < orderedRh.Length)
                    rawRh = DS1923Calibration.RawHumidityPercent(orderedRh[hOff + 1], orderedRh[hOff], true);
                else if (!status.HumidityHighResolution && hOff < orderedRh.Length)
                    rawRh = DS1923Calibration.RawHumidityPercent(0, orderedRh[hOff], false);
            }

            DateTimeOffset ts = baseDate.AddSeconds((firstSampleIndex + i) * (double)status.SampleRateSeconds);
            samples.Add(new MissionSample(firstSampleIndex + i, ts, rawTemp, calTemp, rawRh));
        }

        return new MissionData(Rom, status, calibration, samples);
    }

    public async Task<RealTimeReading> ForceConversionAsync(CancellationToken ct = default)
    {
        MissionStatus status = await ReadStatusAsync(ct);
        if (status.IsMissionActive) throw OneWireException.MissionActiveCannotForceConversion();
        if (!status.IsOscillatorEnabled)
            throw new OneWireException("The iButton clock is halted. Use Sync Clock first.");

        DS1923CalibrationData calibration = await ReadCalibrationAsync(status.DeviceModel, ct);
        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0x55, 0xFF }, ct);
        await Transport.StrongPullupAsync(750, ct);

        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        double rawT = DS1923Calibration.RawTemperatureCelsius(page16[0x0C], page16[0x0D], true, status.DeviceModel.TempOffsetC());
        double calT = calibration.CorrectTemperature(rawT);
        double calRh = status.DeviceModel.SupportsHumidity()
            ? calibration.CorrectHumidity(DS1923Calibration.RawHumidityPercent(page16[0x0E], page16[0x0F], true))
            : 0.0;

        return new RealTimeReading(DateTimeOffset.Now, calT, calRh);
    }

    public async Task SyncClockAsync(DateTimeOffset date, CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        if ((page16[0x15] & 0x02) != 0)
            throw new OneWireException("Cannot sync the clock while a mission is active. Stop the mission first.");

        static byte ToBcd(int v) => (byte)(((v / 10) << 4) | (v % 10));
        var local = date.LocalDateTime;
        page16[0x00] = ToBcd(local.Second);
        page16[0x01] = ToBcd(local.Minute);
        page16[0x02] = ToBcd(local.Hour);
        page16[0x03] = ToBcd(local.Day);
        page16[0x04] = (byte)(ToBcd(local.Month) | (local.Year >= 2100 ? 0x80 : 0x00));
        page16[0x05] = ToBcd(local.Year % 100);
        page16[0x12] |= 0x01;
        await WriteRegisterPageAsync(16, page16, ct);

        var (_, isRunning) = await ReadClockStateAsync(ct);
        if (!isRunning)
            throw new OneWireException("The iButton did not accept the clock synchronization (oscillator is still halted). Re-seat the iButton and try again.");
    }

    public async Task HaltClockAsync(CancellationToken ct = default)
    {
        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        if ((page16[0x15] & 0x02) != 0)
            throw new OneWireException("Stop the active mission before halting the clock.");
        page16[0x12] &= 0xFE;
        await WriteRegisterPageAsync(16, page16, ct);

        var (_, isRunning) = await ReadClockStateAsync(ct);
        if (isRunning)
            throw new OneWireException("The iButton did not halt the oscillator. Re-seat the iButton and try again.");
    }

    public async Task StopMissionAsync(CancellationToken ct = default)
    {
        bool isSim = Transport is SimulatedThermochronTransport;
        for (int attempt = 1; attempt <= 4; attempt++)
        {
            await Transport.MatchRomAsync(Rom, ct);
            await Transport.WriteBytesAsync(new byte[] { 0x33 }.Concat(Passwords.EffectiveFullAccessBytes).Concat(new byte[] { 0xFF }).ToArray(), ct);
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
        throw new OneWireException("Failed to stop active mission (MIP bit remained set after 4 attempts). Re-seat the iButton and try again.");
    }

    public async Task ClearMemoryAsync(CancellationToken ct = default)
    {
        await StopMissionAsync(ct);
        for (int attempt = 1; attempt <= 2; attempt++)
        {
            await Transport.MatchRomAsync(Rom, ct);
            await Transport.WriteBytesAsync(new byte[] { 0x96 }.Concat(Passwords.EffectiveFullAccessBytes).Concat(new byte[] { 0xFF }).ToArray(), ct);
            await Transport.StrongPullupAsync(100, ct);

            MissionStatus verify = await ReadStatusAsync(ct);
            if (verify.IsMemoryCleared)
                return;
        }
        throw new OneWireException("Failed to clear iButton datalog memory (0x96). Re-seat the iButton and try again.");
    }

    public async Task StartMissionAsync(MissionConfig config, CancellationToken ct = default)
    {
        MissionStatus currentStatus = await ReadStatusAsync(ct);
        ThermochronModel model = currentStatus.DeviceModel;
        bool enableHumidity = model.SupportsHumidity() && config.EnableHumidity;
        if (!config.EnableTemperature && !enableHumidity)
            throw new OneWireException("At least one channel must be enabled.");

        int rateSec = config.EffectiveSampleRateSeconds;
        await ClearMemoryAsync(ct);
        if (config.SynchronizeClock)
            await SyncClockAsync(DateTimeOffset.Now, ct);

        byte[] page16 = await ReadMemoryPageAsync(16, ct);
        bool useSeconds = (rateSec % 60 != 0) || (rateSec < 60);
        int encodedRate = useSeconds ? rateSec : (rateSec / 60);
        page16[0x06] = (byte)(encodedRate & 0xFF);
        page16[0x07] = (byte)((encodedRate >> 8) & 0x3F);
        page16[0x08] = (byte)Math.Clamp((int)Math.Round((config.TempLowAlarmC + model.TempOffsetC()) * 2.0), 0, 255);
        page16[0x09] = (byte)Math.Clamp((int)Math.Round((config.TempHighAlarmC + model.TempOffsetC()) * 2.0), 0, 255);
        page16[0x0A] = (byte)Math.Clamp((int)Math.Round(((config.HumidityLowAlarmRh * 0.0307 + 0.958) / 5.02) * 256.0), 0, 255);
        page16[0x0B] = (byte)Math.Clamp((int)Math.Round(((config.HumidityHighAlarmRh * 0.0307 + 0.958) / 5.02) * 256.0), 0, 255);
        page16[0x10] = (config.EnableTemperature && config.EnableTempAlarms) ? (byte)0x03 : (byte)0x00;
        page16[0x11] = (enableHumidity && config.EnableHumidityAlarms) ? (byte)0x03 : (byte)0x00;
        page16[0x12] |= 0x01;
        if (useSeconds) page16[0x12] |= 0x02;
        else page16[0x12] &= 0xFD;

        byte missionCtrl = 0;
        if (config.EnableTemperature) missionCtrl |= 0x01;
        if (enableHumidity) missionCtrl |= 0x02;
        if (config.TemperatureResolution == SensorResolution.High11Or12Bit) missionCtrl |= 0x04;
        if (enableHumidity && config.HumidityResolution == SensorResolution.High11Or12Bit) missionCtrl |= 0x08;
        if (config.EnableRollover) missionCtrl |= 0x10;
        if (config.EnableSuta) missionCtrl |= 0x20;
        page16[0x13] = missionCtrl;

        page16[0x16] = (byte)(config.StartDelayMinutes & 0xFF);
        page16[0x17] = (byte)((config.StartDelayMinutes >> 8) & 0xFF);
        page16[0x18] = (byte)((config.StartDelayMinutes >> 16) & 0xFF);

        await WriteRegisterPageAsync(16, page16, ct);

        byte[] check = await ReadMemoryPageAsync(16, ct);
        if ((check[0x12] & 0x01) == 0 || (check[0x13] & 0x3F) != (missionCtrl & 0x3F))
            throw new OneWireException("The iButton did not accept the mission configuration. Re-seat and try again.");

        await Transport.MatchRomAsync(Rom, ct);
        await Transport.WriteBytesAsync(new byte[] { 0xCC }.Concat(Passwords.EffectiveFullAccessBytes).Concat(new byte[] { 0xFF }).ToArray(), ct);
        await Task.Delay(50, ct);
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
        await Transport.WriteBytesAsync(new byte[] { 0x99, ta1, ta2, es }.Concat(Passwords.EffectiveFullAccessBytes).ToArray(), ct);
        await Transport.StrongPullupAsync(50, ct);
    }

    private static DateTimeOffset? DecodeBcdDate(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length < 6) return null;
        static int FromBcd(byte b) => (b >> 4) * 10 + (b & 0x0F);
        try
        {
            int sec = FromBcd((byte)(bytes[0] & 0x7F));
            int min = FromBcd((byte)(bytes[1] & 0x7F));
            byte hrByte = bytes[2];
            int hr;
            if ((hrByte & 0x40) != 0)
            {
                hr = FromBcd((byte)(hrByte & 0x1F));
                bool isPm = (hrByte & 0x20) != 0;
                if (hr == 12) hr = isPm ? 12 : 0;
                else if (isPm) hr += 12;
            }
            else
            {
                hr = FromBcd((byte)(hrByte & 0x3F));
            }
            int day = FromBcd((byte)(bytes[3] & 0x3F));
            byte monthByte = bytes[4];
            int month = FromBcd((byte)(monthByte & 0x1F));
            int year = ((monthByte & 0x80) != 0 ? 2100 : 2000) + FromBcd(bytes[5]);
            return new DateTimeOffset(new DateTime(year, month, day, hr, min, sec, DateTimeKind.Local));
        }
        catch
        {
            return null;
        }
    }
}
