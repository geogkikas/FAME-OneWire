using System.Collections.ObjectModel;
using System.Globalization;
using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Threading;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using FAMEOneWire.App.Services;
using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.Devices;
using FAMEOneWire.Core.Diagnostics;
using FAMEOneWire.Core.Export;
using FAMEOneWire.Core.Transport;

namespace FAMEOneWire.App.ViewModels;

public sealed record DeviceListItem(
    RomAddress Rom,
    string DisplayName,
    string HexString,
    bool IsLogger,
    bool IsSelected);

public partial class MainWindowViewModel : ObservableObject
{
    private readonly AppSettings _settings;
    private IOneWireTransport _transport;
    private readonly SemaphoreSlim _busGate = new(1, 1);
    private readonly DispatcherTimer _pollTimer;
    private readonly DispatcherTimer _clockTickTimer;
    private DateTimeOffset? _clockSyncedAt;
    private DateTimeOffset? _deviceClock;
    private bool _isClockRunning;
    private int _lastDriftSeconds;
    private bool _isPolling;
    private int _busyDepth;

    public ObservableCollection<RomAddress> Devices { get; } = new();
    public ObservableCollection<DeviceListItem> DeviceItems { get; } = new();
    public ObservableCollection<StudyPreset> StudyPresets { get; } = new();

    public IReadOnlyList<ThermochronModel> AllModels { get; } = Enum.GetValues<ThermochronModel>();

    [ObservableProperty] private RomAddress? _selectedRom;
    [ObservableProperty] private MissionData? _missionData;
    [ObservableProperty] private MissionSummary? _missionSummary;
    [ObservableProperty] private BatteryEstimate? _batteryEstimate;
    [ObservableProperty] private RealTimeReading? _realTimeReading;
    [ObservableProperty] private bool _isAdapterConnected;
    [ObservableProperty] private bool _isBusy;
    [ObservableProperty] private bool _isDownloadingMission;
    [ObservableProperty] private double _downloadProgress;
    [ObservableProperty] private string _adapterStatusText = "DS9490R# Not Connected";
    [ObservableProperty] private string? _statusBanner;
    [ObservableProperty] private string? _errorMessage;
    [ObservableProperty] private bool _showInspector = true;
    [ObservableProperty] private TemperatureUnit _temperatureUnit = TemperatureUnit.Celsius;
    [ObservableProperty] private string _timeWindow = "All";
    [ObservableProperty] private string _chartLayoutMode = "Overlay";
    [ObservableProperty] private bool _showDewPoint;
    [ObservableProperty] private bool _showAlarms = true;

    [ObservableProperty] private bool _factoryHumidityCalibration;
    [ObservableProperty] private bool _tempCompensatedHumidity;
    [ObservableProperty] private bool _saturationDriftCompensated;
    [ObservableProperty] private bool _limitSaturationDrift;

    [ObservableProperty] private string _displayedClockText = "--:--:--";
    [ObservableProperty] private string _clockDriftText = "";
    [ObservableProperty] private bool _isClockDriftWarning;
    [ObservableProperty] private bool _isClockRunningPublic;

    [ObservableProperty] private AvailableUpdate? _availableUpdate;
    [ObservableProperty] private bool _isUpdating;
    [ObservableProperty] private string? _updateStatusText;

    public bool HasAvailableUpdate => AvailableUpdate is not null;
    public string UpdateBannerText =>
        IsUpdating
            ? (UpdateStatusText ?? "Updating…")
            : (AvailableUpdate is AvailableUpdate u ? $"Update Available: FAME OneWire v{u.Version}" : "");

    [ObservableProperty] private ThermochronModel _simulatedModel = ThermochronModel.Ds1923;
#if DEBUG
    [ObservableProperty] private bool _isSimulatorMode;
#else
    public bool IsSimulatorMode => false;
#endif

    public MainWindowViewModel()
    {
        _settings = SettingsStore.Load();
        foreach (var p in _settings.StudyPresets) StudyPresets.Add(p);
        _factoryHumidityCalibration = _settings.FactoryHumidityCalibration;
        _tempCompensatedHumidity = _settings.TempCompensatedHumidity;
        _saturationDriftCompensated = _settings.SaturationDriftCompensated;
        _limitSaturationDrift = _settings.LimitSaturationDrift;

        _transport = new TmexUsbTransport();

        Devices.CollectionChanged += (_, _) =>
        {
            OnPropertyChanged(nameof(ShowDeviceCountBadge));
            OnPropertyChanged(nameof(DeviceCountText));
            OnPropertyChanged(nameof(DetectedDevicesHeader));
            RebuildDeviceItems();
        };

        _pollTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        _pollTimer.Tick += async (_, _) => await PollDevicesAsync();
        _pollTimer.Start();

        _clockTickTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _clockTickTimer.Tick += (_, _) => UpdateDisplayedClock();
        _clockTickTimer.Start();

        Dispatcher.UIThread.Post(() =>
        {
            _ = ReconnectTransportAsync();
            _ = CheckForUpdatesAsync(silent: true);
        });
    }

    public AppSettings Settings => _settings;

    public ThermochronModel SelectedDeviceModel
    {
        get
        {
            if (MissionData is MissionData md) return md.Status.DeviceModel;
            if (SelectedRom is not RomAddress rom) return ThermochronModel.Ds1923;
            return rom.FamilyCode switch
            {
                0x21 => ThermochronModelExtensions.FromDS1921Rom(rom),
                0x53 => ThermochronModel.Ds1925,
                _ => ThermochronModel.Ds1923
            };
        }
    }

    public bool SupportsHumidity =>
        MissionData?.Status.DeviceModel.SupportsHumidity() ?? SelectedDeviceModel.SupportsHumidity();

    public bool HasAnyAlarms =>
        MissionData?.Status is MissionStatus s &&
        (s.TempAlarmLow is not null || s.TempAlarmHigh is not null ||
         s.HumidityAlarmLow is not null || s.HumidityAlarmHigh is not null);

    public bool IsCelsius => TemperatureUnit == TemperatureUnit.Celsius;
    public bool IsFahrenheit => TemperatureUnit == TemperatureUnit.Fahrenheit;

    [RelayCommand]
    public void SetCelsius() => TemperatureUnit = TemperatureUnit.Celsius;

    [RelayCommand]
    public void SetFahrenheit() => TemperatureUnit = TemperatureUnit.Fahrenheit;

    public bool IsDS1921 => SelectedRom?.FamilyCode == 0x21;
    public bool IsDS1925 => SelectedRom?.FamilyCode == 0x53;

    public bool ShowNoAdapterScreen =>
        SelectedRom is null;

    public bool HasSupportedLoggerSelected =>
        SelectedRom is RomAddress r && r.FamilyCode is 0x41 or 0x21 or 0x53;

    public bool IsWaitingForSensor =>
        SelectedRom is RomAddress r && r.FamilyCode is not (0x41 or 0x21 or 0x53);

    public string AdapterIdText =>
        SelectedRom is RomAddress r ? $"Adapter ID: {r.HexString}" : "";

    public bool ShowDeviceCountBadge => Devices.Count > 1;
    public string DeviceCountText => Devices.Count.ToString(CultureInfo.InvariantCulture);
    public string DetectedDevicesHeader => $"Detected Devices ({Devices.Count})";

    public bool HasSelectedAlias =>
        SelectedRom is RomAddress r && GetAlias(r) is not null;

    public string LiveCheckTimestampText =>
        RealTimeReading is RealTimeReading rt
            ? $"Measured at {rt.Timestamp.LocalDateTime:HH:mm:ss}"
            : "";

    public bool CanDownloadAndRestart =>
        HasSupportedLoggerSelected &&
        (MissionData?.Status.SampleCount > 0 || MissionData?.Status.IsMissionActive == true);

    public bool CanStartNewMission =>
        HasSupportedLoggerSelected &&
        MissionData?.Status.IsMissionActive != true;

    public bool CanStopMission =>
        HasSupportedLoggerSelected &&
        MissionData?.Status.IsMissionActive == true;

    public string? GetAlias(RomAddress rom) =>
        _settings.SensorAliases.TryGetValue(rom.HexString, out string? alias) && !string.IsNullOrWhiteSpace(alias)
            ? alias.Trim()
            : null;

    public void SetAlias(string? alias, RomAddress rom)
    {
        if (string.IsNullOrWhiteSpace(alias))
            _settings.SensorAliases.Remove(rom.HexString);
        else
            _settings.SensorAliases[rom.HexString] = alias.Trim();

        SettingsStore.Save(_settings);
        OnPropertyChanged(nameof(ToolbarDeviceLabel));
        OnPropertyChanged(nameof(WindowTitle));
        OnPropertyChanged(nameof(HasSelectedAlias));
        RebuildDeviceItems();
    }

    public void RebuildDeviceItems()
    {
        DeviceItems.Clear();
        foreach (var rom in Devices)
        {
            bool isLogger = rom.FamilyCode is 0x41 or 0x21 or 0x53;
            bool isSelected = SelectedRom is not null && SelectedRom.Equals(rom);
            DeviceItems.Add(new DeviceListItem(rom, DisplayName(rom), rom.HexString, isLogger, isSelected));
        }
    }

    public string ToolbarDeviceLabel
    {
        get
        {
            if (SelectedRom is not RomAddress rom) return "No Adapter";
            if (rom.FamilyCode is 0x01 or 0x81) return "No Sensor";
            return DisplayName(rom);
        }
    }

    public string WindowTitle =>
        SelectedRom is RomAddress rom
            ? $"FAME OneWire - {DisplayName(rom)} ({rom.HexString})"
            : $"FAME OneWire - {AdapterStatusText}";

    public IThermochronDriver? SelectedDriver
    {
        get
        {
            if (SelectedRom is not RomAddress rom) return null;
            return rom.FamilyCode switch
            {
                0x41 => new DS1923Driver(_transport, rom),
                0x21 => new DS1921Driver(_transport, rom),
                0x53 => new DS1925Driver(_transport, rom),
                _ => null
            };
        }
    }

    public string DisplayName(RomAddress rom)
    {
        if (_settings.SensorAliases.TryGetValue(rom.HexString, out string? alias) && !string.IsNullOrWhiteSpace(alias))
            return alias;
        if (MissionData is MissionData md && md.Rom.Equals(rom))
            return md.Status.DeviceModel.DisplayName();
        return rom.PartName;
    }

    partial void OnSelectedRomChanged(RomAddress? value)
    {
        OnPropertyChanged(nameof(ToolbarDeviceLabel));
        OnPropertyChanged(nameof(WindowTitle));
        OnPropertyChanged(nameof(ShowNoAdapterScreen));
        OnPropertyChanged(nameof(HasSupportedLoggerSelected));
        OnPropertyChanged(nameof(HasSelectedAlias));
        OnPropertyChanged(nameof(IsWaitingForSensor));
        OnPropertyChanged(nameof(AdapterIdText));
        OnPropertyChanged(nameof(SelectedDeviceModel));
        OnPropertyChanged(nameof(SupportsHumidity));
        OnPropertyChanged(nameof(CanDownloadAndRestart));
        OnPropertyChanged(nameof(CanStartNewMission));
        OnPropertyChanged(nameof(CanStopMission));
        OnPropertyChanged(nameof(IsDS1921));
        OnPropertyChanged(nameof(IsDS1925));
        OnPropertyChanged(nameof(HasAnyAlarms));
        RebuildDeviceItems();
        _ = LoadSelectedDeviceDataAsync();
    }

    partial void OnMissionDataChanged(MissionData? value)
    {
        RecomputeAnalytics();
        if (!SupportsHumidity && ChartLayoutMode is "Stacked" or "RH")
            ChartLayoutMode = "Temp";
        OnPropertyChanged(nameof(ToolbarDeviceLabel));
        OnPropertyChanged(nameof(WindowTitle));
        OnPropertyChanged(nameof(SelectedDeviceModel));
        OnPropertyChanged(nameof(SupportsHumidity));
        OnPropertyChanged(nameof(HasAnyAlarms));
        OnPropertyChanged(nameof(CanDownloadAndRestart));
        OnPropertyChanged(nameof(CanStartNewMission));
        OnPropertyChanged(nameof(CanStopMission));
        RebuildDeviceItems();
    }

    partial void OnRealTimeReadingChanged(RealTimeReading? value) =>
        OnPropertyChanged(nameof(LiveCheckTimestampText));

    partial void OnTemperatureUnitChanged(TemperatureUnit value)
    {
        OnPropertyChanged(nameof(IsCelsius));
        OnPropertyChanged(nameof(IsFahrenheit));
        RecomputeAnalytics();
    }
    partial void OnFactoryHumidityCalibrationChanged(bool value) { _settings.FactoryHumidityCalibration = value; SettingsStore.Save(_settings); RecomputeAnalytics(); }
    partial void OnTempCompensatedHumidityChanged(bool value) { _settings.TempCompensatedHumidity = value; SettingsStore.Save(_settings); RecomputeAnalytics(); }
    partial void OnSaturationDriftCompensatedChanged(bool value) { _settings.SaturationDriftCompensated = value; SettingsStore.Save(_settings); RecomputeAnalytics(); }
    partial void OnLimitSaturationDriftChanged(bool value) { _settings.LimitSaturationDrift = value; SettingsStore.Save(_settings); RecomputeAnalytics(); }

#if DEBUG
    partial void OnIsSimulatorModeChanged(bool value) => _ = ReconnectTransportAsync();
    partial void OnSimulatedModelChanged(ThermochronModel value) { if (IsSimulatorMode) _ = ReconnectTransportAsync(); }
#endif

    private void RecomputeAnalytics()
    {
        if (MissionData is not MissionData data)
        {
            MissionSummary = null;
            BatteryEstimate = null;
            return;
        }
        MissionSummary = MissionSummary.Compute(
            data, TemperatureUnit,
            FactoryHumidityCalibration, TempCompensatedHumidity,
            SaturationDriftCompensated, LimitSaturationDrift);
        BatteryEstimate = BatteryEstimate.FromStatus(data.Status, data.Status.TempHighResolution || data.Status.HumidityHighResolution);
    }

    [RelayCommand]
    public async Task ReconnectTransportAsync()
    {
        await _transport.CloseAsync();
#if DEBUG
        _transport = IsSimulatorMode ? new SimulatedThermochronTransport(SimulatedModel) : new TmexUsbTransport();
#else
        _transport = new TmexUsbTransport();
#endif
        MissionData = null;
        RealTimeReading = null;
        _deviceClock = null;
        _clockSyncedAt = null;
        SelectedRom = null;
        Devices.Clear();

        try
        {
            await _transport.OpenAsync();
            IsAdapterConnected = true;
            AdapterStatusText = _transport.AdapterLabel;
            ErrorMessage = null;
            await PollDevicesAsync();
        }
        catch (Exception ex)
        {
            IsAdapterConnected = false;
            AdapterStatusText = IsSimulatorMode ? "Simulator Error" : "DS9490R# Not Connected";
            ErrorMessage = ex.Message;
        }
        OnPropertyChanged(nameof(WindowTitle));
    }

    public async Task PollDevicesAsync()
    {
        if (IsBusy || _isPolling) return;
        if (!await _busGate.WaitAsync(0)) return;
        _isPolling = true;
        try
        {
            if (!_transport.IsConnected)
            {
                try
                {
                    await _transport.OpenAsync();
                    IsAdapterConnected = true;
                    AdapterStatusText = _transport.AdapterLabel;
                    ErrorMessage = null;
                }
                catch (Exception ex)
                {
                    IsAdapterConnected = false;
                    Devices.Clear();
                    SelectedRom = null;
                    AdapterStatusText = IsSimulatorMode ? "Simulator Error" : "DS9490R# Not Connected";
                    ErrorMessage = ex.Message;
                    OnPropertyChanged(nameof(WindowTitle));
                    return;
                }
            }

            try
            {
                var found = await _transport.SearchDevicesAsync();
                IsAdapterConnected = true;
                ErrorMessage = null;
                Devices.Clear();
                foreach (var d in found) Devices.Add(d);

                bool currentIsSupported = SelectedRom is RomAddress cur && cur.FamilyCode is 0x41 or 0x21 or 0x53;
                var preferredLogger = found.FirstOrDefault(d => d.FamilyCode is 0x41 or 0x21 or 0x53);
                if (SelectedRom is null || !found.Contains(SelectedRom) || (!currentIsSupported && preferredLogger is not null))
                {
                    SelectedRom = preferredLogger ?? found.FirstOrDefault();
                }
                else if (SelectedDriver is IThermochronDriver driver && MissionData is MissionData md && md.Status.IsMissionActive)
                {
                    var latest = await driver.ReadStatusAsync();
                    if (latest.SampleCount != md.Status.SampleCount || latest.IsMissionActive != md.Status.IsMissionActive)
                    {
                        await RefreshMissionInternalAsync(driver, silent: true);
                        await RefreshClockInternalAsync(driver);
                        ShowStatus($"Updated: {latest.SampleCount} samples logged");
                    }
                }
            }
            catch (Exception ex)
            {
                await _transport.CloseAsync();
                IsAdapterConnected = false;
                Devices.Clear();
                SelectedRom = null;
                MissionData = null;
                RealTimeReading = null;
                _deviceClock = null;
                _clockSyncedAt = null;
                AdapterStatusText = IsSimulatorMode ? "Simulator Error" : "DS9490R# Not Connected";
                ErrorMessage = ex.Message;
            }
            OnPropertyChanged(nameof(WindowTitle));
        }
        finally
        {
            _isPolling = false;
            _busGate.Release();
        }
    }

    [RelayCommand]
    public async Task RefreshAllAsync()
    {
        if (SelectedDriver is not IThermochronDriver driver) return;
        await WithBusyAsync(async () =>
        {
            await RefreshMissionInternalAsync(driver, silent: false);
            await RefreshClockInternalAsync(driver);
        });
    }

    private async Task LoadSelectedDeviceDataAsync()
    {
        if (SelectedDriver is not IThermochronDriver driver)
        {
            MissionData = null;
            RealTimeReading = null;
            _deviceClock = null;
            _clockSyncedAt = null;
            return;
        }
        await RefreshAllAsync();
    }

    private async Task RefreshMissionInternalAsync(IThermochronDriver driver, bool silent)
    {
        if (!silent) { IsDownloadingMission = true; DownloadProgress = 0; }
        try
        {
            var progress = new Progress<double>(p => DownloadProgress = p);
            MissionData = await driver.ReadMissionDataAsync(progress);
            ErrorMessage = null;
        }
        catch (Exception ex)
        {
            ErrorMessage = ex.Message;
        }
        finally
        {
            if (!silent) IsDownloadingMission = false;
        }
    }

    private async Task RefreshClockInternalAsync(IThermochronDriver driver)
    {
        try
        {
            var (date, running) = await driver.ReadClockStateAsync();
            _deviceClock = date;
            _clockSyncedAt = DateTimeOffset.Now;
            _isClockRunning = running;
            UpdateDisplayedClock();
        }
        catch { }
    }

    private void UpdateDisplayedClock()
    {
        if (!Dispatcher.UIThread.CheckAccess())
        {
            Dispatcher.UIThread.Post(UpdateDisplayedClock);
            return;
        }
        if (_deviceClock is not DateTimeOffset c)
        {
            DisplayedClockText = "--:--:--";
            ClockDriftText = "—";
            _lastDriftSeconds = 0;
            IsClockDriftWarning = false;
            IsClockRunningPublic = _isClockRunning;
            return;
        }
        if (!_isClockRunning)
        {
            DisplayedClockText = "Low-Power Mode (oscillator off to save battery)";
            ClockDriftText = "—";
            _lastDriftSeconds = 0;
            IsClockDriftWarning = false;
            IsClockRunningPublic = false;
            return;
        }
        DateTimeOffset now = DateTimeOffset.Now;
        DateTimeOffset effective = (_clockSyncedAt is DateTimeOffset anchor)
            ? c + (now - anchor)
            : c;
        DisplayedClockText = effective.LocalDateTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);
        int drift = (int)Math.Round((effective - now).TotalSeconds);
        _lastDriftSeconds = drift;
        IsClockDriftWarning = Math.Abs(drift) > 5;
        ClockDriftText = drift == 0 ? "0s" : (drift > 0 ? $"+{drift}s" : $"{drift}s");
        IsClockRunningPublic = true;
    }

    partial void OnAvailableUpdateChanged(AvailableUpdate? value)
    {
        OnPropertyChanged(nameof(HasAvailableUpdate));
        OnPropertyChanged(nameof(UpdateBannerText));
    }

    partial void OnIsUpdatingChanged(bool value) => OnPropertyChanged(nameof(UpdateBannerText));
    partial void OnUpdateStatusTextChanged(string? value) => OnPropertyChanged(nameof(UpdateBannerText));

    [RelayCommand]
    public async Task CheckForUpdatesManualAsync() => await CheckForUpdatesAsync(silent: false);

    public async Task<DiagnosticReport?> RunDiagnosticsAsync(
        DiagnosticMode mode,
        Func<bool> shouldSkipWait,
        Action<DiagnosticCheck> onProgress,
        Action<int> onCountdown)
    {
        if (SelectedDriver is not IThermochronDriver driver) return null;
        return await WithBusyAsync(async () =>
        {
            var report = await HardwareDiagnosticRunner.RunAsync(
                driver,
                IsSimulatorMode ? "Simulator" : "TMEX (IBFS64.dll)",
                UpdateService.CurrentVersion,
                mode,
                shouldSkipWait: shouldSkipWait,
                onProgress: onProgress,
                onCountdown: onCountdown);
            if (mode == DiagnosticMode.ActiveFull)
            {
                await RefreshMissionInternalAsync(driver, silent: true);
                await RefreshClockInternalAsync(driver);
            }
            return report;
        });
    }

#if DEBUG
    public async Task LoadDiagnosticDumpAsync(string filePath)
    {
        try
        {
            string json = await File.ReadAllTextAsync(filePath);
            var report = DiagnosticReport.FromJson(json);
            var replay = SimulatedThermochronTransport.FromDiagnosticReport(report);
            await _transport.CloseAsync();
            _transport = replay;
            await _transport.OpenAsync();
            IsAdapterConnected = true;
            AdapterStatusText = replay.AdapterLabel;
            Devices.Clear();
            Devices.Add(replay.AdapterIdRom);
            Devices.Add(replay.DeviceRom);
            SelectedRom = replay.DeviceRom;
            ErrorMessage = null;
            ShowStatus($"Loaded diagnostic dump: {report.DetectedModel} ({report.Os})");
        }
        catch (Exception ex)
        {
            ErrorMessage = $"Failed to load diagnostic dump: {ex.Message}";
        }
    }
#endif

    public async Task CheckForUpdatesAsync(bool silent)
    {
        try
        {
            var latest = await UpdateService.CheckForUpdateAsync();
            AvailableUpdate = latest;
            if (!silent)
            {
                if (latest is not null) ShowStatus($"Update available: v{latest.Version}");
                else ShowStatus($"You're up to date (v{UpdateService.CurrentVersion}).");
            }
        }
        catch (Exception ex)
        {
            if (!silent) ErrorMessage = $"Update check failed: {ex.Message}";
        }
    }

    [RelayCommand]
    public async Task InstallAvailableUpdateAsync()
    {
        if (AvailableUpdate is not AvailableUpdate update || IsUpdating) return;
        IsUpdating = true;
        UpdateStatusText = "Starting update…";
        try
        {
            await UpdateService.DownloadAndInstallAsync(update, msg =>
                Dispatcher.UIThread.Post(() => UpdateStatusText = msg));

            if (Application.Current?.ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
                desktop.Shutdown();
        }
        catch (Exception ex)
        {
            ErrorMessage = $"Update failed: {ex.Message}";
            IsUpdating = false;
            UpdateStatusText = null;
        }
    }

    [RelayCommand]
    public void DismissUpdate() => AvailableUpdate = null;

    [RelayCommand]
    public void DismissError() => ErrorMessage = null;

    [RelayCommand]
    public async Task SyncClockAsync()
    {
        if (SelectedDriver is not IThermochronDriver driver) return;
        await WithBusyAsync(async () =>
        {
            try
            {
                await driver.SyncClockAsync(DateTimeOffset.Now);
                await RefreshMissionInternalAsync(driver, silent: true);
                await RefreshClockInternalAsync(driver);
                ErrorMessage = null;
                ShowStatus("Synchronized iButton clock to PC time.");
            }
            catch (Exception ex) { ErrorMessage = ex.Message; }
        });
    }

    [RelayCommand]
    public async Task HaltClockAsync()
    {
        if (SelectedDriver is not IThermochronDriver driver) return;
        await WithBusyAsync(async () =>
        {
            try
            {
                await driver.HaltClockAsync();
                await RefreshMissionInternalAsync(driver, silent: true);
                await RefreshClockInternalAsync(driver);
                ErrorMessage = null;
                ShowStatus("iButton RTC oscillator halted.");
            }
            catch (Exception ex) { ErrorMessage = ex.Message; }
        });
    }

    [RelayCommand]
    public async Task StopMissionAsync()
    {
        if (SelectedDriver is not IThermochronDriver driver) return;
        await WithBusyAsync(async () =>
        {
            try
            {
                await driver.StopMissionAsync();
                // Battery protection: an idle iButton should not keep its RTC oscillator running.
                await driver.HaltClockAsync();
                await RefreshMissionInternalAsync(driver, silent: false);
                await RefreshClockInternalAsync(driver);
                ErrorMessage = null;
                ShowStatus("Mission stopped and clock halted to preserve battery.");
            }
            catch (Exception ex) { ErrorMessage = ex.Message; }
        });
    }

    [RelayCommand]
    public async Task PerformForcedConversionAsync()
    {
        if (SelectedDriver is not IThermochronDriver driver) return;
        await WithBusyAsync(async () =>
        {
            try
            {
                RealTimeReading = await driver.ForceConversionAsync();
                ErrorMessage = null;
            }
            catch (Exception ex) { ErrorMessage = ex.Message; }
        });
    }

    public async Task<bool> StartNewMissionAsync(MissionConfig config)
    {
        if (SelectedDriver is not IThermochronDriver driver)
        {
            ErrorMessage = "No supported iButton selected.";
            return false;
        }
        return await WithBusyAsync(async () =>
        {
            try
            {
                await driver.StartMissionAsync(config);
                await RefreshMissionInternalAsync(driver, silent: false);
                await RefreshClockInternalAsync(driver);
                ErrorMessage = null;
                ShowStatus("New mission started.");
                return true;
            }
            catch (Exception ex)
            {
                ErrorMessage = ex.Message;
                return false;
            }
        });
    }

    public async Task<IReadOnlyList<string>> DownloadAndRestartMissionAsync(
        string folderPath,
        string participantId,
        bool includeTemp,
        bool includeHum,
        bool includeCombined,
        bool includeTemplateXlsx,
        MissionConfig newConfig,
        Action<int> onStage)
    {
        if (SelectedDriver is not IThermochronDriver driver)
            throw new InvalidOperationException("No supported iButton selected.");

        return await WithBusyAsync(async () =>
        {
            onStage(1);
            var data = await driver.ReadMissionDataAsync(new Progress<double>(p => DownloadProgress = p));
            MissionData = data;

            onStage(2);
            var written = new List<string>();
            if (includeTemp)
            {
                string p = Path.Combine(folderPath, CsvExporter.SuggestedStudyFilename(participantId, null, "TEMP", data));
                await File.WriteAllTextAsync(p, CsvExporter.ExportTemperatureCsv(data, TemperatureUnit));
                written.Add(p);
            }
            if (data.Status.DeviceModel.SupportsHumidity() && includeHum)
            {
                string p = Path.Combine(folderPath, CsvExporter.SuggestedStudyFilename(participantId, null, "HUM", data));
                await File.WriteAllTextAsync(p, CsvExporter.ExportHumidityCsv(data, FactoryHumidityCalibration, TempCompensatedHumidity, SaturationDriftCompensated, LimitSaturationDrift));
                written.Add(p);
            }
            if (data.Status.DeviceModel.SupportsHumidity() && includeCombined)
            {
                string p = Path.Combine(folderPath, CsvExporter.SuggestedStudyFilename(participantId, null, "COMBINED", data));
                await File.WriteAllTextAsync(p, CsvExporter.ExportCombinedCsv(data, TemperatureUnit, FactoryHumidityCalibration, TempCompensatedHumidity, SaturationDriftCompensated, LimitSaturationDrift));
                written.Add(p);
            }
            if (includeTemplateXlsx)
            {
                string p = Path.Combine(folderPath, XlsxTemplateExporter.SuggestedTemplateFilename(participantId, null, data));
                await File.WriteAllBytesAsync(p, XlsxTemplateExporter.ExportTemplateWorkbook(data, TemperatureUnit, FactoryHumidityCalibration, TempCompensatedHumidity, SaturationDriftCompensated, LimitSaturationDrift));
                written.Add(p);
            }

            _settings.LastExportFolderPath = folderPath;
            _settings.LastParticipantId = participantId;
            SettingsStore.Save(_settings);

            onStage(3);
            await driver.StartMissionAsync(newConfig);
            await RefreshMissionInternalAsync(driver, silent: false);
            await RefreshClockInternalAsync(driver);
            return (IReadOnlyList<string>)written;
        });
    }

    public void SavePreset(string name, MissionConfig config)
    {
        var preset = new StudyPreset(Guid.NewGuid(), name.Trim(), config);
        StudyPresets.Add(preset);
        _settings.StudyPresets = StudyPresets.ToList();
        SettingsStore.Save(_settings);
    }

    public void DeletePreset(Guid id)
    {
        var target = StudyPresets.FirstOrDefault(p => p.Id == id);
        if (target is null || StudyPresets.Count <= 1) return;
        StudyPresets.Remove(target);
        _settings.StudyPresets = StudyPresets.ToList();
        SettingsStore.Save(_settings);
    }

    private async Task<T> WithBusyAsync<T>(Func<Task<T>> body)
    {
        _busyDepth++;
        IsBusy = true;
        bool acquired = _busyDepth == 1;
        if (acquired) await _busGate.WaitAsync();
        try { return await body(); }
        finally
        {
            if (acquired) _busGate.Release();
            _busyDepth--;
            IsBusy = _busyDepth > 0;
        }
    }

    private async Task WithBusyAsync(Func<Task> body)
    {
        _busyDepth++;
        IsBusy = true;
        bool acquired = _busyDepth == 1;
        if (acquired) await _busGate.WaitAsync();
        try { await body(); }
        finally
        {
            if (acquired) _busGate.Release();
            _busyDepth--;
            IsBusy = _busyDepth > 0;
        }
    }

    public void ShowStatus(string message)
    {
        StatusBanner = message;
        _ = Task.Run(async () =>
        {
            await Task.Delay(3500);
            await Dispatcher.UIThread.InvokeAsync(() =>
            {
                if (StatusBanner == message) StatusBanner = null;
            });
        });
    }
}
