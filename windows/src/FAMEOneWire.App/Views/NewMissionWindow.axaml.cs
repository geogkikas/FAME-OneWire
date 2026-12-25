using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using FAMEOneWire.App.Services;
using FAMEOneWire.App.ViewModels;
using FAMEOneWire.Core.Devices;

namespace FAMEOneWire.App.Views;

public partial class NewMissionWindow : Window
{
    private readonly MainWindowViewModel _vm;
    private readonly List<StudyPreset> _presets;
    private MissionConfig _config = new();
    private bool _suppressEvents;

    public NewMissionWindow() : this(new MainWindowViewModel()) { }

    public NewMissionWindow(MainWindowViewModel vm)
    {
        _vm = vm;
        _presets = vm.StudyPresets.ToList();
        InitializeComponent();
        WindowsTitleBarHelper.ApplyDarkTitleBar(this);

        var model = vm.SelectedDeviceModel;
        SubtitleText.Text = $"Configure logging parameters for {model.DisplayName()}";
        HumidityCard.IsVisible = vm.SupportsHumidity;
        if (vm.IsDS1921)
        {
            Quick30sBtn.IsVisible = false;
            OneSecondCheck.IsVisible = false;
            EnableTempCheck.IsVisible = false;
            SutaToggle.IsVisible = false;
        }

        _suppressEvents = true;
        PresetCombo.Items.Add("Custom");
        foreach (var p in _presets) PresetCombo.Items.Add(p.Name);
        PresetCombo.SelectedIndex = 0;

        TempResCombo.Items.Add("0.5 °C (8-bit)");
        TempResCombo.Items.Add(vm.IsDS1925 ? "0.0625 °C (16-bit)" : "0.0625 °C (11-bit)");
        TempResCombo.SelectedIndex = 0;
        if (vm.IsDS1921) TempResCombo.IsEnabled = false;

        HumResCombo.Items.Add("0.6 %RH (8-bit)");
        HumResCombo.Items.Add("0.04 %RH (12-bit)");
        HumResCombo.SelectedIndex = 0;
        _suppressEvents = false;

        UpdateAlarmInputEnabled();
        UpdateSummaryAndValidation();
    }

    private void OnPresetChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppressEvents) return;
        int idx = PresetCombo.SelectedIndex;
        SavePresetButton.IsVisible = idx == 0;
        DeletePresetButton.IsVisible = idx > 0 && _presets.Count > 1;
        if (idx > 0 && idx - 1 < _presets.Count)
        {
            _config = _presets[idx - 1].Config with { };
            ApplyConfigToUi();
        }
    }

    private void ApplyConfigToUi()
    {
        _suppressEvents = true;
        SampleRateBox.Text = _config.SampleRateSeconds.ToString(CultureInfo.InvariantCulture);
        StartDelayBox.Text = _config.StartDelayMinutes.ToString(CultureInfo.InvariantCulture);
        RolloverToggle.IsChecked = _config.EnableRollover;
        OneSecondCheck.IsChecked = _config.UseOneSecondTest;
        EnableTempCheck.IsChecked = _config.EnableTemperature;
        EnableHumCheck.IsChecked = _config.EnableHumidity;
        TempResCombo.SelectedIndex = _config.TemperatureResolution == SensorResolution.High11Or12Bit ? 1 : 0;
        HumResCombo.SelectedIndex = _config.HumidityResolution == SensorResolution.High11Or12Bit ? 1 : 0;
        TempAlarmsToggle.IsChecked = _config.EnableTempAlarms;
        TempLowBox.Text = _config.TempLowAlarmC.ToString("0.#", CultureInfo.InvariantCulture);
        TempHighBox.Text = _config.TempHighAlarmC.ToString("0.#", CultureInfo.InvariantCulture);
        SutaToggle.IsChecked = _config.EnableSuta;
        HumAlarmsToggle.IsChecked = _config.EnableHumidityAlarms;
        HumLowBox.Text = _config.HumidityLowAlarmRh.ToString("0.#", CultureInfo.InvariantCulture);
        HumHighBox.Text = _config.HumidityHighAlarmRh.ToString("0.#", CultureInfo.InvariantCulture);
        _suppressEvents = false;
        UpdateAlarmInputEnabled();
        UpdateSummaryAndValidation();
    }

    private void OnConfigInputChanged(object? sender, RoutedEventArgs e) => HandleConfigChanged();
    private void OnConfigInputChanged(object? sender, TextChangedEventArgs e) => HandleConfigChanged();
    private void OnConfigInputChanged(object? sender, SelectionChangedEventArgs e) => HandleConfigChanged();

    private void HandleConfigChanged()
    {
        if (_suppressEvents) return;
        ReadUiIntoConfig();
        UpdateAlarmInputEnabled();
        if (PresetCombo.SelectedIndex > 0 && _presets[PresetCombo.SelectedIndex - 1].Config != _config)
        {
            _suppressEvents = true;
            PresetCombo.SelectedIndex = 0;
            SavePresetButton.IsVisible = true;
            DeletePresetButton.IsVisible = false;
            _suppressEvents = false;
        }
        UpdateSummaryAndValidation();
    }

    private void UpdateAlarmInputEnabled()
    {
        SampleRateBox.IsEnabled = !(OneSecondCheck.IsChecked ?? false);
        bool tAl = TempAlarmsToggle.IsChecked ?? false;
        TempLowBox.IsEnabled = tAl;
        TempHighBox.IsEnabled = tAl;
        bool hAl = HumAlarmsToggle.IsChecked ?? false;
        HumLowBox.IsEnabled = hAl;
        HumHighBox.IsEnabled = hAl;
    }

    private void OnQuickRateClick(object? sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string raw } && int.TryParse(raw, NumberStyles.Integer, CultureInfo.InvariantCulture, out int sec))
        {
            OneSecondCheck.IsChecked = false;
            SampleRateBox.Text = sec.ToString(CultureInfo.InvariantCulture);
            HandleConfigChanged();
        }
    }

    private void ReadUiIntoConfig()
    {
        if (int.TryParse(SampleRateBox.Text, NumberStyles.Integer, CultureInfo.InvariantCulture, out int rate)) _config.SampleRateSeconds = rate;
        if (int.TryParse(StartDelayBox.Text, NumberStyles.Integer, CultureInfo.InvariantCulture, out int delay)) _config.StartDelayMinutes = delay;
        _config.EnableRollover = RolloverToggle.IsChecked ?? false;
        _config.UseOneSecondTest = OneSecondCheck.IsChecked ?? false;
        _config.EnableTemperature = EnableTempCheck.IsChecked ?? true;
        _config.EnableHumidity = EnableHumCheck.IsChecked ?? true;
        _config.TemperatureResolution = TempResCombo.SelectedIndex == 1 ? SensorResolution.High11Or12Bit : SensorResolution.Low8Bit;
        _config.HumidityResolution = HumResCombo.SelectedIndex == 1 ? SensorResolution.High11Or12Bit : SensorResolution.Low8Bit;
        _config.EnableTempAlarms = TempAlarmsToggle.IsChecked ?? false;
        if (double.TryParse(TempLowBox.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out double tl)) _config.TempLowAlarmC = tl;
        if (double.TryParse(TempHighBox.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out double th)) _config.TempHighAlarmC = th;
        _config.EnableSuta = SutaToggle.IsChecked ?? false;
        _config.EnableHumidityAlarms = HumAlarmsToggle.IsChecked ?? false;
        if (double.TryParse(HumLowBox.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out double hl)) _config.HumidityLowAlarmRh = hl;
        if (double.TryParse(HumHighBox.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out double hh)) _config.HumidityHighAlarmRh = hh;
    }

    private void UpdateSummaryAndValidation()
    {
        var model = _vm.SelectedDeviceModel;
        int cap = _config.MaxSamples(model);
        TimeSpan dur = _config.MaxDuration(model);
        string durText = MissionConfig.FormatDuration(dur);
        CapacityText.Text = $"{cap} readings";
        DurationText.Text = durText;
        EndDateText.Text = DateTimeOffset.Now.Add(dur).LocalDateTime.ToString("dd MMM yyyy HH:mm", CultureInfo.InvariantCulture);

        var hintKey = _config.EnableRollover ? "IconDownloadRestart" : "IconLockShield";
        RolloverHintIcon.Data = Application.Current?.TryFindResource(hintKey, out object? res) == true ? res as StreamGeometry : null;
        RolloverHintIcon.Foreground = Brush.Parse(_config.EnableRollover ? "#FF9F0A" : "#98989D");
        RolloverHintText.Foreground = Brush.Parse(_config.EnableRollover ? "#FF9F0A" : "#98989D");
        RolloverHintText.Text = _config.EnableRollover
            ? $"Memory will overwrite oldest readings after {durText}."
            : $"Logging will stop automatically when memory fills after {durText}.";

        var errors = new List<string>();
        bool humEnabled = _vm.SupportsHumidity && _config.EnableHumidity;
        if (!_config.EnableTemperature && !humEnabled)
            errors.Add(_vm.SupportsHumidity ? "Enable at least one channel (Temperature or Humidity)." : "Temperature channel must be enabled.");
        if (_vm.IsDS1921 && (_config.SampleRateSeconds < 60 || _config.SampleRateSeconds > 255 * 60))
            errors.Add("DS1921 sampling rate must be between 60s (1m) and 15300s (255m).");
        else if (!_vm.IsDS1921 && !_config.UseOneSecondTest && _config.SampleRateSeconds < 1)
            errors.Add("Sampling rate must be at least 1 second.");
        if (_config.StartDelayMinutes < 0)
            errors.Add("Start delay cannot be negative.");
        if (_config.EnableTemperature && _config.EnableTempAlarms && _config.TempLowAlarmC >= _config.TempHighAlarmC)
            errors.Add("Temperature Low alarm must be less than High alarm.");
        if (humEnabled && _config.EnableHumidityAlarms && _config.HumidityLowAlarmRh >= _config.HumidityHighAlarmRh)
            errors.Add("Humidity Low alarm must be less than High alarm.");

        ValidationText.Text = errors.FirstOrDefault() ?? "";
        StartBtn.IsEnabled = errors.Count == 0;
    }

    private async void OnSavePresetClick(object? sender, RoutedEventArgs e)
    {
        ReadUiIntoConfig();
        var box = new TextBox { Text = "", Watermark = "e.g. Overnight Skin Temp (1 min)", Width = 280 };
        var dlg = new Window
        {
            Title = "Save Study Preset",
            Width = 340,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            CanResize = false,
            Background = Brush.Parse("#28282A")
        };
        var saveBtn = new Button { Content = "Save", Background = Brush.Parse("#0A84FF"), Foreground = Brushes.White, Padding = new Thickness(12, 5) };
        var cancelBtn = new Button { Content = "Cancel", Padding = new Thickness(12, 5) };
        cancelBtn.Click += (_, _) => dlg.Close();
        saveBtn.Click += (_, _) =>
        {
            string name = (box.Text ?? "").Trim();
            if (name.Length > 0)
            {
                _vm.SavePreset(name, _config with { });
                var added = _vm.StudyPresets[^1];
                _presets.Add(added);
                _suppressEvents = true;
                PresetCombo.Items.Add(added.Name);
                PresetCombo.SelectedIndex = PresetCombo.Items.Count - 1;
                SavePresetButton.IsVisible = false;
                DeletePresetButton.IsVisible = _presets.Count > 1;
                _suppressEvents = false;
            }
            dlg.Close();
        };
        dlg.Content = new StackPanel
        {
            Margin = new Thickness(18),
            Spacing = 12,
            Children =
            {
                new TextBlock { Text = "Enter a name for this study preset:", FontSize = 12, Foreground = Brush.Parse("#AEAEB2") },
                box,
                new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right, Children = { cancelBtn, saveBtn } }
            }
        };
        await dlg.ShowDialog(this);
    }

    private void OnDeletePresetClick(object? sender, RoutedEventArgs e)
    {
        int idx = PresetCombo.SelectedIndex;
        if (idx <= 0 || idx - 1 >= _presets.Count || _presets.Count <= 1) return;
        var target = _presets[idx - 1];
        _vm.DeletePreset(target.Id);
        _presets.RemoveAt(idx - 1);
        _suppressEvents = true;
        PresetCombo.Items.RemoveAt(idx);
        PresetCombo.SelectedIndex = 0;
        SavePresetButton.IsVisible = true;
        DeletePresetButton.IsVisible = false;
        _suppressEvents = false;
    }

    private void OnCancelClick(object? sender, RoutedEventArgs e) => Close();

    private async void OnStartClick(object? sender, RoutedEventArgs e)
    {
        ReadUiIntoConfig();
        ValidationText.Text = "";
        StartBtn.IsEnabled = false;
        bool ok = await _vm.StartNewMissionAsync(_config);
        if (ok)
        {
            Close();
        }
        else
        {
            ValidationText.Text = _vm.ErrorMessage ?? "Failed to start mission.";
            StartBtn.IsEnabled = true;
        }
    }
}
