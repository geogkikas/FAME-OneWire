using FAMEOneWire.Core.Bus;

namespace FAMEOneWire.Core.Transport;

public sealed class OneWireException : Exception
{
    public OneWireException(string message) : base(message) { }
    public OneWireException(string message, Exception inner) : base(message, inner) { }

    public static OneWireException NoPresencePulse() =>
        new("No 1-Wire presence pulse detected. Seat the iButton firmly in the probe.");

    public static OneWireException ContactLost(int page) =>
        new($"Contact lost while reading memory page {page}. Keep the iButton steady and try again.");

    public static OneWireException MissionActiveCannotForceConversion() =>
        new("Cannot force a conversion while a mission is actively logging.");
}

public interface IOneWireTransport
{
    string AdapterLabel { get; }
    bool IsConnected { get; }

    Task OpenAsync(CancellationToken ct = default);
    Task CloseAsync();
    Task<bool> ResetBusAsync(CancellationToken ct = default);
    Task<IReadOnlyList<RomAddress>> SearchDevicesAsync(bool alarmingOnly = false, CancellationToken ct = default);
    Task MatchRomAsync(RomAddress rom, CancellationToken ct = default);
    Task WriteBytesAsync(ReadOnlyMemory<byte> bytes, CancellationToken ct = default);
    Task<byte[]> ReadBytesAsync(int count, CancellationToken ct = default);
    Task StrongPullupAsync(int milliseconds, CancellationToken ct = default);
}
