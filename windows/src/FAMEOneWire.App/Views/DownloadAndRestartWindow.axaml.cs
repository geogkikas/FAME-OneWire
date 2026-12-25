using System.Globalization;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using FAMEOneWire.App.Services;
using FAMEOneWire.App.ViewModels;
using FAMEOneWire.Core.Devices;
using FAMEOneWire.Core.Export;

namespace FAMEOneWire.App.Views;

public partial class DownloadAndRestartWindow : Window
{
    private readonly MainWindowViewModel _vm;
    private readonly List<StudyPreset> _presets;
    private MissionConfig _config = new();
    private string _folderPath = "";
    private bool _suppress;

    public DownloadAndRestartWindow() : this(new MainWindowViewModel()) { }

    public DownloadAndRestartWindow(MainWindowViewModel vm)
    {
        _vm = vm;
        _presets = vm.StudyPresets.ToList();
        InitializeComponent();
        WindowsTitleBarHelper.ApplyDarkTitleBar(this);

        _folderPath = vm.Settings.LastExportFolderPath;
        FolderText.Text = string.IsNullOrEmpty(_folderPath) ? "No folder selected" : _folderPath;
        ParticipantIdBox.Text = vm.Settings.LastParticipantId;

        ModelPillText.Text = vm.SelectedDeviceModel.DisplayName();
        HumCsvCheck.IsVisible = vm.SupportsHumidity;
        CombinedCsvCheck.IsVisible = vm.SupportsHumidity;
        HumResRow.IsVisible = vm.SupportsHumidity;
        if (vm.IsDS1921) Quick30sBtn.IsVisible = false;

        _suppress = true;
        PresetCombo.Items.Add("Custom");
        foreach (var p in _presets) PresetCombo.Items.Add(p.Name);

        TempResCombo.Items.Add("0.5 °C (8-bit)");
        TempResCombo.Items.Add(vm.IsDS1925 ? "0.0625 °C (16-bit)" : "0.0625 °C (11-bit)");
        if (vm.IsDS1921) TempResCombo.IsEnabled = false;

        HumResCombo.Items.Add("0.6 %RH (8-bit)");
        HumResCombo.Items.Add("0.04 %RH (12-bit)");

        if (_presets.Count > 0)
        {
            PresetCombo.SelectedIndex = 1;
            _config = _presets[0].Config with { };
        }
        else
        {
            PresetCombo.SelectedIndex = 0;
        }
        _suppress = false;

        ApplyConfigToUi();
        UpdatePreviewAndSummary();
    }

    private void ApplyConfigToUi()
    {
        _suppress = true;
        SampleRateBox.Text = _config.SampleRateSeconds.ToString(CultureInfo.InvariantCulture);
        RolloverToggle.IsChecked = _config.EnableRollover;
        TempResCombo.SelectedIndex = _config.TemperatureResolution == SensorResolution.High11Or12Bit ? 1 : 0;
        HumResCombo.SelectedIndex = _config.HumidityResolution == SensorResolution.High11Or12Bit ? 1 : 0;
        _suppress = false;
    }

    private async void OnChooseFolderClick(object? sender, RoutedEventArgs e)
    {
        var folders = await StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions { AllowMultiple = false });
        if (folders.Count > 0)
        {
            _folderPath = folders[0].Path.LocalPath;
            FolderText.Text = _folderPath;
            UpdatePreviewAndSummary();
        }
    }

    private void OnPresetChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppress) return;
        int idx = PresetCombo.SelectedIndex;
        if (idx > 0 && idx - 1 < _presets.Count)
        {
            _config = _presets[idx - 1].Config with { };
            ApplyConfigToUi();
        }
        UpdatePreviewAndSummary();
    }

    private void OnQuickRateClick(object? sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string raw } && int.TryParse(raw, NumberStyles.Integer, CultureInfo.InvariantCulture, out int sec))
        {
            SampleRateBox.Text = sec.ToString(CultureInfo.InvariantCulture);
            HandleConfigChanged();
        }
    }

    private void OnConfigChanged(object? sender, RoutedEventArgs e) => HandleConfigChanged();
    private void OnConfigChanged(object? sender, TextChangedEventArgs e) => HandleConfigChanged();
    private void OnConfigChanged(object? sender, SelectionChangedEventArgs e) => HandleConfigChanged();

    private void HandleConfigChanged()
    {
        if (_suppress) return;
        if (int.TryParse(SampleRateBox.Text, NumberStyles.Integer, CultureInfo.InvariantCulture, out int r)) _config.SampleRateSeconds = Math.Max(1, r);
        _config.EnableRollover = RolloverToggle.IsChecked ?? false;
        _config.TemperatureResolution = TempResCombo.SelectedIndex == 1 ? SensorResolution.High11Or12Bit : SensorResolution.Low8Bit;
        _config.HumidityResolution = HumResCombo.SelectedIndex == 1 ? SensorResolution.High11Or12Bit : SensorResolution.Low8Bit;

        if (PresetCombo.SelectedIndex > 0 && _presets[PresetCombo.SelectedIndex - 1].Config != _config)
        {
            _suppress = true;
            PresetCombo.SelectedIndex = 0;
            _suppress = false;
        }
        UpdatePreviewAndSummary();
    }

    private void OnInputsChanged(object? sender, RoutedEventArgs e) => UpdatePreviewAndSummary();
    private void OnInputsChanged(object? sender, TextChangedEventArgs e) => UpdatePreviewAndSummary();

    private void UpdatePreviewAndSummary()
    {
        var names = new List<string>();
        string pid = ParticipantIdBox.Text ?? "";
        if (_vm.MissionData is MissionData data)
        {
            if (TempCsvCheck.IsChecked == true) names.Add("• " + CsvExporter.SuggestedStudyFilename(pid, null, "TEMP", data));
            if (_vm.SupportsHumidity && HumCsvCheck.IsChecked == true) names.Add("• " + CsvExporter.SuggestedStudyFilename(pid, null, "HUM", data));
            if (_vm.SupportsHumidity && CombinedCsvCheck.IsChecked == true) names.Add("• " + CsvExporter.SuggestedStudyFilename(pid, null, "COMBINED", data));
            if (XlsxCheck.IsChecked == true) names.Add("• " + XlsxTemplateExporter.SuggestedTemplateFilename(pid, null, data));
        }

        PreviewText.Text = names.Count > 0 ? string.Join("\n", names) : "No export format selected";
        bool ready = !string.IsNullOrWhiteSpace(_folderPath) && names.Count > 0;
        RunBtn.IsEnabled = ready;
        Step1StatusText.Text = ready ? "Ready" : (string.IsNullOrWhiteSpace(_folderPath) ? "Select folder" : "Select format");
        Step1StatusText.Foreground = Brush.Parse(ready ? "#30D158" : "#FF9F0A");
        Step1StatusPill.Background = Brush.Parse(ready ? "#183222" : "#382818");

        var model = _vm.SelectedDeviceModel;
        int cap = _config.MaxSamples(model);
        TimeSpan dur = _config.MaxDuration(model);
        string rollover = _config.EnableRollover ? "Rollover On" : "Stop Full";
        string endsAt = DateTimeOffset.Now.Add(dur).LocalDateTime.ToString("dd MMM yyyy HH:mm", CultureInfo.InvariantCulture);
        CapacitySummaryText.Text = $"{cap} samples  |  {MissionConfig.FormatDuration(dur)}  |  {rollover}  |  Ends ~ {endsAt}";
    }

    private void OnCancelClick(object? sender, RoutedEventArgs e) => Close();

    private async void OnRunClick(object? sender, RoutedEventArgs e)
    {
        RunBtn.IsEnabled = false;
        StatusText.IsVisible = false;
        ProgressPanel.IsVisible = true;
        ProgressStageText.Text = "1/3 Downloading mission data…";

        try
        {
            await _vm.DownloadAndRestartMissionAsync(
                _folderPath,
                ParticipantIdBox.Text ?? "",
                TempCsvCheck.IsChecked == true,
                HumCsvCheck.IsChecked == true,
                CombinedCsvCheck.IsChecked == true,
                XlsxCheck.IsChecked == true,
                _config,
                stage => Dispatcher.UIThread.Post(() =>
                {
                    ProgressStageText.Text = stage switch
                    {
                        1 => "1/3 Downloading mission data…",
                        2 => "2/3 Saving & verifying files…",
                        3 => "3/3 Starting next mission…",
                        _ => "Working…"
                    };
                }));
            Close();
        }
        catch (Exception ex)
        {
            ProgressPanel.IsVisible = false;
            StatusText.Text = ex.Message;
            StatusText.IsVisible = true;
            RunBtn.IsEnabled = true;
        }
    }
}
