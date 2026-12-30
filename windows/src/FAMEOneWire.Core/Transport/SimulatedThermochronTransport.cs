using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.Devices;
using FAMEOneWire.Core.Diagnostics;

namespace FAMEOneWire.Core.Transport;

/// <summary>
/// Full in-memory multi-sensor simulator covering all 8 supported iButton models.
/// </summary>
public sealed class SimulatedThermochronTransport : IOneWireTransport
{
    public ThermochronModel Model { get; }
    public string AdapterLabel { get; }
    public bool IsConnected { get; private set; }
    public RomAddress AdapterIdRom { get; }
    public RomAddress DeviceRom { get; }
    public byte[] Memory { get; } = new byte[0x20000];

    private RomAddress? _selectedRom;
    private readonly byte[] _scratchpad = new byte[32];
    private ushort _scratchpadAddress;
    private int _scratchpadLength;
    private readonly List<byte> _rxBuffer = new();

    public SimulatedThermochronTransport(ThermochronModel model = ThermochronModel.Ds1923)
    {
        Model = model;
        AdapterLabel = $"DS9490 USB1 (Sim: {model.DisplayName()})";
        byte[] idRaw = { 0x81, 0x88, 0xC9, 0x2C, 0x00, 0x00, 0x00, 0x00 };
        idRaw[7] = OneWireCrc.Crc8(idRaw.AsSpan(0, 7));
        AdapterIdRom = new RomAddress(idRaw);
        DeviceRom = MakeRom(model);
        SeedDefaultState();
    }

    private SimulatedThermochronTransport(ThermochronModel model, RomAddress rom, Dictionary<string, string> rawPages, string label)
    {
        Model = model;
        AdapterLabel = label;
        byte[] idRaw = { 0x81, 0x88, 0xC9, 0x2C, 0x00, 0x00, 0x00, 0x00 };
        idRaw[7] = OneWireCrc.Crc8(idRaw.AsSpan(0, 7));
        AdapterIdRom = new RomAddress(idRaw);
        DeviceRom = rom;
        foreach (var (key, hex) in rawPages)
        {
            if (!int.TryParse(key, out int page) || page < 0) continue;
            byte[] bytes = Convert.FromHexString(hex.Trim());
            int baseAddr = page * 32;
            for (int i = 0; i < bytes.Length && (baseAddr + i) < Memory.Length; i++)
                Memory[baseAddr + i] = bytes[i];
        }
    }

    public static SimulatedThermochronTransport FromDiagnosticReport(DiagnosticReport report)
    {
        RomAddress rom = !string.IsNullOrWhiteSpace(report.RomWireBytesHex)
            ? new RomAddress(Convert.FromHexString(report.RomWireBytesHex.Trim()))
            : RomAddress.FromHexString(report.RomHex);
        var rawPages = report.PreSnapshot?.RawPages ?? report.PostSnapshot?.RawPages ?? new Dictionary<string, string>();
        ThermochronModel model = rom.FamilyCode switch
        {
            0x21 => ThermochronModelExtensions.FromDS1921Rom(rom),
            0x53 => ThermochronModel.Ds1925,
            _ => rawPages.TryGetValue("17", out string? p17Hex) && p17Hex.Length >= 14
                ? ThermochronModelExtensions.FromDeviceConfigByte(Convert.ToByte(p17Hex.Substring(12, 2), 16))
                : ThermochronModel.Ds1923
        };
        return new SimulatedThermochronTransport(model, rom, rawPages, $"Replay: {model.DisplayName()} ({report.Os})");
    }

    public Task OpenAsync(CancellationToken ct = default)
    {
        IsConnected = true;
        return Task.CompletedTask;
    }

    public Task CloseAsync()
    {
        IsConnected = false;
        return Task.CompletedTask;
    }

    public Task<bool> ResetBusAsync(CancellationToken ct = default)
    {
        _selectedRom = null;
        _rxBuffer.Clear();
        return Task.FromResult(true);
    }

    public Task<IReadOnlyList<RomAddress>> SearchDevicesAsync(bool alarmingOnly = false, CancellationToken ct = default)
    {
        IReadOnlyList<RomAddress> result = alarmingOnly
            ? Array.Empty<RomAddress>()
            : new[] { AdapterIdRom, DeviceRom };
        return Task.FromResult(result);
    }

    public Task MatchRomAsync(RomAddress rom, CancellationToken ct = default)
    {
        _selectedRom = rom;
        _rxBuffer.Clear();
        return Task.CompletedTask;
    }

    public Task StrongPullupAsync(int milliseconds, CancellationToken ct = default) => Task.CompletedTask;

    public Task WriteBytesAsync(ReadOnlyMemory<byte> bytes, CancellationToken ct = default)
    {
        if (bytes.IsEmpty || _selectedRom != DeviceRom) return Task.CompletedTask;
        var span = bytes.Span;
        if (Model.IsDS1921()) HandleDS1921Write(span);
        else if (Model == ThermochronModel.Ds1925) HandleDS1925Write(span);
        else HandleFamily41Write(span);
        return Task.CompletedTask;
    }

    public Task<byte[]> ReadBytesAsync(int count, CancellationToken ct = default)
    {
        int take = Math.Min(count, _rxBuffer.Count);
        byte[] result = _rxBuffer.Take(take).ToArray();
        _rxBuffer.RemoveRange(0, take);
        return Task.FromResult(result);
    }

    private static RomAddress MakeRom(ThermochronModel model)
    {
        byte[] raw = new byte[8];
        byte[] prefix = model switch
        {
            ThermochronModel.Ds1923 => new byte[] { 0x41, 0xA2, 0x5B, 0x19, 0x00, 0x00, 0x01 },
            ThermochronModel.Ds1922L => new byte[] { 0x41, 0x22, 0x4C, 0x01, 0x00, 0x00, 0x02 },
            ThermochronModel.Ds1922T => new byte[] { 0x41, 0x22, 0x54, 0x01, 0x00, 0x00, 0x03 },
            ThermochronModel.Ds1922E => new byte[] { 0x41, 0x22, 0x45, 0x01, 0x00, 0x00, 0x04 },
            ThermochronModel.Ds1921G => new byte[] { 0x21, 0x21, 0x47, 0x01, 0x00, 0x00, 0x00 },
            ThermochronModel.Ds1921H => new byte[] { 0x21, 0x21, 0x48, 0x01, 0x00, 0x20, 0x4F },
            ThermochronModel.Ds1921Z => new byte[] { 0x21, 0x21, 0x5A, 0x01, 0x00, 0x20, 0x3B },
            ThermochronModel.Ds1925 => new byte[] { 0x53, 0x25, 0x01, 0x02, 0x03, 0x04, 0x05 },
            _ => new byte[] { 0x41, 0xA2, 0x5B, 0x19, 0x00, 0x00, 0x01 }
        };
        Array.Copy(prefix, raw, 7);
        raw[7] = OneWireCrc.Crc8(raw.AsSpan(0, 7));
        return new RomAddress(raw);
    }

    private static byte ToBcd(int v) => (byte)(((v / 10) << 4) | (v % 10));

    private void SeedDefaultState()
    {
        var now = DateTimeOffset.Now;
        var start = now.AddHours(-4);
        const int sampleCount = 24;

        if (Model.IsDS1921()) SeedDS1921(now, start, sampleCount);
        else if (Model == ThermochronModel.Ds1925) SeedDS1925(now, start, sampleCount);
        else SeedFamily41(now, start, sampleCount);
    }

    private void SeedFamily41(DateTimeOffset now, DateTimeOffset start, int sampleCount)
    {
        Memory[0x0200] = ToBcd(now.Second);
        Memory[0x0201] = ToBcd(now.Minute);
        Memory[0x0202] = ToBcd(now.Hour);
        Memory[0x0203] = ToBcd((int)now.DayOfWeek + 1);
        Memory[0x0204] = ToBcd(now.Day);
        Memory[0x0205] = (byte)(ToBcd(now.Month) | (now.Year >= 2100 ? 0x80 : 0x00));
        Memory[0x0206] = 10;
        Memory[0x0207] = 0x00;
        Memory[0x0212] = 0x01;
        Memory[0x0213] = Model.SupportsHumidity() ? (byte)0x0F : (byte)0x05;
        Memory[0x0215] = 0x02;

        Memory[0x0219] = ToBcd(start.Second);
        Memory[0x021A] = ToBcd(start.Minute);
        Memory[0x021B] = ToBcd(start.Hour);
        Memory[0x021C] = ToBcd(start.Day);
        Memory[0x021D] = (byte)(ToBcd(start.Month) | (start.Year >= 2100 ? 0x80 : 0x00));
        Memory[0x021E] = ToBcd(start.Year % 100);

        Memory[0x0220] = (byte)(sampleCount & 0xFF);
        Memory[0x0221] = (byte)((sampleCount >> 8) & 0xFF);
        Memory[0x0223] = (byte)(640 & 0xFF);
        Memory[0x0224] = (byte)((640 >> 8) & 0xFF);
        Memory[0x0226] = Model switch
        {
            ThermochronModel.Ds1923 => 0x20,
            ThermochronModel.Ds1922L => 0x40,
            ThermochronModel.Ds1922T => 0x60,
            ThermochronModel.Ds1922E => 0x80,
            _ => 0x20
        };

        double offset = Model.TempOffsetC();
        ushort tr2 = (ushort)((0.0 + offset) * 512.0);
        ushort tr3 = (ushort)((50.0 + offset) * 512.0);
        ushort[] calWords = { tr2, tr2, tr3, tr3 };
        for (int i = 0; i < calWords.Length; i++)
        {
            Memory[0x0240 + i * 2] = (byte)((calWords[i] >> 8) & 0xFF);
            Memory[0x0240 + i * 2 + 1] = (byte)(calWords[i] & 0xFF);
        }

        double baseTemp = Model switch
        {
            ThermochronModel.Ds1923 => 21.5,
            ThermochronModel.Ds1922L => 33.8,
            ThermochronModel.Ds1922T => 78.0,
            ThermochronModel.Ds1922E => 112.0,
            _ => 22.0
        };

        for (int idx = 0; idx < sampleCount; idx++)
        {
            double t = baseTemp + 1.8 * Math.Sin(idx * 0.35);
            ushort tRaw = (ushort)((t + offset) * 512.0);
            int tOff = 0x1000 + idx * 2;
            Memory[tOff] = (byte)((tRaw >> 8) & 0xFF);
            Memory[tOff + 1] = (byte)(tRaw & 0xFF);

            if (Model.SupportsHumidity())
            {
                double rh = 52.0 - 6.0 * Math.Sin(idx * 0.35);
                double adval = rh * 0.0307 + 0.958;
                ushort ival = (ushort)((adval * 4096.0) / 5.02);
                ushort rhRaw = (ushort)(ival << 4);
                int rhOff = 0x2000 + idx * 2;
                Memory[rhOff] = (byte)((rhRaw >> 8) & 0xFF);
                Memory[rhOff + 1] = (byte)(rhRaw & 0xFF);
            }
        }
    }

    private void SeedDS1921(DateTimeOffset now, DateTimeOffset start, int sampleCount)
    {
        Memory[0x0200] = ToBcd(now.Second);
        Memory[0x0201] = ToBcd(now.Minute);
        Memory[0x0202] = ToBcd(now.Hour);
        Memory[0x0203] = ToBcd((int)now.DayOfWeek + 1);
        Memory[0x0204] = ToBcd(now.Day);
        Memory[0x0205] = (byte)(ToBcd(now.Month) | (now.Year >= 2100 ? 0x80 : 0x00));
        Memory[0x0206] = ToBcd(now.Year % 100);

        Memory[0x020D] = 10;
        Memory[0x020E] = 0x00;
        Memory[0x0214] = 0x20;

        Memory[0x0215] = ToBcd(start.Minute);
        Memory[0x0216] = ToBcd(start.Hour);
        Memory[0x0217] = ToBcd(start.Day);
        Memory[0x0218] = (byte)(ToBcd(start.Month) | (start.Year >= 2100 ? 0x80 : 0x00));
        Memory[0x0219] = ToBcd(start.Year % 100);

        Memory[0x021A] = (byte)(sampleCount & 0xFF);
        Memory[0x021B] = (byte)((sampleCount >> 8) & 0xFF);
        Memory[0x021D] = (byte)(420 & 0xFF);
        Memory[0x021E] = (byte)((420 >> 8) & 0xFF);

        double baseTemp = Model switch
        {
            ThermochronModel.Ds1921H => 34.2,
            ThermochronModel.Ds1921Z => 4.5,
            _ => 22.0
        };

        for (int idx = 0; idx < sampleCount; idx++)
        {
            double t = baseTemp + 1.5 * Math.Sin(idx * 0.35);
            Memory[0x1000 + idx] = Model.EncodeDS1921Temperature(t);
        }
        Memory[0x0211] = Model.EncodeDS1921Temperature(baseTemp);
    }

    private void SeedDS1925(DateTimeOffset now, DateTimeOffset start, int sampleCount)
    {
        byte[] nowEpoch = DS1925Driver.EncodeEpochDate(now);
        Array.Copy(nowEpoch, 0, Memory, 0x0200, 4);

        Memory[0x0206] = 10;
        Memory[0x0207] = 0x00;
        Memory[0x0212] = 0x01;
        Memory[0x0213] = 0x05;
        Memory[0x0215] = 0x02;

        byte[] startEpoch = DS1925Driver.EncodeEpochDate(start);
        Array.Copy(startEpoch, 0, Memory, 0x0219, 4);

        Memory[0x0220] = (byte)(sampleCount & 0xFF);
        Memory[0x0221] = (byte)((sampleCount >> 8) & 0xFF);
        Memory[0x0223] = (byte)(3200 & 0xFF);
        Memory[0x0224] = (byte)((3200 >> 8) & 0xFF);

        for (int idx = 0; idx < sampleCount; idx++)
        {
            double t = 20.5 + 2.0 * Math.Sin(idx * 0.35);
            short raw = (short)Math.Round(t / 0.0625);
            ushort bits = unchecked((ushort)raw);
            int off = 0x1000 + idx * 2;
            Memory[off] = (byte)((bits >> 8) & 0xFF);
            Memory[off + 1] = (byte)(bits & 0xFF);
        }
    }

    private void HandleFamily41Write(ReadOnlySpan<byte> bytes)
    {
        switch (bytes[0])
        {
            case 0x69 when bytes.Length >= 3:
            {
                int addr = bytes[1] | (bytes[2] << 8);
                int pageStart = (addr / 32) * 32;
                byte[] slice = Memory.AsSpan(pageStart, 32).ToArray();
                byte[] crcInput = bytes[..3].ToArray().Concat(slice).ToArray();
                ushort crc = (ushort)~OneWireCrc.Crc16(crcInput);
                _rxBuffer.AddRange(slice);
                _rxBuffer.Add((byte)(crc & 0xFF));
                _rxBuffer.Add((byte)((crc >> 8) & 0xFF));
                break;
            }
            case 0x0F when bytes.Length >= 3:
                _scratchpadAddress = (ushort)(bytes[1] | (bytes[2] << 8));
                _scratchpadLength = Math.Min(bytes.Length - 3, 32);
                bytes.Slice(3, _scratchpadLength).CopyTo(_scratchpad);
                break;
            case 0xAA:
                _rxBuffer.Add((byte)(_scratchpadAddress & 0xFF));
                _rxBuffer.Add((byte)((_scratchpadAddress >> 8) & 0xFF));
                _rxBuffer.Add((byte)Math.Max(0, _scratchpadLength - 1));
                _rxBuffer.AddRange(_scratchpad.Take(_scratchpadLength));
                break;
            case 0x99:
                Array.Copy(_scratchpad, 0, Memory, _scratchpadAddress, _scratchpadLength);
                break;
            case 0x55:
            {
                ushort rawTemp = (ushort)((23.25 + Model.TempOffsetC()) * 512.0);
                Memory[0x020C] = (byte)(rawTemp & 0xFF);
                Memory[0x020D] = (byte)((rawTemp >> 8) & 0xFF);
                break;
            }
            case 0x33:
                Memory[0x0215] &= 0xED;
                break;
            case 0x96:
                Memory[0x0220] = 0; Memory[0x0221] = 0; Memory[0x0222] = 0;
                Array.Clear(Memory, 0x1000, 0x2000);
                Memory[0x0215] |= 0x08;
                Memory[0x0215] &= 0xED;
                break;
            case 0xCC:
                Memory[0x0215] |= 0x02;
                Memory[0x0215] &= 0xF7;
                if ((Memory[0x0213] & 0x20) != 0)
                    Memory[0x0215] |= 0x10; // WFTA
                break;
        }
    }

    private void HandleDS1921Write(ReadOnlySpan<byte> bytes)
    {
        switch (bytes[0])
        {
            case 0xF0 when bytes.Length >= 3:
            {
                int addr = bytes[1] | (bytes[2] << 8);
                _rxBuffer.AddRange(Memory.AsSpan(addr, Math.Min(32, Memory.Length - addr)).ToArray());
                break;
            }
            case 0x0F when bytes.Length >= 3:
                _scratchpadAddress = (ushort)(bytes[1] | (bytes[2] << 8));
                _scratchpadLength = Math.Min(bytes.Length - 3, 32);
                bytes.Slice(3, _scratchpadLength).CopyTo(_scratchpad);
                break;
            case 0xAA:
                _rxBuffer.Add((byte)(_scratchpadAddress & 0xFF));
                _rxBuffer.Add((byte)((_scratchpadAddress >> 8) & 0xFF));
                _rxBuffer.Add((byte)Math.Max(0, _scratchpadLength - 1));
                _rxBuffer.AddRange(_scratchpad.Take(_scratchpadLength));
                break;
            case 0x55 when bytes.Length >= 4:
            {
                int addr = bytes[1] | (bytes[2] << 8);
                Array.Copy(_scratchpad, 0, Memory, addr, Math.Min(32, Memory.Length - addr));
                if (addr == 0x0200)
                {
                    bool em = (Memory[0x020E] & 0x10) != 0;
                    if (Memory[0x020D] > 0 && !em)
                    {
                        Memory[0x0214] |= 0x20;
                        Memory[0x0214] &= 0xBF;
                    }
                    else
                    {
                        Memory[0x0214] &= 0xDF;
                    }
                }
                break;
            }
            case 0x3C:
                Memory[0x021A] = 0; Memory[0x021B] = 0; Memory[0x021C] = 0;
                Memory[0x0214] |= 0x40;
                Memory[0x0214] &= 0xDF;
                break;
        }
    }

    private void HandleDS1925Write(ReadOnlySpan<byte> bytes)
    {
        switch (bytes[0])
        {
            case 0x0F when bytes.Length >= 3:
                _scratchpadAddress = (ushort)(bytes[1] | (bytes[2] << 8));
                _scratchpadLength = Math.Min(bytes.Length - 3, 32);
                bytes.Slice(3, _scratchpadLength).CopyTo(_scratchpad);
                break;
            case 0xAA:
                _rxBuffer.Add((byte)(_scratchpadAddress & 0xFF));
                _rxBuffer.Add((byte)((_scratchpadAddress >> 8) & 0xFF));
                _rxBuffer.Add((byte)Math.Max(0, _scratchpadLength - 1));
                _rxBuffer.AddRange(_scratchpad.Take(_scratchpadLength));
                break;
            case 0x66 when bytes.Length >= 3:
                switch (bytes[2])
                {
                    case 0x44 when bytes.Length >= 6:
                    {
                        byte t1 = bytes[3], t2 = bytes[4], t3 = bytes[5];
                        int addr = t1 | (t2 << 8) | (t3 << 16);
                        byte[] page = Memory.AsSpan(addr, Math.Min(32, Memory.Length - addr)).ToArray();
                        byte[] crcInput = new byte[] { 0x44, t1, t2, t3 }.Concat(page).ToArray();
                        ushort crc = (ushort)~OneWireCrc.Crc16(crcInput);
                        _rxBuffer.AddRange(page);
                        _rxBuffer.Add((byte)(crc & 0xFF));
                        _rxBuffer.Add((byte)((crc >> 8) & 0xFF));
                        break;
                    }
                    case 0x99 when bytes.Length >= 5:
                    {
                        int addr = bytes[3] | (bytes[4] << 8);
                        Array.Copy(_scratchpad, 0, Memory, addr, Math.Min(32, Memory.Length - addr));
                        break;
                    }
                    case 0x33:
                        Memory[0x0215] &= 0xFD;
                        break;
                    case 0x3C:
                        Memory[0x0220] = 0; Memory[0x0221] = 0; Memory[0x0222] = 0;
                        Memory[0x0215] |= 0x08;
                        Memory[0x0215] &= 0xFD;
                        break;
                    case 0xCC:
                        Memory[0x0215] |= 0x02;
                        Memory[0x0215] &= 0xF7;
                        break;
                    case 0x55:
                    {
                        ushort bits = unchecked((ushort)(short)Math.Round(22.5 / 0.0625));
                        Memory[0x020C] = (byte)(bits & 0xFF);
                        Memory[0x020D] = (byte)((bits >> 8) & 0xFF);
                        break;
                    }
                }
                break;
        }
    }
}
