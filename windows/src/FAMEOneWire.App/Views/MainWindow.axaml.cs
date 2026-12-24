using System.ComponentModel;
using System.Globalization;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using FAMEOneWire.App.ViewModels;
using FAMEOneWire.Core.Bus;
using FAMEOneWire.Core.Devices;
using FAMEOneWire.Core.Export;
using ScottPlot;

namespace FAMEOneWire.App.Views;

public partial class MainWindow : Window
{
    private MainWindowViewModel? _vm;

    public MainWindow()
    {
        InitializeComponent();
#if !DEBUG
        SimulatorToggle.IsVisible = false;
        EmptySimButton.IsVisible = false;
#endif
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
            or nameof(MainWindowViewModel.HasSupportedLoggerSelected)
            or nameof(MainWindowViewModel.TimeWindow)
            or nameof(MainWindowViewModel.RealTimeReading))
        {
            RefreshUiFromViewModel();
        }
    }

    private void RefreshUiFromViewModel()
    {
        if (!Dispatcher.UIThread.CheckAccess())
        {
            Dispatcher.UIThread.Post(RefreshUiFromViewModel);
            return;
        }
        if (_vm is null) return;

        ConnectionDot.Fill = _vm.IsSimulatorMode
            ? Brushes.Orange
            : (!_vm.IsAdapterConnected ? Brushes.Red : (_vm.HasSupportedLoggerSelected ? Brushes.LimeGreen : Brushes.Gold));

        DeviceRomHeader.Text = _vm.SelectedRom?.HexString ?? "";

        if (_vm.RealTimeReading is RealTimeReading rt)
        {
            double t = _vm.TemperatureUnit.ConvertFromCelsius(rt.TemperatureC);
            LiveTempText.Text = $"{t:F2} {_vm.TemperatureUnit.Label()}";
            LiveRhText.Text = $"{rt.HumidityPercent:F1} %RH";
        }

        if (_vm.MissionData is not MissionData data || _vm.MissionSummary is not MissionSummary summary)
        {
            UpdatePlot(null);
            return;
        }

        var st = data.Status;
        StopButton.IsEnabled = st.IsMissionActive;
        SyncClockButton.IsVisible = !st.IsMissionActive;
        SyncClockButton.IsEnabled = !st.IsMissionActive;
        HaltClockButton.IsVisible = !st.IsMissionActive;
        HaltClockButton.IsEnabled = !st.IsMissionActive && st.IsOscillatorEnabled;
        ClockLockedLabel.IsVisible = st.IsMissionActive;

        RtcStateLabel.Text = st.IsOscillatorEnabled ? "● RTC Running" : "⏸ RTC Halted";
        RtcStateLabel.Foreground = st.IsOscillatorEnabled ? Brushes.LimeGreen : Brushes.Orange;

        if (st.IsMissionActive)
        {
            MissionStateBanner.Background = new SolidColorBrush(Avalonia.Media.Color.Parse("#183222"));
            MissionStateBannerText.Text = $"● Logging Active — Recording Live · Every {st.SampleRateSeconds}s";
            MissionStateBannerText.Foreground = new SolidColorBrush(Avalonia.Media.Color.Parse("#30D158"));
        }
        else
        {
            MissionStateBanner.Background = new SolidColorBrush(Avalonia.Media.Color.Parse("#382818"));
            MissionStateBannerText.Text = $"⏸ Mission Stopped — Viewing Stored Data · This {st.DeviceModel.DisplayName()} is not recording.";
            MissionStateBannerText.Foreground = new SolidColorBrush(Avalonia.Media.Color.Parse("#FF9F0A"));
        }

        TempKpiText.Text = summary.TempMean is double tm ? $"{tm:F2}{_vm.TemperatureUnit.Label()}" : "—";
        TempRangeText.Text = (summary.TempMin, summary.TempMax) is (double tmin, double tmax)
            ? $"Min {tmin:F2} · Max {tmax:F2}" : "No samples";

        RhKpiText.Text = summary.RhMean is double rm ? $"{rm:F1}%" : "—";
        RhRangeText.Text = (summary.RhMin, summary.RhMax) is (double rmin, double rmax)
            ? $"Min {rmin:F1} · Max {rmax:F1}" : "No samples";

        SamplesKpiText.Text = $"{summary.SampleCount}";
        SamplesSpanText.Text = $"Rate {st.SampleRateSeconds}s";

        if (_vm.BatteryEstimate is BatteryEstimate bat)
        {
            double rem = Math.Max(0, 100.0 - bat.EstimatedUsedPercent);
            BatteryLabel.Text = $"{bat.TierLabel} ({rem:F0}%)";
            BatteryBar.Value = rem;
            BatterySamplesText.Text = $"{bat.TotalDeviceSamples} lifetime samples";
        }

        int cap = new DataLogLayout(st.TempLoggingEnabled, st.HumidityLoggingEnabled, st.TempHighResolution, st.HumidityHighResolution, st.DeviceModel.DataLogCapacityBytes()).CapacitySamples;
        MemoryText.Text = $"{st.SampleCount} / {cap}";
        MemoryBar.Value = cap > 0 ? Math.Min(100, (double)st.SampleCount / cap * 100.0) : 0;

        InspectorRate.Text = $"Sample Rate: Every {st.SampleRateSeconds}s";
        InspectorStart.Text = $"Mission Start: {(st.MissionStartDate?.LocalDateTime.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture) ?? "—")}";
        InspectorRollover.Text = $"Rollover: {(st.RolloverEnabled ? "On" : "Off")}";
        InspectorTrigger.Text = $"Trigger: {(st.SutaEnabled ? "SUTA" : "Immediate")}";
        InspectorTempRes.Text = st.DeviceModel.IsDS1921()
            ? (st.DeviceModel == ThermochronModel.Ds1921G ? "Temp Res: 0.5 °C · 8-bit" : "Temp Res: 0.125 °C · 8-bit")
            : (st.TempHighResolution ? "Temp Res: 0.0625 °C" : "Temp Res: 0.5 °C");
        InspectorRhRes.Text = st.HumidityHighResolution ? "Humidity Res: 0.04 %RH" : "Humidity Res: 0.6 %RH";

        UpdatePlot(data);
    }

    private void UpdatePlot(MissionData? data)
    {
        var plt = TelemetryPlot.Plot;
        plt.Clear();
        plt.FigureBackground.Color = ScottPlot.Color.FromHex("#28282A");
        plt.DataBackground.Color = ScottPlot.Color.FromHex("#28282A");
        plt.Axes.Color(ScottPlot.Color.FromHex("#AEAEB2"));
        plt.Grid.MajorLineColor = ScottPlot.Color.FromHex("#3A3A3D");

        if (data is null || data.Samples.Count == 0 || _vm is null)
        {
            TelemetryPlot.Refresh();
            return;
        }

        DateTimeOffset cutoff = _vm.TimeWindow switch
        {
            "7d" => data.Samples[^1].Timestamp.AddDays(-7),
            "24h" => data.Samples[^1].Timestamp.AddHours(-24),
            "6h" => data.Samples[^1].Timestamp.AddHours(-6),
            _ => DateTimeOffset.MinValue
        };

        var filtered = data.Samples.Where(s => s.Timestamp >= cutoff).ToList();
        var xs = new List<double>();
        var ysT = new List<double>();
        foreach (var s in filtered)
        {
            if (s.CalibratedTemperatureC is double tc)
            {
                xs.Add(s.Timestamp.LocalDateTime.ToOADate());
                ysT.Add(_vm.TemperatureUnit.ConvertFromCelsius(tc));
            }
        }

        if (xs.Count > 0)
        {
            var sigT = plt.Add.Scatter(xs.ToArray(), ysT.ToArray());
            sigT.Color = ScottPlot.Color.FromHex("#FF453A");
            sigT.LineWidth = 2;
            sigT.MarkerSize = 0;
            sigT.LegendText = $"Temperature ({_vm.TemperatureUnit.Label()})";
        }

        if (data.Status.DeviceModel.SupportsHumidity())
        {
            var evals = data.EvaluatedHumidityValues(_vm.FactoryHumidityCalibration, _vm.TempCompensatedHumidity, _vm.SaturationDriftCompensated, _vm.LimitSaturationDrift);
            var xsH = new List<double>();
            var ysH = new List<double>();
            for (int i = 0; i < data.Samples.Count; i++)
            {
                if (data.Samples[i].Timestamp >= cutoff && evals[i]?.Value is double rh)
                {
                    xsH.Add(data.Samples[i].Timestamp.LocalDateTime.ToOADate());
                    ysH.Add(rh);
                }
            }
            if (xsH.Count > 0)
            {
                var sigH = plt.Add.Scatter(xsH.ToArray(), ysH.ToArray());
                sigH.Color = ScottPlot.Color.FromHex("#0A84FF");
                sigH.LineWidth = 2;
                sigH.MarkerSize = 0;
                sigH.Axes.YAxis = plt.Axes.Right;
                sigH.LegendText = "Humidity (%RH)";
            }
        }

        plt.Axes.DateTimeTicksBottom();
        plt.Axes.AutoScale();
        TelemetryPlot.Refresh();
    }

    private void OnSelectDeviceClick(object? sender, RoutedEventArgs e)
    {
        if (_vm is not null && sender is Button { Tag: RomAddress rom })
            _vm.SelectedRom = rom;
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
        var win = new NewMissionWindow(_vm);
        await win.ShowDialog(this);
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
}
