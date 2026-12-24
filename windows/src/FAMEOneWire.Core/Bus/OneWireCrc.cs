namespace FAMEOneWire.Core.Bus;

/// <summary>
/// Maxim/Dallas 1-Wire CRC-8 (x^8 + x^5 + x^4 + 1, reflected 0x8C)
/// and CRC-16/ARC (x^16 + x^15 + x^2 + 1, reflected 0xA001).
/// </summary>
public static class OneWireCrc
{
    public static byte Crc8(ReadOnlySpan<byte> bytes)
    {
        byte crc = 0;
        foreach (byte value in bytes)
        {
            byte b = value;
            for (int i = 0; i < 8; i++)
            {
                int mix = (crc ^ b) & 0x01;
                crc >>= 1;
                if (mix != 0)
                {
                    crc ^= 0x8C;
                }
                b >>= 1;
            }
        }
        return crc;
    }

    public static ushort Crc16(ReadOnlySpan<byte> bytes, ushort initial = 0)
    {
        ushort crc = initial;
        foreach (byte b in bytes)
        {
            crc ^= b;
            for (int i = 0; i < 8; i++)
            {
                if ((crc & 0x0001) != 0)
                {
                    crc = (ushort)((crc >> 1) ^ 0xA001);
                }
                else
                {
                    crc >>= 1;
                }
            }
        }
        return crc;
    }

    /// <summary>
    /// 1-Wire devices transmit the bitwise complement (~crc16) least-significant byte first.
    /// </summary>
    public static bool VerifyInvertedCrc16(ReadOnlySpan<byte> data, ReadOnlySpan<byte> crcBytes)
    {
        if (crcBytes.Length != 2) return false;
        ushort computed = (ushort)~Crc16(data);
        ushort received = (ushort)(crcBytes[0] | (crcBytes[1] << 8));
        return computed == received;
    }
}
