using System.ComponentModel;
using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using FAMEOneWire.App.Services;
using FAMEOneWire.App.ViewModels;
using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.Devices;
using FAMEOneWire.Core.Export;
using ScottPlot;

namespace FAMEOneWire.App.Views;

public partial class MainWindow : Window
{
    private MainWindowViewModel? _vm;
    private readonly List<HoverSample> _hoverSamples = new();
    private ScottPlot.Plottables.VerticalLine? _crosshairLine;
    private ScottPlot.Plottables.VerticalLine? _crosshairLineRh;
    private ScottPlot.Plottables.Marker? _hoverTempDot;
    private ScottPlot.Plottables.Marker? _hoverRhDot;
    private ScottPlot.Plottables.Marker? _hoverRhStackedDot;

    private readonly record struct HoverSample(double OaDate, DateTimeOffset Timestamp, double? Temp, double? Rh);

    public MainWindow()
    {
        InitializeComponent();
        WindowsTitleBarHelper.ApplyDarkTitleBar(this);
#if !DEBUG
        SimulatorToggle.IsVisible = false;
        EmptySimButton.IsVisible = false;
        LoadDiagDumpButton.IsVisible = false;
#endif
        TelemetryPlot.UserInputProcessor.Disable();
        HumidityStackedPlot.UserInputProcessor.Disable();
        TelemetryPlot.PointerMoved += OnPlotPointerMoved;
        TelemetryPlot.PointerExited += OnPlotPointerExited;
        HumidityStackedPlot.PointerMoved += OnPlotPointerMoved;
        HumidityStackedPlot.PointerExited += OnPlotPointerExited;
        DataContextChanged += OnDataContextChanged;
    }

    private void OnDataContextChanged(object? sender, EventArgs e)
    {
        if (_vm is not null) _vm.PropertyChanged -= OnViewModelPropertyChanged;
        _vm = DataContext as MainWindowViewModel;
        if (_vm is not null)
        {
            _vm.PropertyChanged += OnViewModelPropertyChanged;
            RefreshUiFromViewModel();
        }
    }

    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(MainWindowViewModel.MissionData)
            or nameof(MainWindowViewModel.MissionSummary)
            or nameof(MainWindowViewModel.BatteryEstimate)
            or nameof(MainWindowViewModel.IsAdapterConnected)
            or nameof(MainWindowViewModel.SelectedRom)
            or nameof(MainWindowViewModel.ShowNoAdapterScreen)
            or nameof(MainWindowViewModel.IsWaitingForSensor)
            or nameof(MainWindowViewModel.HasSupportedLoggerSelected)
            or nameof(MainWindowViewModel.TimeWindow)
            or nameof(MainWindowViewModel.ChartLayoutMode)
            or nameof(MainWindowViewModel.ShowAlarms)
            or nameof(MainWindowViewModel.TemperatureUnit)
            or nameof(MainWindowViewModel.IsDownloadingMission)
            or nameof(MainWindowViewModel.IsClockDriftWarning)
            or nameof(MainWindowViewModel.IsClockRunningPublic)
            or nameof(MainWindowViewModel.ClockDriftText)
            or nameof(MainWindowViewModel.RealTimeReading)
            or nameof(MainWindowViewModel.SupportsHumidity)
            or nameof(MainWindowViewModel.LimitSaturationDrift))
        {
            RefreshUiFromViewModel();
        }
    }

    private void UpdateOnboardingVisuals(bool isAdapterConnected)
    {
        if (isAdapterConnected)
        {
            Step1Card.BorderBrush = Brush.Parse("#7330D158");
            Step1Card.Opacity = 0.90;
            Step1Badge.Background = Brush.Parse("#2430D158");
            Step1NumberText.IsVisible = false;
            Step1CheckIcon.IsVisible = true;
            Step1TitleText.Text = "USB Reader Connected";
            Step1StatusPill.Background = Brush.Parse("#2430D158");
            Step1StatusPillText.Text = "Connected";
            Step1StatusPillText.Foreground = Brush.Parse("#30D158");
            Step1ActiveFooter.IsVisible = false;
            Step1DoneFooter.IsVisible = true;

            DongleSpriteImage.Classes.Remove("anim-dongle-active");
            if (!DongleSpriteImage.Classes.Contains("anim-dongle-seated"))
                DongleSpriteImage.Classes.Add("anim-dongle-seated");

            StepConnectorBadge.Background = Brush.Parse("#2430D158");
            StepConnectorIcon.Foreground = Brush.Parse("#30D158");

            Step2Card.BorderBrush = Brush.Parse("#8C0A84FF");
            Step2Card.BorderThickness = new Thickness(1.5);
            Step2Card.Opacity = 1.0;
            Step2Badge.Background = Brush.Parse("#0A84FF");
            Step2NumberText.Foreground = Brushes.White;
            Step2StatusPill.Background = Brush.Parse("#260A84FF");
            Step2StatusPillText.Text = "Waiting";
            Step2StatusPillText.Foreground = Brush.Parse("#0A84FF");
            Step2PendingFooter.IsVisible = false;
            Step2ActiveFooter.IsVisible = true;

            IButtonSpriteImage.Classes.Remove("anim-ibutton-poised");
            if (!IButtonSpriteImage.Classes.Contains("anim-ibutton-active"))
                IButtonSpriteImage.Classes.Add("anim-ibutton-active");
        }
        else
        {
            Step1Card.BorderBrush = Brush.Parse("#8C0A84FF");
            Step1Card.Opacity = 1.0;
            Step1Badge.Background = Brush.Parse("#0A84FF");
            Step1NumberText.IsVisible = true;
            Step1CheckIcon.IsVisible = false;
            Step1TitleText.Text = "Connect USB Reader";
            Step1StatusPill.Background = Brush.Parse("#260A84FF");
            Step1StatusPillText.Text = "Active";
            Step1StatusPillText.Foreground = Brush.Parse("#0A84FF");
            Step1ActiveFooter.IsVisible = true;
            Step1DoneFooter.IsVisible = false;

            DongleSpriteImage.Classes.Remove("anim-dongle-seated");
            if (!DongleSpriteImage.Classes.Contains("anim-dongle-active"))
                DongleSpriteImage.Classes.Add("anim-dongle-active");

            StepConnectorBadge.Background = Brush.Parse("#248E8E93");
            StepConnectorIcon.Foreground = Brush.Parse("#8E8E93");

            Step2Card.BorderBrush = Brush.Parse("#464649");
            Step2Card.BorderThickness = new Thickness(0.75);
            Step2Card.Opacity = 0.48;
            Step2Badge.Background = Brush.Parse("#388E8E93");
            Step2NumberText.Foreground = Brush.Parse("#AEAEB2");
            Step2StatusPill.Background = Brush.Parse("#248E8E93");
            Step2StatusPillText.Text = "Next";
            Step2StatusPillText.Foreground = Brush.Parse("#AEAEB2");
            Step2PendingFooter.IsVisible = true;
            Step2ActiveFooter.IsVisible = false;

            IButtonSpriteImage.Classes.Remove("anim-ibutton-active");
            if (!IButtonSpriteImage.Classes.Contains("anim-ibutton-poised"))
                IButtonSpriteImage.Classes.Add("anim-ibutton-poised");
        }
    }

    private static void UpdateDistributionBar(Grid iqrGrid, Grid meanGrid, double min, double? q25, double? q75, double? mean, double max)
    {
        double span = max - min;
        double f1, f3, fm;
        if (span <= 0)
        {
            f1 = 0.48; f3 = 0.52; fm = 0.5;
        }
        else
        {
            f1 = q25 is double v1 ? Math.Max(0.0, Math.Min(1.0, (v1 - min) / span)) : 0.25;
            f3 = q75 is double v3 ? Math.Max(f1, Math.Min(1.0, (v3 - min) / span)) : 0.75;
            fm = mean is double vm ? Math.Max(0.0, Math.Min(1.0, (vm - min) / span)) : 0.5;
        }
        iqrGrid.ColumnDefinitions[0].Width = new GridLength(Math.Max(0.0001, f1), GridUnitType.Star);
        iqrGrid.ColumnDefinitions[1].Width = new GridLength(Math.Max(0.0001, f3 - f1), GridUnitType.Star);
        iqrGrid.ColumnDefinitions[2].Width = new GridLength(Math.Max(0.0001, 1.0 - f3), GridUnitType.Star);
        iqrGrid.IsVisible = true;

        meanGrid.ColumnDefinitions[0].Width = new GridLength(Math.Max(0.0001, fm), GridUnitType.Star);
        meanGrid.ColumnDefinitions[1].Width = new GridLength(Math.Max(0.0001, 1.0 - fm), GridUnitType.Star);
        meanGrid.IsVisible = true;
    }

    private static void StyleResolutionPill(Border pill, TextBlock text, bool isSelected, string? activeHex)
    {
        if (isSelected)
        {
            if (activeHex is not null)
            {
                pill.Background = Brush.Parse("#38" + activeHex[1..]);
                pill.BorderBrush = Brush.Parse("#80" + activeHex[1..]);
                text.Foreground = Brush.Parse(activeHex);
            }
            else
            {
                pill.Background = Brush.Parse("#24FFFFFF");
                pill.BorderBrush = Brush.Parse("#48FFFFFF");
                text.Foreground = Brush.Parse("#F2F2F7");
            }
            pill.BorderThickness = new Thickness(0.75);
            text.FontWeight = FontWeight.SemiBold;
        }
        else
        {
            pill.Background = Brushes.Transparent;
            pill.BorderBrush = Brushes.Transparent;
            pill.BorderThickness = new Thickness(0);
            text.Foreground = Brush.Parse("#78787D");
            text.FontWeight = FontWeight.Normal;
        }
    }

    private static StreamGeometry? FindIcon(string key) =>
        Application.Current?.TryFindResource(key, out object? res) == true ? res as StreamGeometry : null;

    private void RefreshUiFromViewModel()
    {
        if (!Dispatcher.UIThread.CheckAccess())
        {
            Dispatcher.UIThread.Post(RefreshUiFromViewModel);
            return;
        }
        if (_vm is null) return;

        ConnectionDot.Fill = _vm.IsSimulatorMode
            ? Brush.Parse("#FF9F0A")
            : (!_vm.IsAdapterConnected ? Brush.Parse("#FF453A") : (_vm.HasSupportedLoggerSelected ? Brush.Parse("#30D158") : Brush.Parse("#FFD60A")));

        UpdateOnboardingVisuals(_vm.IsWaitingForSensor);

        DeviceRomHeader.Text = _vm.SelectedRom?.HexString ?? "";
        DriftText.Text = string.IsNullOrEmpty(_vm.ClockDriftText) ? "—" : _vm.ClockDriftText;
        DriftText.Foreground = Brush.Parse(_vm.IsClockDriftWarning ? "#FF9F0A" : "#E5E5EA");
        if (_vm.IsClockRunningPublic && !string.IsNullOrEmpty(_vm.ClockDriftText))
        {
            InspectorRtcDriftText.IsVisible = true;
            InspectorRtcDriftText.Text = $"({_vm.ClockDriftText})";
            InspectorRtcDriftText.Foreground = Brush.Parse(_vm.IsClockDriftWarning ? "#FF9F0A" : "#98989D");
        }
        else
        {
            InspectorRtcDriftText.IsVisible = false;
        }

        // Collapse Humidity column cleanly for temp-only sensors
        KpiGrid.ColumnDefinitions[1].Width = _vm.SupportsHumidity ? new GridLength(1, GridUnitType.Star) : new GridLength(0);

        if (_vm.RealTimeReading is RealTimeReading rt)
        {
            double t = _vm.TemperatureUnit.ConvertFromCelsius(rt.TemperatureC);
            LiveTempText.Text = $"{t:F2} {_vm.TemperatureUnit.Label()}";
            LiveRhText.Text = $"{rt.HumidityPercent:F1} %RH";
        }

        UpdateChartModeButtonHighlights();
        UpdateWindowButtonHighlights();
        UpdateUnitButtonHighlights();

        string unitLabel = _vm.TemperatureUnit.Label();
        TempKpiTitle.Text = $"Temperature ({unitLabel})";
        LegendTempText.Text = $"Temperature ({unitLabel})";

        if (_vm.MissionData is not MissionData data || _vm.MissionSummary is not MissionSummary summary)
        {
            UpdatePlot(null);
            return;
        }

        var st = data.Status;
        string modelName = st.DeviceModel.DisplayName();
        ClockModelPrefix.Text = $"{modelName}:";

        SyncClockButton.IsVisible = !st.IsMissionActive;
        SyncClockButton.IsEnabled = !st.IsMissionActive;
        HaltClockButton.IsVisible = !st.IsMissionActive;
        HaltClockButton.IsEnabled = !st.IsMissionActive && st.IsOscillatorEnabled;
        ClockLockedPanel.IsVisible = st.IsMissionActive;

        RtcIcon.Data = FindIcon(st.IsOscillatorEnabled ? "IconClock" : "IconPauseCircle");
        RtcIcon.Foreground = Brush.Parse(st.IsOscillatorEnabled ? "#30D158" : "#FF9F0A");
        RtcStateLabel.Text = st.IsOscillatorEnabled ? "RTC Running" : "RTC Halted";
        RtcStateLabel.Foreground = Brush.Parse(st.IsOscillatorEnabled ? "#F2F2F7" : "#FF9F0A");

        if (st.IsMissionActive)
        {
            MissionStateBanner.Background = Brush.Parse("#2430D158");
            MissionStateIcon.Data = FindIcon("IconRecordCircle");
            MissionStateIcon.Foreground = Brush.Parse("#30D158");
            MissionStateTitle.Text = $"LOGGING · {st.SampleRateSeconds}s";
            MissionStateTitle.Foreground = Brush.Parse("#30D158");
        }
        else if (st.IsOscillatorEnabled)
        {
            MissionStateBanner.Background = Brush.Parse("#240A84FF");
            MissionStateIcon.Data = FindIcon("IconClock");
            MissionStateIcon.Foreground = Brush.Parse("#0A84FF");
            MissionStateTitle.Text = "IDLE · RTC Running";
            MissionStateTitle.Foreground = Brush.Parse("#0A84FF");
        }
        else
        {
            MissionStateBanner.Background = Brush.Parse("#24FF9F0A");
            MissionStateIcon.Data = FindIcon("IconPauseCircle");
            MissionStateIcon.Foreground = Brush.Parse("#FF9F0A");
            MissionStateTitle.Text = "IDLE · RTC Halted";
            MissionStateTitle.Foreground = Brush.Parse("#FF9F0A");
        }
        InspectorRtcText.Text = st.IsOscillatorEnabled ? "Running" : "Halted";
        InspectorRtcText.Foreground = Brush.Parse(st.IsOscillatorEnabled ? "#30D158" : "#FF9F0A");

        // KPI Strip + Min-Max / IQR (25-75%) / Mean Distribution Bars
        TempKpiText.Text = summary.TempMean is double tm ? $"{tm:F2}{_vm.TemperatureUnit.Label()}" : "—";
        TempSdText.Text = summary.TempSD is double tsd ? $"± {tsd:F2}" : "";
        TempAlarmPill.IsVisible = summary.TempAlarmBreachCount > 0;
        TempAlarmPillText.Text = $"{summary.TempAlarmBreachCount} alarm";
        if ((summary.TempMin, summary.TempMax) is (double tmin, double tmax))
        {
            TempMinText.Text = $"{tmin:F1}";
            TempMaxText.Text = $"{tmax:F1} {_vm.TemperatureUnit.Label()}";
            UpdateDistributionBar(TempIqrGrid, TempMeanGrid, tmin, summary.TempQ25, summary.TempQ75, summary.TempMean, tmax);
        }
        else
        {
            TempMinText.Text = "No samples";
            TempMaxText.Text = "";
            TempIqrGrid.IsVisible = false;
            TempMeanGrid.IsVisible = false;
        }

        RhKpiText.Text = summary.RhMean is double rm ? $"{rm:F1}%" : "—";
        RhSdText.Text = summary.RhSD is double rsd ? $"± {rsd:F1}" : "";
        if ((summary.RhMin, summary.RhMax) is (double rmin, double rmax))
        {
            RhMinText.Text = $"{rmin:F1}";
            RhMaxText.Text = $"{rmax:F1} %RH";
            UpdateDistributionBar(RhIqrGrid, RhMeanGrid, rmin, summary.RhQ25, summary.RhQ75, summary.RhMean, rmax);
        }
        else
        {
            RhMinText.Text = "No samples";
            RhMaxText.Text = "";
            RhIqrGrid.IsVisible = false;
            RhMeanGrid.IsVisible = false;
        }
        RhAlarmPill.IsVisible = summary.RhAlarmBreachCount > 0;
        RhAlarmPillText.Text = $"{summary.RhAlarmBreachCount} alarm";

        int memCap = new DataLogLayout(st.TempLoggingEnabled, st.HumidityLoggingEnabled, st.TempHighResolution, st.HumidityHighResolution, st.DeviceModel.DataLogCapacityBytes()).CapacitySamples;
        int memPct = memCap > 0 ? (int)Math.Round(Math.Min(1.0, (double)st.SampleCount / memCap) * 100.0) : 0;
        SamplesKpiText.Text = summary.SampleCount.ToString("N0", CultureInfo.InvariantCulture);
        SamplesMemBar.Value = memPct;
        string spanStr = summary.Span is TimeSpan span ? FormatSpan(span) : "0h 0m";
        SamplesSpanText.Text = $"{memPct}% · {st.SampleRateSeconds}s · {spanStr}";

        // Docked Bottom Stats Bar
        var bParts = new List<string>();
        if ((summary.TempMin, summary.TempMax) is (double bTmin, double bTmax))
            bParts.Add($"Temp Min {bTmin:F2} / Max {bTmax:F2} {_vm.TemperatureUnit.Label()}");
        if (_vm.SupportsHumidity && (summary.RhMin, summary.RhMax) is (double bRmin, double bRmax))
            bParts.Add($"RH Min {bRmin:F1} / Max {bRmax:F1}%");
        BottomStatsText.Text = bParts.Count > 0 ? string.Join("  /  ", bParts) : "No samples";
        BottomPointsCountText.Text = $"{summary.SampleCount} pts";

        // QC Notice Banner
        var qcNotes = new List<string>();
        if (summary.NegativeRhCount > 0)
            qcNotes.Add($"{summary.NegativeRhCount} sample(s) < 0 %RH (sensor error / condensation)");
        if (summary.Over100RhCount > 0 && !_vm.LimitSaturationDrift)
            qcNotes.Add($"{summary.Over100RhCount} sample(s) > 100 %RH");
        if (st.RolloverOccurred)
            qcNotes.Add("Memory rollover occurred");
        int totalBreaches = summary.TempAlarmBreachCount + summary.RhAlarmBreachCount;
        if (totalBreaches > 0)
            qcNotes.Add($"{totalBreaches} alarm threshold breach(es)");

        QcNoticeBanner.IsVisible = qcNotes.Count > 0;
        QcNoticeText.Text = qcNotes.Count > 0 ? "QC Notice: " + string.Join(" · ", qcNotes) : "";

        // Battery Estimate Card + Popover
        if (_vm.BatteryEstimate is BatteryEstimate bat)
        {
            double rem = Math.Max(0, Math.Min(100.0, 100.0 - bat.EstimatedUsedPercent));
            string hex = bat.Tier switch
            {
                BatteryHealthTier.Good => "#30D158",
                BatteryHealthTier.Moderate => "#0A84FF",
                BatteryHealthTier.ReplaceSoon => "#FF453A",
                _ => "#30D158"
            };
            string iconKey = bat.Tier switch
            {
                BatteryHealthTier.Good => "IconBattery100",
                BatteryHealthTier.Moderate => "IconBattery50",
                BatteryHealthTier.ReplaceSoon => "IconBattery25",
                _ => "IconBattery100"
            };
            BatteryIcon.Data = FindIcon(iconKey);
            BatteryIcon.Foreground = Brush.Parse(hex);
            BatteryLabel.Text = $"{bat.TierLabel} ({rem:F0}%)";
            BatteryLabel.Foreground = Brush.Parse(hex);
            BatteryCardButton.Background = Brushes.Transparent;
            BatteryCardButton.BorderBrush = Brushes.Transparent;
            BatteryBar.Value = rem;
            BatteryBar.Foreground = Brush.Parse(hex);
            BatterySamplesText.Text = bat.IdleClockWarning
                ? "Clock running while idle (Halt to save)"
                : $"{bat.TotalDeviceSamples} lifetime samples";
            BatterySamplesText.Foreground = Brush.Parse(bat.IdleClockWarning ? "#FF9F0A" : "#98989D");
            BatteryPopoverBudget.Text = $"Lifetime samples: {bat.TotalDeviceSamples} / ~{bat.ReferenceBudgetSamples:N0}";
            BatteryPopoverWear.Text = $"Estimated wear: {bat.EstimatedUsedPercent:F1}%";
        }

        // 3-State Inspector below POWER & CLOCK
        if (!st.IsMissionActive && st.SampleCount == 0)
        {
            InspectorMissionSections.IsVisible = false;
            InspectorEmptyMissionPanel.IsVisible = true;
        }
        else if (st.IsMissionActive)
        {
            InspectorEmptyMissionPanel.IsVisible = false;
            InspectorMissionSections.IsVisible = true;
            InspectorMissionSections.Opacity = 1.0;
            InspectorMissionHeaderTitle.Text = "ACTIVE MISSION";
            InspectorMissionBadge.Background = Brush.Parse("#2630D158");
            InspectorMissionBadgeDot.IsVisible = true;
            InspectorMissionBadgeDot.Fill = Brush.Parse("#30D158");
            InspectorMissionBadgeText.Text = "Recording";
            InspectorMissionBadgeText.Foreground = Brush.Parse("#30D158");
        }
        else
        {
            InspectorEmptyMissionPanel.IsVisible = false;
            InspectorMissionSections.IsVisible = true;
            InspectorMissionSections.Opacity = 0.68;
            InspectorMissionHeaderTitle.Text = "LAST MISSION";
            InspectorMissionBadge.Background = Brush.Parse("#24FF9F0A");
            InspectorMissionBadgeDot.IsVisible = false;
            InspectorMissionBadgeText.Text = "Stopped";
            InspectorMissionBadgeText.Foreground = Brush.Parse("#FF9F0A");
        }

        // Memory Usage Card
        int cap = new DataLogLayout(st.TempLoggingEnabled, st.HumidityLoggingEnabled, st.TempHighResolution, st.HumidityHighResolution, st.DeviceModel.DataLogCapacityBytes()).CapacitySamples;
        double fillFrac = cap > 0 ? Math.Min(1.0, (double)st.SampleCount / cap) : 0.0;
        int fillPct = (int)Math.Round(fillFrac * 100.0);
        MemoryText.Text = $"{st.SampleCount} / {cap} ({fillPct}%)";
        MemoryBar.Value = fillPct;
        MemoryBar.Foreground = Brush.Parse(st.RolloverOccurred ? "#FF453A" : (fillFrac > 0.85 ? "#FF9F0A" : "#0A84FF"));
        int remaining = Math.Max(0, cap - st.SampleCount);
        if (st.IsMissionActive && remaining > 0)
        {
            var remSpan = TimeSpan.FromSeconds(remaining * Math.Max(1, st.SampleRateSeconds));
            MemoryCountdownText.IsVisible = true;
            MemoryCountdownText.Text = $"~{FormatRemaining(remSpan)} {(st.RolloverEnabled ? "until rollover" : "until full")}";
        }
        else
        {
            MemoryCountdownText.IsVisible = false;
        }

        // Timing & Mode Card
        InspectorRate.Text = $"Every {st.SampleRateSeconds}s";
        InspectorStart.Text = st.MissionStartDate?.LocalDateTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) ?? "—";
        InspectorFirstSample.Text = st.FirstSampleTimestamp?.LocalDateTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) ?? "—";
        bool rolloverOn = st.RolloverEnabled || st.RolloverOccurred;
        RolloverOnText.Text = st.RolloverOccurred ? "Occurred" : "On";
        StyleResolutionPill(RolloverOffPill, RolloverOffText, !rolloverOn, activeHex: null);
        StyleResolutionPill(RolloverOnPill, RolloverOnText, rolloverOn, st.RolloverOccurred ? "#FF453A" : null);
        InspectorTrigger.Text = st.SutaEnabled ? (st.IsWaitingForTemperatureAlarm ? "SUTA (Waiting)" : "SUTA") : "Immediate";

        // Channel Resolution Pill Switchers
        if (st.DeviceModel.IsDS1921())
        {
            TempResOffPill.IsVisible = false;
            TempResHighPill.IsVisible = false;
            TempResLowText.Text = st.DeviceModel == ThermochronModel.Ds1921G ? "0.5 °C" : "0.125 °C";
            StyleResolutionPill(TempResLowPill, TempResLowText, isSelected: true, activeHex: null);
        }
        else
        {
            TempResOffPill.IsVisible = true;
            TempResHighPill.IsVisible = true;
            TempResLowText.Text = "0.5 °C";
            TempResHighText.Text = "0.0625 °C";
            StyleResolutionPill(TempResOffPill, TempResOffText, !st.TempLoggingEnabled, activeHex: null);
            StyleResolutionPill(TempResLowPill, TempResLowText, st.TempLoggingEnabled && !st.TempHighResolution, activeHex: null);
            StyleResolutionPill(TempResHighPill, TempResHighText, st.TempLoggingEnabled && st.TempHighResolution, activeHex: null);
        }
        InspectorTempAlarms.Text = FormatAlarms(
            st.TempAlarmLow is double tl ? $"{_vm.TemperatureUnit.ConvertFromCelsius(tl):F0}{_vm.TemperatureUnit.Label()}" : null,
            st.TempAlarmHigh is double th ? $"{_vm.TemperatureUnit.ConvertFromCelsius(th):F0}{_vm.TemperatureUnit.Label()}" : null);
        InspectorTempBreaches.IsVisible = summary.TempAlarmBreachCount > 0;
        InspectorTempBreaches.Text = $"{summary.TempAlarmBreachCount} breach(es)";

        StyleResolutionPill(RhResOffPill, RhResOffText, !st.HumidityLoggingEnabled, activeHex: null);
        StyleResolutionPill(RhResLowPill, RhResLowText, st.HumidityLoggingEnabled && !st.HumidityHighResolution, activeHex: null);
        StyleResolutionPill(RhResHighPill, RhResHighText, st.HumidityLoggingEnabled && st.HumidityHighResolution, activeHex: null);
        InspectorRhAlarms.Text = FormatAlarms(
            st.HumidityAlarmLow is double hl ? $"{hl:F0}%" : null,
            st.HumidityAlarmHigh is double hh ? $"{hh:F0}%" : null);
        InspectorRhBreaches.IsVisible = summary.RhAlarmBreachCount > 0;
        InspectorRhBreaches.Text = $"{summary.RhAlarmBreachCount} breach(es)";

        // Quality Control Card
        QcOver100Text.Text = $"{summary.Over100RhCount} ({(_vm.LimitSaturationDrift ? "clamped" : "raw")})";
        QcNegText.Text = $"{summary.NegativeRhCount}";
        QcNegText.Foreground = Brush.Parse(summary.NegativeRhCount > 0 ? "#FF9F0A" : "#F2F2F7");
        QcSaturationWarning.IsVisible = (summary.RhMax ?? 0) >= 95.0 || summary.NegativeRhCount > 0;

        // Chart title
        ChartTitleText.Text = _vm.SupportsHumidity ? "Temperature & Humidity" : "Temperature";
        UpdatePlot(data);
    }

    private void UpdateChartModeButtonHighlights()
    {
        if (_vm is null) return;
        void StyleMode(Button btn, bool active)
        {
            btn.Background = Brush.Parse(active ? "#0A84FF" : "#00000000");
            btn.Foreground = Brush.Parse(active ? "#FFFFFF" : "#AEAEB2");
        }
        StyleMode(ModeOverlayBtn, _vm.ChartLayoutMode == "Overlay");
        StyleMode(ModeStackedBtn, _vm.ChartLayoutMode == "Stacked");
        StyleMode(ModeTempBtn, _vm.ChartLayoutMode == "Temp");
        StyleMode(ModeRhBtn, _vm.ChartLayoutMode == "RH");
    }

    private void UpdateWindowButtonHighlights()
    {
        if (_vm is null) return;
        void StyleWin(Button btn, bool active)
        {
            btn.Background = Brush.Parse(active ? "#48484C" : "#00000000");
            btn.Foreground = Brush.Parse(active ? "#FFFFFF" : "#AEAEB2");
        }
        StyleWin(WinAllBtn, _vm.TimeWindow == "All");
        StyleWin(Win7dBtn, _vm.TimeWindow == "7d");
        StyleWin(Win24hBtn, _vm.TimeWindow == "24h");
        StyleWin(Win6hBtn, _vm.TimeWindow == "6h");
    }

    private void UpdateUnitButtonHighlights()
    {
        if (_vm is null) return;
        UnitCelsiusBtn.Background = Brush.Parse(_vm.IsCelsius ? "#0A84FF" : "#00000000");
        UnitCelsiusBtn.Foreground = Brush.Parse(_vm.IsCelsius ? "#FFFFFF" : "#AEAEB2");
        UnitFahrenheitBtn.Background = Brush.Parse(_vm.IsFahrenheit ? "#0A84FF" : "#00000000");
        UnitFahrenheitBtn.Foreground = Brush.Parse(_vm.IsFahrenheit ? "#FFFFFF" : "#AEAEB2");
    }

    private static void StylePlotSurface(Plot plt)
    {
        plt.Clear();
        plt.FigureBackground.Color = ScottPlot.Color.FromHex("#323234");
        plt.DataBackground.Color = ScottPlot.Color.FromHex("#1A1A1D");
        plt.Axes.Color(ScottPlot.Color.FromHex("#AEAEB2"));
        plt.Grid.MajorLineColor = ScottPlot.Color.FromHex("#2F2F33");
        plt.Axes.Top.FrameLineStyle.Width = 0;
    }

    private void UpdatePlot(MissionData? data)
    {
        _hoverSamples.Clear();
        _crosshairLine = null;
        _crosshairLineRh = null;
        _hoverTempDot = null;
        _hoverRhDot = null;
        _hoverRhStackedDot = null;
        ResetHoverPill();

        var plt = TelemetryPlot.Plot;
        var pltRh = HumidityStackedPlot.Plot;
        StylePlotSurface(plt);
        StylePlotSurface(pltRh);

        if (_vm is null || data is null || data.Samples.Count == 0)
        {
            HumidityStackedPlot.IsVisible = false;
            TelemetryPlot.Height = 360;
            ChartEmptyOverlay.IsVisible = true;
            if (_vm?.IsDownloadingMission == true)
            {
                ChartEmptyTitle.Text = "Downloading mission data…";
                ChartEmptySubtitle.Text = "Reading stored samples from the connected iButton.";
            }
            else
            {
                ChartEmptyTitle.Text = "No Data Points";
                ChartEmptySubtitle.Text = "Start a mission or refresh to inspect logged measurements.";
            }
            TelemetryPlot.Refresh();
            return;
        }
        ChartEmptyOverlay.IsVisible = false;

        string mode = _vm.SupportsHumidity ? _vm.ChartLayoutMode : "Temp";
        bool isStacked = mode == "Stacked";
        bool showTempOnPrimary = mode is "Overlay" or "Stacked" or "Temp";
        bool showRhOnPrimary = mode is "Overlay" or "RH";

        TelemetryPlot.Height = isStacked ? 210 : 360;
        HumidityStackedPlot.IsVisible = isStacked;
        LegendTemp.IsVisible = showTempOnPrimary;
        LegendRh.IsVisible = _vm.SupportsHumidity && mode != "Temp";

        DateTimeOffset cutoff = _vm.TimeWindow switch
        {
            "7d" => data.Samples[^1].Timestamp.AddDays(-7),
            "24h" => data.Samples[^1].Timestamp.AddHours(-24),
            "6h" => data.Samples[^1].Timestamp.AddHours(-6),
            _ => DateTimeOffset.MinValue
        };

        var evals = _vm.SupportsHumidity
            ? data.EvaluatedHumidityValues(_vm.FactoryHumidityCalibration, _vm.TempCompensatedHumidity, _vm.SaturationDriftCompensated, _vm.LimitSaturationDrift)
            : Array.Empty<HumidityEvaluation?>();

        var xsT = new List<double>();
        var ysT = new List<double>();
        var xsH = new List<double>();
        var ysH = new List<double>();

        for (int i = 0; i < data.Samples.Count; i++)
        {
            var s = data.Samples[i];
            if (s.Timestamp < cutoff) continue;
            double oa = s.Timestamp.LocalDateTime.ToOADate();
            double? tConv = s.CalibratedTemperatureC is double tc ? _vm.TemperatureUnit.ConvertFromCelsius(tc) : null;
            double? rhVal = (i < evals.Count) ? evals[i]?.Value : null;

            _hoverSamples.Add(new HoverSample(oa, s.Timestamp, tConv, rhVal));
            if (tConv is double tv) { xsT.Add(oa); ysT.Add(tv); }
            if (rhVal is double hv) { xsH.Add(oa); ysH.Add(hv); }
        }

        if (showTempOnPrimary && xsT.Count > 0)
        {
            var sigT = plt.Add.Scatter(xsT.ToArray(), ysT.ToArray());
            sigT.Color = ScottPlot.Color.FromHex("#FF453A");
            sigT.LineWidth = 2;
            sigT.MarkerSize = 0;
            plt.Axes.Left.Label.Text = "";
            plt.Axes.Left.TickLabelStyle.ForeColor = ScottPlot.Color.FromHex("#FF453A");

            if (_vm.ShowAlarms && data.Status.TempAlarmLow is double tLow)
            {
                var h = plt.Add.HorizontalLine(_vm.TemperatureUnit.ConvertFromCelsius(tLow));
                h.Color = ScottPlot.Color.FromHex("#88FF453A");
                h.LinePattern = LinePattern.Dashed;
                h.LineWidth = 1;
            }
            if (_vm.ShowAlarms && data.Status.TempAlarmHigh is double tHigh)
            {
                var h = plt.Add.HorizontalLine(_vm.TemperatureUnit.ConvertFromCelsius(tHigh));
                h.Color = ScottPlot.Color.FromHex("#88FF453A");
                h.LinePattern = LinePattern.Dashed;
                h.LineWidth = 1;
            }
        }

        if (showRhOnPrimary && xsH.Count > 0)
        {
            var sigH = plt.Add.Scatter(xsH.ToArray(), ysH.ToArray());
            sigH.Color = ScottPlot.Color.FromHex("#0A84FF");
            sigH.LineWidth = 2;
            sigH.MarkerSize = 0;
            if (mode == "Overlay")
            {
                sigH.Axes.YAxis = plt.Axes.Right;
                plt.Axes.Right.Label.Text = "";
                plt.Axes.Right.TickLabelStyle.ForeColor = ScottPlot.Color.FromHex("#0A84FF");
            }
            else
            {
                plt.Axes.Left.Label.Text = "";
                plt.Axes.Left.TickLabelStyle.ForeColor = ScottPlot.Color.FromHex("#0A84FF");
            }

            if (_vm.ShowAlarms && data.Status.HumidityAlarmLow is double hLow)
            {
                var h = plt.Add.HorizontalLine(hLow);
                h.Color = ScottPlot.Color.FromHex("#880A84FF");
                h.LinePattern = LinePattern.Dashed;
                h.LineWidth = 1;
                if (mode == "Overlay") h.Axes.YAxis = plt.Axes.Right;
            }
            if (_vm.ShowAlarms && data.Status.HumidityAlarmHigh is double hHigh)
            {
                var h = plt.Add.HorizontalLine(hHigh);
                h.Color = ScottPlot.Color.FromHex("#880A84FF");
                h.LinePattern = LinePattern.Dashed;
                h.LineWidth = 1;
                if (mode == "Overlay") h.Axes.YAxis = plt.Axes.Right;
            }
        }

        if (xsT.Count > 0 || xsH.Count > 0)
        {
            plt.Axes.DateTimeTicksBottom();
            plt.Axes.AutoScale();
        }
        _crosshairLine = plt.Add.VerticalLine(0);
        _crosshairLine.IsVisible = false;
        _crosshairLine.Color = ScottPlot.Color.FromHex("#66FFFFFF");
        _crosshairLine.LinePattern = LinePattern.Dashed;
        _crosshairLine.LineWidth = 1;

        if (showTempOnPrimary && xsT.Count > 0)
        {
            _hoverTempDot = plt.Add.Marker(0, 0);
            _hoverTempDot.Shape = MarkerShape.FilledCircle;
            _hoverTempDot.Size = 8;
            _hoverTempDot.Color = ScottPlot.Color.FromHex("#FF453A");
            _hoverTempDot.IsVisible = false;
        }
        if (showRhOnPrimary && xsH.Count > 0)
        {
            _hoverRhDot = plt.Add.Marker(0, 0);
            _hoverRhDot.Shape = MarkerShape.FilledCircle;
            _hoverRhDot.Size = 8;
            _hoverRhDot.Color = ScottPlot.Color.FromHex("#0A84FF");
            _hoverRhDot.IsVisible = false;
            if (mode == "Overlay") _hoverRhDot.Axes.YAxis = plt.Axes.Right;
        }
        TelemetryPlot.Refresh();

        if (isStacked && xsH.Count > 0)
        {
            var sigH2 = pltRh.Add.Scatter(xsH.ToArray(), ysH.ToArray());
            sigH2.Color = ScottPlot.Color.FromHex("#0A84FF");
            sigH2.LineWidth = 2;
            sigH2.MarkerSize = 0;
            pltRh.Axes.Left.Label.Text = "";
            pltRh.Axes.Left.TickLabelStyle.ForeColor = ScottPlot.Color.FromHex("#0A84FF");
            pltRh.Axes.DateTimeTicksBottom();
            pltRh.Axes.AutoScale();
            _crosshairLineRh = pltRh.Add.VerticalLine(0);
            _crosshairLineRh.IsVisible = false;
            _crosshairLineRh.Color = ScottPlot.Color.FromHex("#66FFFFFF");
            _crosshairLineRh.LinePattern = LinePattern.Dashed;
            _crosshairLineRh.LineWidth = 1;
            _hoverRhStackedDot = pltRh.Add.Marker(0, 0);
            _hoverRhStackedDot.Shape = MarkerShape.FilledCircle;
            _hoverRhStackedDot.Size = 8;
            _hoverRhStackedDot.Color = ScottPlot.Color.FromHex("#0A84FF");
            _hoverRhStackedDot.IsVisible = false;
            HumidityStackedPlot.Refresh();
        }
    }

    private void ResetHoverPill()
    {
        HoverPillBorder.IsVisible = false;
        HoverHintText.IsVisible = true;
    }

    private void OnPlotPointerMoved(object? sender, PointerEventArgs e)
    {
        if (_vm is null || _hoverSamples.Count == 0 || sender is not ScottPlot.Avalonia.AvaPlot plotCtrl) return;
        var pos = e.GetPosition(plotCtrl);
        double scale = TopLevel.GetTopLevel(this)?.RenderScaling ?? 1.0;
        var pixel = new Pixel((float)(pos.X * scale), (float)(pos.Y * scale));
        var coords = plotCtrl.Plot.GetCoordinates(pixel);

        // Binary search nearest sample
        int lo = 0, hi = _hoverSamples.Count - 1;
        while (lo < hi)
        {
            int mid = (lo + hi) / 2;
            if (_hoverSamples[mid].OaDate < coords.X) lo = mid + 1;
            else hi = mid;
        }
        if (lo > 0 && Math.Abs(_hoverSamples[lo - 1].OaDate - coords.X) <= Math.Abs(_hoverSamples[lo].OaDate - coords.X))
            lo--;

        var hs = _hoverSamples[lo];
        string unit = _vm.TemperatureUnit.Label();
        HoverTimestampText.Text = hs.Timestamp.LocalDateTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);

        bool hasTemp = hs.Temp is not null;
        HoverTempSep.IsVisible = hasTemp;
        HoverTempText.IsVisible = hasTemp;
        if (hs.Temp is double tv) HoverTempText.Text = $"{tv.ToString("F2", CultureInfo.InvariantCulture)}{unit}";

        bool hasRh = _vm.SupportsHumidity && hs.Rh is not null;
        HoverRhSep.IsVisible = hasRh;
        HoverRhText.IsVisible = hasRh;
        if (hasRh && hs.Rh is double rhv) HoverRhText.Text = $"{rhv.ToString("F1", CultureInfo.InvariantCulture)}%RH";

        HoverHintText.IsVisible = false;
        HoverPillBorder.IsVisible = true;

        if (_crosshairLine is not null)
        {
            _crosshairLine.X = hs.OaDate;
            _crosshairLine.IsVisible = true;
        }
        if (_hoverTempDot is not null)
        {
            if (hs.Temp is double td) { _hoverTempDot.X = hs.OaDate; _hoverTempDot.Y = td; _hoverTempDot.IsVisible = true; }
            else _hoverTempDot.IsVisible = false;
        }
        if (_hoverRhDot is not null)
        {
            if (hs.Rh is double rd) { _hoverRhDot.X = hs.OaDate; _hoverRhDot.Y = rd; _hoverRhDot.IsVisible = true; }
            else _hoverRhDot.IsVisible = false;
        }
        TelemetryPlot.Refresh();

        if (HumidityStackedPlot.IsVisible)
        {
            if (_crosshairLineRh is not null) { _crosshairLineRh.X = hs.OaDate; _crosshairLineRh.IsVisible = true; }
            if (_hoverRhStackedDot is not null)
            {
                if (hs.Rh is double rsd) { _hoverRhStackedDot.X = hs.OaDate; _hoverRhStackedDot.Y = rsd; _hoverRhStackedDot.IsVisible = true; }
                else _hoverRhStackedDot.IsVisible = false;
            }
            HumidityStackedPlot.Refresh();
        }
    }

    private void OnPlotPointerExited(object? sender, PointerEventArgs e)
    {
        ResetHoverPill();
        if (_crosshairLine is not null) _crosshairLine.IsVisible = false;
        if (_hoverTempDot is not null) _hoverTempDot.IsVisible = false;
        if (_hoverRhDot is not null) _hoverRhDot.IsVisible = false;
        TelemetryPlot.Refresh();
        if (HumidityStackedPlot.IsVisible)
        {
            if (_crosshairLineRh is not null) _crosshairLineRh.IsVisible = false;
            if (_hoverRhStackedDot is not null) _hoverRhStackedDot.IsVisible = false;
            HumidityStackedPlot.Refresh();
        }
    }

    private void OnSelectDeviceClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is null || sender is not Button btn) return;
        if (btn.Tag is DeviceListItem item) _vm.SelectedRom = item.Rom;
        else if (btn.Tag is RomAddress rom) _vm.SelectedRom = rom;
    }

    private async void OnRenameSensorClick(object? sender, RoutedEventArgs e)
    {
        if (_vm?.SelectedRom is not RomAddress rom) return;
        var box = new TextBox { Text = _vm.GetAlias(rom) ?? "", Watermark = "e.g. Lab Fridge A", Width = 280 };
        var dlg = new Window
        {
            Title = "Rename Sensor",
            Width = 340,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            CanResize = false,
            Background = Brush.Parse("#28282A")
        };
        var saveBtn = new Button { Content = "Save", Background = Brush.Parse("#0A84FF"), Foreground = Brushes.White, Padding = new Thickness(12, 5) };
        var cancelBtn = new Button { Content = "Cancel", Padding = new Thickness(12, 5) };
        saveBtn.Click += (_, _) => { _vm.SetAlias(box.Text, rom); dlg.Close(); };
        cancelBtn.Click += (_, _) => dlg.Close();
        dlg.Content = new StackPanel
        {
            Margin = new Thickness(18),
            Spacing = 12,
            Children =
            {
                new TextBlock { Text = $"Set a custom label for {rom.HexString}.", FontSize = 12, Foreground = Brush.Parse("#AEAEB2"), TextWrapping = TextWrapping.Wrap },
                box,
                new StackPanel { Orientation = Avalonia.Layout.Orientation.Horizontal, Spacing = 8, HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Right, Children = { cancelBtn, saveBtn } }
            }
        };
        await dlg.ShowDialog(this);
    }

    private async void OnCopyRomClick(object? sender, RoutedEventArgs e)
    {
        if (_vm?.SelectedRom is not RomAddress rom) return;
        try
        {
            var clip = TopLevel.GetTopLevel(this)?.Clipboard;
            if (clip is not null) await clip.SetTextAsync(rom.HexString);
            _vm.ShowStatus($"Copied ROM {rom.HexString}");
        }
        catch { }
    }

    private void OnClearAliasClick(object? sender, RoutedEventArgs e)
    {
        if (_vm?.SelectedRom is not RomAddress rom) return;
        _vm.SetAlias(null, rom);
        _vm.ShowStatus("Cleared sensor alias.");
    }

    private async void OnCopyChartClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is null) return;
        try
        {
            byte[] png = TelemetryPlot.Plot.GetImageBytes(1200, 600, ScottPlot.ImageFormat.Png);
            var clip = TopLevel.GetTopLevel(this)?.Clipboard;
            if (clip is not null)
            {
                var data = new DataObject();
                data.Set("PNG", png);
                await clip.SetDataObjectAsync(data);
            }
            _vm.ShowStatus("Copied chart image to clipboard.");
        }
        catch (Exception ex)
        {
            _vm.ErrorMessage = $"Could not copy chart: {ex.Message}";
        }
    }

    private void OnEnableSimulatorClick(object? sender, RoutedEventArgs e)
    {
#if DEBUG
        if (_vm is not null) _vm.IsSimulatorMode = true;
#endif
    }

    private void OnToggleInspectorClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is not null) _vm.ShowInspector = !_vm.ShowInspector;
    }

    private void OnChartModeClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is not null && sender is Button { Tag: string mode })
            _vm.ChartLayoutMode = mode;
    }

    private void OnAlarmsToggleClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is not null) UpdatePlot(_vm.MissionData);
    }

    private void OnWindowFilterClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is not null && sender is Button { Tag: string win })
            _vm.TimeWindow = win;
    }

    private void OnOpenLiveCheckClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is not null && _vm.RealTimeReading is null && !_vm.IsBusy)
            _ = _vm.PerformForcedConversionAsync();
    }

    private async void OnOpenNewMissionClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is null) return;
        if (_vm.MissionData?.Status.SampleCount > 0)
        {
            bool confirmed = false;
            var dlg = new Window
            {
                Title = "Overwrite Active / Existing Mission?",
                Width = 420,
                SizeToContent = SizeToContent.Height,
                WindowStartupLocation = WindowStartupLocation.CenterOwner,
                CanResize = false,
                Background = Brush.Parse("#28282A")
            };
            var cancelBtn = new Button { Content = "Cancel", Padding = new Thickness(12, 5) };
            var continueBtn = new Button { Content = "Continue", Background = Brush.Parse("#FF453A"), Foreground = Brushes.White, Padding = new Thickness(12, 5) };
            cancelBtn.Click += (_, _) => dlg.Close();
            continueBtn.Click += (_, _) => { confirmed = true; dlg.Close(); };
            dlg.Content = new StackPanel
            {
                Margin = new Thickness(18),
                Spacing = 12,
                Children =
                {
                    new TextBlock
                    {
                        Text = $"Starting a new mission will stop any active mission and clear all stored readings in the {_vm.SelectedDeviceModel.DisplayName()}. Make sure you have exported your data first.",
                        FontSize = 12, Foreground = Brush.Parse("#AEAEB2"), TextWrapping = TextWrapping.Wrap
                    },
                    new StackPanel { Orientation = Avalonia.Layout.Orientation.Horizontal, Spacing = 8, HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Right, Children = { cancelBtn, continueBtn } }
                }
            };
            await dlg.ShowDialog(this);
            if (!confirmed) return;
        }
        var win = new NewMissionWindow(_vm);
        await win.ShowDialog(this);
    }

    private async void OnOpenDiagnosticsClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is null) return;
        var win = new HardwareDiagnosticsWindow(_vm);
        await win.ShowDialog(this);
    }

    private async void OnLoadDiagnosticDumpClick(object? sender, RoutedEventArgs e)
    {
#if DEBUG
        if (_vm is null) return;
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            AllowMultiple = false,
            FileTypeFilter = new[] { new FilePickerFileType("Diagnostic Report JSON") { Patterns = new[] { "*.json" } } }
        });
        if (files.Count > 0)
            await _vm.LoadDiagnosticDumpAsync(files[0].Path.LocalPath);
#endif
    }

    private async void OnOpenDownloadAndRestartClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is null) return;
        var win = new DownloadAndRestartWindow(_vm);
        await win.ShowDialog(this);
    }

    private async void OnExportTempCsvClick(object? sender, RoutedEventArgs e) => await ExportFileAsync("temperature", ".csv");
    private async void OnExportHumCsvClick(object? sender, RoutedEventArgs e) => await ExportFileAsync("humidity", ".csv");
    private async void OnExportCombinedCsvClick(object? sender, RoutedEventArgs e) => await ExportFileAsync("combined", ".csv");
    private async void OnExportXlsxClick(object? sender, RoutedEventArgs e) => await ExportFileAsync("template", ".xlsx");

    private async Task ExportFileAsync(string kind, string ext)
    {
        if (_vm?.MissionData is not MissionData data) return;
        var file = await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
        {
            SuggestedFileName = $"{data.Status.DeviceModel.DisplayName()}_{data.Rom.HexString}_{kind}{ext}",
            DefaultExtension = ext.TrimStart('.')
        });
        if (file is null) return;

        await using var stream = await file.OpenWriteAsync();
        if (ext == ".xlsx")
        {
            byte[] bytes = XlsxTemplateExporter.ExportTemplateWorkbook(data, _vm.TemperatureUnit, _vm.FactoryHumidityCalibration, _vm.TempCompensatedHumidity, _vm.SaturationDriftCompensated, _vm.LimitSaturationDrift);
            await stream.WriteAsync(bytes);
        }
        else
        {
            string csv = kind switch
            {
                "humidity" => CsvExporter.ExportHumidityCsv(data, _vm.FactoryHumidityCalibration, _vm.TempCompensatedHumidity, _vm.SaturationDriftCompensated, _vm.LimitSaturationDrift),
                "combined" => CsvExporter.ExportCombinedCsv(data, _vm.TemperatureUnit, _vm.FactoryHumidityCalibration, _vm.TempCompensatedHumidity, _vm.SaturationDriftCompensated, _vm.LimitSaturationDrift),
                _ => CsvExporter.ExportTemperatureCsv(data, _vm.TemperatureUnit)
            };
            using var writer = new StreamWriter(stream);
            await writer.WriteAsync(csv);
        }
        _vm.ShowStatus($"Exported {file.Name}");
    }

    private static string FormatSpan(TimeSpan span)
    {
        int totalHours = (int)span.TotalHours;
        int days = totalHours / 24;
        int hours = totalHours % 24;
        return days > 0 ? $"{days}d {hours}h" : $"{hours}h {span.Minutes}m";
    }

    private static string FormatRemaining(TimeSpan span)
    {
        if (span.Days > 0) return $"{span.Days}d {span.Hours}h";
        if (span.Hours > 0) return $"{span.Hours}h {span.Minutes}m";
        return $"{span.Minutes}m";
    }

    private static string FormatAlarms(string? low, string? high) => (low, high) switch
    {
        (null, null) => "Disabled",
        (string l, string h) => $"{l} .. {h}",
        (string l, null) => $"Low {l}",
        (null, string h) => $"High {h}"
    };
}
