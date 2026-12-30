using FAMEOneWire.Core.Devices;

namespace FAMEOneWire.Core.Bus;

public sealed record RomAddress : IEquatable<RomAddress>
{
    /// <summary>8-byte ROM in 1-Wire transmission order: [family, serial0..5, crc8].</summary>
    public byte[] WireBytes { get; }

    public byte FamilyCode => WireBytes[0];

    public bool IsSupportedLogger => FamilyCode is 0x41 or 0x21 or 0x53;

    public bool IsAdapterId => FamilyCode is 0x01 or 0x81;

    /// <summary>MSB-first 16-char hex registration number (matches Maxim OneWireViewer).</summary>
    public string HexString { get; }

    public string WireBytesHexString => string.Join(" ", WireBytes.Select(b => b.ToString("X2")));

    public RomAddress(ReadOnlySpan<byte> wireBytes)
    {
        if (wireBytes.Length != 8)
            throw new ArgumentException("1-Wire ROM must be exactly 8 bytes.", nameof(wireBytes));

        byte expected = OneWireCrc.Crc8(wireBytes[..7]);
        if (expected != wireBytes[7])
            throw new InvalidDataException($"Invalid ROM CRC-8: expected 0x{expected:X2}, got 0x{wireBytes[7]:X2}.");

        WireBytes = wireBytes.ToArray();
        HexString = string.Concat(WireBytes.Reverse().Select(b => b.ToString("X2")));
    }

    public static RomAddress FromHexString(string hex)
    {
        string cleaned = hex.Trim();
        if (cleaned.Length != 16)
            throw new ArgumentException("ROM hex string must be 16 characters.", nameof(hex));

        byte[] msb = Convert.FromHexString(cleaned);
        Array.Reverse(msb);
        return new RomAddress(msb);
    }

    public string PartName => FamilyCode switch
    {
        0x41 => "DS1922 / DS1923",
        0x21 => ThermochronModelExtensions.FromDS1921Rom(this).DisplayName(),
        0x53 => "DS1925",
        0x01 or 0x81 => "DS1990A",
        _ => $"Family 0x{FamilyCode:X2}"
    };

    public string AlternateNames => FamilyCode switch
    {
        0x41 => "Hygrochron / DS1922",
        0x21 => "Thermochron",
        0x53 => "DS1925L",
        0x01 or 0x81 => "DS2401, DS2411 (USB Adapter ID)",
        _ => "1-Wire iButton"
    };

    public string DescriptionText => FamilyCode switch
    {
        0x41 => "Temperature/Humidity or High-Accuracy Temperature Logger iButton (8 KB datalog).",
        0x21 => "Thermochron Temperature Logger iButton (2 KB datalog).",
        0x53 => "High-Capacity Temperature Logger iButton (122 KB datalog).",
        0x01 or 0x81 => "64-bit unique serial number (DS9490R# internal ID).",
        _ => "Generic 1-Wire device."
    };

    public bool Equals(RomAddress? other) =>
        other is not null && WireBytes.SequenceEqual(other.WireBytes);

    public override int GetHashCode()
    {
        HashCode hc = new();
        foreach (byte b in WireBytes) hc.Add(b);
        return hc.ToHashCode();
    }

    public override string ToString() => $"{PartName} ({HexString})";
}
