using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.MathUtils;

namespace FAMEOneWire.Core.Devices;

public interface IThermochronDriver
{
    RomAddress Rom { get; }
    bool SupportsPasswords { get; }
    bool SampleRateUnitIsMinutes { get; }

    Task<byte[]> ReadMemoryPageAsync(int page, CancellationToken ct = default);
    Task<MissionStatus> ReadStatusAsync(CancellationToken ct = default);
    Task<(DateTimeOffset Date, bool IsRunning)> ReadClockStateAsync(CancellationToken ct = default);
    Task<DS1923CalibrationData> ReadCalibrationAsync(ThermochronModel model, CancellationToken ct = default);
    Task<MissionData> ReadMissionDataAsync(IProgress<double>? progress = null, CancellationToken ct = default);
    Task<RealTimeReading> ForceConversionAsync(CancellationToken ct = default);
    Task SyncClockAsync(DateTimeOffset date, CancellationToken ct = default);
    Task HaltClockAsync(CancellationToken ct = default);
    Task StopMissionAsync(CancellationToken ct = default);
    Task ClearMemoryAsync(CancellationToken ct = default);
    Task StartMissionAsync(MissionConfig config, CancellationToken ct = default);
}
