using FAMEOneWire.Core.Bus;

namespace FAMEOneWire.Core.Devices;

public enum ThermochronModel
{
    Ds1923,
    Ds1922L,
    Ds1922T,
    Ds1922E,
    Ds1921G,
    Ds1921H,
    Ds1921Z,
    Ds1925
}

public static class ThermochronModelExtensions
{
    public static ThermochronModel FromDeviceConfigByte(byte configByte) => (configByte & 0xE0) switch
    {
        0x40 => ThermochronModel.Ds1922L,
        0x60 => ThermochronModel.Ds1922T,
        0x80 => ThermochronModel.Ds1922E,
        0x20 => ThermochronModel.Ds1923,
        _ => ThermochronModel.Ds1923
    };

    public static ThermochronModel FromDS1921Rom(RomAddress rom)
    {
        if (rom.WireBytes.Length != 8) return ThermochronModel.Ds1921G;
        int code = (rom.WireBytes[6] << 4) | (rom.WireBytes[5] >> 4);
        return code switch
        {
            0x4F2 => ThermochronModel.Ds1921H,
            0x3B2 => ThermochronModel.Ds1921Z,
            _ => ThermochronModel.Ds1921G
        };
    }

    public static string DisplayName(this ThermochronModel model) => model switch
    {
        ThermochronModel.Ds1923 => "DS1923",
        ThermochronModel.Ds1922L => "DS1922L",
        ThermochronModel.Ds1922T => "DS1922T",
        ThermochronModel.Ds1922E => "DS1922E",
        ThermochronModel.Ds1921G => "DS1921G",
        ThermochronModel.Ds1921H => "DS1921H",
        ThermochronModel.Ds1921Z => "DS1921Z",
        ThermochronModel.Ds1925 => "DS1925",
        _ => "DS1923"
    };

    public static bool SupportsHumidity(this ThermochronModel model) => model == ThermochronModel.Ds1923;

    public static bool IsDS1921(this ThermochronModel model) =>
        model is ThermochronModel.Ds1921G or ThermochronModel.Ds1921H or ThermochronModel.Ds1921Z;

    public static bool SupportsPasswords(this ThermochronModel model) => !model.IsDS1921();

    public static bool SampleRateUnitIsMinutes(this ThermochronModel model) => model.IsDS1921();

    public static double TempOffsetC(this ThermochronModel model) => model switch
    {
        ThermochronModel.Ds1922T or ThermochronModel.Ds1922E => 1.0,
        _ => 41.0
    };

    public static double TempTr1(this ThermochronModel model) => model switch
    {
        ThermochronModel.Ds1922T or ThermochronModel.Ds1922E => 90.0,
        _ => 60.0
    };

    public static int DataLogCapacityBytes(this ThermochronModel model) => model switch
    {
        ThermochronModel.Ds1921G or ThermochronModel.Ds1921H or ThermochronModel.Ds1921Z => 2048,
        ThermochronModel.Ds1925 => 122_880,
        _ => 8192
    };

    public static double DecodeDS1921Temperature(this ThermochronModel model, byte rawByte) => model switch
    {
        ThermochronModel.Ds1921H => rawByte / 8.0 + 14.5,
        ThermochronModel.Ds1921Z => rawByte / 8.0 - 5.5,
        _ => rawByte / 2.0 - 40.0
    };

    public static byte EncodeDS1921Temperature(this ThermochronModel model, double celsius) => model switch
    {
        ThermochronModel.Ds1921H => (byte)Math.Clamp((int)Math.Round((celsius - 14.5) * 8.0), 0, 255),
        ThermochronModel.Ds1921Z => (byte)Math.Clamp((int)Math.Round((celsius + 5.5) * 8.0), 0, 255),
        _ => (byte)Math.Clamp((int)Math.Round((celsius + 40.0) * 2.0), 0, 255)
    };
}
