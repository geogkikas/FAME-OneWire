using System.Runtime.InteropServices;
using FAMEOneWire.Core.Bus;

namespace FAMEOneWire.Core.Transport;

/// <summary>
/// Official Maxim TMEX (<c>IBFS64.dll</c>) USB transport for DS9490R# on Windows x64.
/// Uses short-lived TMEX sessions when probing/executing transactions so Maxim OneWireViewer
/// and FAME OneWire can coexist on the same machine without driver replacement or port lockouts.
/// </summary>
public sealed class TmexUsbTransport : IOneWireTransport
{
    private readonly SemaphoreSlim _gate = new(1, 1);
    private int _sessionHandle;
    private short _portNum = 1;
    private bool _isConnected;

    public string AdapterLabel => _isConnected ? $"DS9490 USB{_portNum} (TMEX)" : "DS9490R# Not Connected";
    public bool IsConnected => _isConnected;

    public async Task OpenAsync(CancellationToken ct = default)
    {
        if (!OperatingSystem.IsWindows())
            throw new PlatformNotSupportedException("IBFS64.dll TMEX driver is only available on Windows.");

        await _gate.WaitAsync(ct);
        try
        {
            CloseSessionCore();
            for (short port = 1; port <= 4; port++)
            {
                int handle = TryOpenPort(port);
                if (handle > 0)
                {
                    _portNum = port;
                    _sessionHandle = handle;
                    _isConnected = true;
                    return;
                }
            }
            _isConnected = false;
            throw new OneWireException("No DS9490R# USB adapter found via Maxim 1-Wire Drivers (IBFS64.dll).");
        }
        catch (DllNotFoundException ex)
        {
            _isConnected = false;
            throw new OneWireException("Maxim 1-Wire Drivers (IBFS64.dll) not installed. Install the official Analog Devices 1-Wire x64 driver.", ex);
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task CloseAsync()
    {
        await _gate.WaitAsync();
        try
        {
            CloseSessionCore();
            _isConnected = false;
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<bool> ResetBusAsync(CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct);
        try
        {
            int handle = EnsureSession();
            short res = TmexNative.TMTouchReset(handle);
            return res is 1 or 2; // 1 = presence pulse, 2 = alarming presence
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<IReadOnlyList<RomAddress>> SearchDevicesAsync(bool alarmingOnly = false, CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct);
        try
        {
            int handle = EnsureSession();
            var state = new byte[512];
            var found = new List<RomAddress>();
            short[] romWords = new short[8];

            short hasNext = alarmingOnly
                ? TmexNative.TMFirstAlarm(handle, state)
                : TmexNative.TMFirst(handle, state);

            while (hasNext == 1)
            {
                romWords[0] = 0; // 0 = read ROM from stateBuf
                if (TmexNative.TMRom(handle, state, romWords) == 1)
                {
                    byte[] wire = new byte[8];
                    for (int i = 0; i < 8; i++) wire[i] = (byte)(romWords[i] & 0xFF);
                    try
                    {
                        found.Add(new RomAddress(wire));
                    }
                    catch
                    {
                        // Skip corrupted search result
                    }
                }
                hasNext = alarmingOnly
                    ? TmexNative.TMNextAlarm(handle, state)
                    : TmexNative.TMNext(handle, state);
            }

            if (hasNext < 0)
            {
                CloseSessionCore();
                _isConnected = false;
                throw new OneWireException($"TMEX bus search failed (code {hasNext}).");
            }

            return found;
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task MatchRomAsync(RomAddress rom, CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct);
        try
        {
            int handle = EnsureSession();
            short reset = TmexNative.TMTouchReset(handle);
            if (reset is not (1 or 2))
                throw OneWireException.NoPresencePulse();

            var packet = new byte[9];
            packet[0] = 0x55; // Match ROM
            Array.Copy(rom.WireBytes, 0, packet, 1, 8);
            short res = TmexNative.TMBlockStream(handle, packet, (short)packet.Length);
            if (res < 0)
                throw new OneWireException($"TMBlockStream MatchROM failed (code {res}).");
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task WriteBytesAsync(ReadOnlyMemory<byte> bytes, CancellationToken ct = default)
    {
        if (bytes.IsEmpty) return;
        await _gate.WaitAsync(ct);
        try
        {
            int handle = EnsureSession();
            byte[] buf = bytes.ToArray();
            short res = TmexNative.TMBlockStream(handle, buf, (short)buf.Length);
            if (res < 0)
                throw new OneWireException($"TMBlockStream write failed (code {res}).");
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<byte[]> ReadBytesAsync(int count, CancellationToken ct = default)
    {
        if (count <= 0) return Array.Empty<byte>();
        await _gate.WaitAsync(ct);
        try
        {
            int handle = EnsureSession();
            byte[] buf = Enumerable.Repeat((byte)0xFF, count).ToArray();
            short res = TmexNative.TMBlockStream(handle, buf, (short)buf.Length);
            if (res < 0)
                throw new OneWireException($"TMBlockStream read failed (code {res}).");
            return buf;
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task StrongPullupAsync(int milliseconds, CancellationToken ct = default)
    {
        if (milliseconds <= 0) return;
        await _gate.WaitAsync(ct);
        try
        {
            int handle = EnsureSession();
            TmexNative.TMOneWireLevel(handle, 1, TmexNative.LevelStrongPullup, TmexNative.PrimedNone);
            await Task.Delay(milliseconds, ct);
            TmexNative.TMOneWireLevel(handle, 1, TmexNative.LevelNormal, TmexNative.PrimedNone);
        }
        finally
        {
            _gate.Release();
        }
    }

    private int EnsureSession()
    {
        if (_sessionHandle > 0 && TmexNative.TMValidSession(_sessionHandle) == 1)
            return _sessionHandle;

        int handle = TryOpenPort(_portNum);
        if (handle > 0)
        {
            _sessionHandle = handle;
            _isConnected = true;
            return handle;
        }
        _isConnected = false;
        throw new OneWireException("DS9490R# TMEX session is no longer valid.");
    }

    private static int TryOpenPort(short portNum)
    {
        int handle = TmexNative.TMExtendedStartSession(portNum, TmexNative.PortTypeUsb, IntPtr.Zero);
        if (handle <= 0) return -1;
        if (TmexNative.TMSetup(handle) != 1)
        {
            TmexNative.TMEndSession(handle);
            return -1;
        }
        return handle;
    }

    private void CloseSessionCore()
    {
        if (_sessionHandle > 0)
        {
            try { TmexNative.TMEndSession(_sessionHandle); } catch { }
            _sessionHandle = 0;
        }
    }
}
