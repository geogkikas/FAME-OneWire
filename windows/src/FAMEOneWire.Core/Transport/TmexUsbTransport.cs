using FAMEOneWire.Core.Bus;

namespace FAMEOneWire.Core.Transport;

/// <summary>
/// Official Maxim TMEX (<c>IBFS64.dll</c>) USB transport for DS9490R# on Windows x64.
/// Runs blocking TMEX P/Invoke calls off the UI thread and allocates the required 15,360-byte state buffer.
/// </summary>
public sealed class TmexUsbTransport : IOneWireTransport
{
    private const int MaxBlockStreamChunk = 64;

    private readonly SemaphoreSlim _gate = new(1, 1);
    private int _sessionHandle;
    private short _portNum = 1;
    private short _portType = TmexNative.PortTypeUsb;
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
            await Task.Run(() =>
            {
                CloseSessionCore();
                bool sawBusyPort = false;

                // 1. Try Maxim's configured default 1-Wire port first (if set in 1-Wire Drivers)
                short defaultPort = 0;
                short defaultType = 0;
                if (TmexNative.TMReadDefaultPort(ref defaultPort, ref defaultType) == 1 && defaultPort > 0 && defaultType > 0)
                {
                    int defHandle = TryOpenPort(defaultPort, defaultType, out bool busy);
                    if (defHandle > 0)
                    {
                        _portNum = defaultPort;
                        _portType = defaultType;
                        _sessionHandle = defHandle;
                        _isConnected = true;
                        return;
                    }
                    sawBusyPort |= busy;
                }

                // 2. Scan USB ports 1..15 (PortType 6 = DS9490R# / DS2490)
                for (short port = 1; port <= 15; port++)
                {
                    int handle = TryOpenPort(port, TmexNative.PortTypeUsb, out bool busy);
                    if (handle > 0)
                    {
                        _portNum = port;
                        _portType = TmexNative.PortTypeUsb;
                        _sessionHandle = handle;
                        _isConnected = true;
                        return;
                    }
                    sawBusyPort |= busy;
                }

                _isConnected = false;
                if (sawBusyPort)
                    throw new OneWireException("DS9490R# port is in use (close OneWireViewer and click Retry).");

                throw new OneWireException("No DS9490R# USB adapter found via Maxim 1-Wire Drivers (IBFS64.dll).");
            }, ct);
        }
        catch (DllNotFoundException ex)
        {
            _isConnected = false;
            throw new OneWireException("Maxim 1-Wire Drivers (IBFS64.dll) not installed. Install the official Analog Devices 1-Wire x64 driver.", ex);
        }
        catch (BadImageFormatException ex)
        {
            _isConnected = false;
            throw new OneWireException("IBFS64.dll architecture mismatch. Install the 64-bit (x64) Maxim 1-Wire Drivers.", ex);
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
            return await Task.Run(() =>
            {
                int handle = EnsureSession();
                short res = TmexNative.TMTouchReset(handle);
                return res is 1 or 2; // 1 = presence pulse, 2 = alarming presence
            }, ct);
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
            return await Task.Run<IReadOnlyList<RomAddress>>(() =>
            {
                int handle = EnsureSession();
                var state = new byte[TmexNative.StateBufferSize];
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

                if (!alarmingOnly && found.Count == 0)
                {
                    CloseSessionCore();
                    _isConnected = false;
                    throw new OneWireException("No DS9490R# USB adapter detected.");
                }

                return found;
            }, ct);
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
            await Task.Run(() =>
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
            }, ct);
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
            byte[] all = bytes.ToArray();
            await Task.Run(() =>
            {
                int handle = EnsureSession();
                for (int offset = 0; offset < all.Length; offset += MaxBlockStreamChunk)
                {
                    int len = Math.Min(MaxBlockStreamChunk, all.Length - offset);
                    var chunk = new byte[len];
                    Array.Copy(all, offset, chunk, 0, len);
                    short res = TmexNative.TMBlockStream(handle, chunk, (short)len);
                    if (res < 0)
                        throw new OneWireException($"TMBlockStream write failed (code {res}).");
                }
            }, ct);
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
            return await Task.Run(() =>
            {
                int handle = EnsureSession();
                var result = new byte[count];
                for (int offset = 0; offset < count; offset += MaxBlockStreamChunk)
                {
                    int len = Math.Min(MaxBlockStreamChunk, count - offset);
                    var chunk = Enumerable.Repeat((byte)0xFF, len).ToArray();
                    short res = TmexNative.TMBlockStream(handle, chunk, (short)len);
                    if (res < 0)
                        throw new OneWireException($"TMBlockStream read failed (code {res}).");
                    Array.Copy(chunk, 0, result, offset, len);
                }
                return result;
            }, ct);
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
            int handle = await Task.Run(() =>
            {
                int h = EnsureSession();
                TmexNative.TMOneWireLevel(h, TmexNative.LevelSet, TmexNative.LevelStrongPullup, TmexNative.PrimedNone);
                return h;
            }, ct);
            try
            {
                await Task.Delay(milliseconds, ct);
            }
            finally
            {
                await Task.Run(() =>
                {
                    TmexNative.TMOneWireLevel(handle, TmexNative.LevelSet, TmexNative.LevelNormal, TmexNative.PrimedNone);
                }, CancellationToken.None);
            }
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

        int handle = TryOpenPort(_portNum, _portType, out _);
        if (handle > 0)
        {
            _sessionHandle = handle;
            _isConnected = true;
            return handle;
        }
        _isConnected = false;
        throw new OneWireException("DS9490R# TMEX session is no longer valid.");
    }

    private static int TryOpenPort(short portNum, short portType, out bool portBusy)
    {
        portBusy = false;
        int handle = TmexNative.TMExtendedStartSession(portNum, portType, IntPtr.Zero);
        if (handle == 0)
        {
            portBusy = true;
            return -1;
        }
        if (handle < 0) return -1;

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
