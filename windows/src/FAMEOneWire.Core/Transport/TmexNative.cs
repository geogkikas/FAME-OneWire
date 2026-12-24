using System.Runtime.InteropServices;

namespace FAMEOneWire.Core.Transport;

/// <summary>
/// Windows x64 P/Invoke bindings for Analog Devices / Maxim Integrated 1-Wire TMEX API (<c>IBFS64.dll</c>).
/// Works plug-and-play alongside the official OneWireViewer without replacing <c>DS2490.sys</c>.
/// </summary>
internal static class TmexNative
{
    private const string DllName = "IBFS64.dll";

    // Port types from TMEX specification
    public const short PortTypeUsb = 6; // DS9490R# / DS2490 USB adapter

    // TMEX requires a 15,360-byte state buffer for TMFirst/TMNext/TMRom
    public const int StateBufferSize = 15360;

    // TMOneWireLevel constants
    public const short LevelSet = 0;
    public const short LevelRead = 1;
    public const short LevelNormal = 0;
    public const short LevelStrongPullup = 1;
    public const short PrimedNone = 0;

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMReadDefaultPort(ref short portNum, ref short portType);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern int TMExtendedStartSession(short portNum, short portType, IntPtr reserved);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMEndSession(int sessionHandle);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMValidSession(int sessionHandle);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMSetup(int sessionHandle);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMFirst(int sessionHandle, byte[] stateBuf);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMNext(int sessionHandle, byte[] stateBuf);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMFirstAlarm(int sessionHandle, byte[] stateBuf);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMNextAlarm(int sessionHandle, byte[] stateBuf);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMRom(int sessionHandle, byte[] stateBuf, short[] rom);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMTouchReset(int sessionHandle);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMTouchByte(int sessionHandle, short writeByte);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMBlockStream(int sessionHandle, byte[] dataBuf, short length);

    [DllImport(DllName, CallingConvention = CallingConvention.Winapi, SetLastError = true)]
    public static extern short TMOneWireLevel(int sessionHandle, short command, short newLevel, short primed);
}
