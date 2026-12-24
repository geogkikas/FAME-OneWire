using Avalonia.Controls;
using Avalonia.Interactivity;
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

        var model = vm.SelectedDeviceModel;
        SubtitleText.Text = $"Configure logging parameters for {model.DisplayName()}";
        HumidityCard.IsVisible = vm.SupportsHumidity;
        if (vm.IsDS1921)
        {
            Quick30sBtn.IsVisible = false;
            OneSecondCheck.IsVisible = false;
            EnableTempCheck.IsVisible = false;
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

        UpdateSummary();
    }

    private void OnPresetChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_suppressEvents) return;
        int idx = PresetCombo.SelectedIndex;
        SavePresetButton.IsVisible = idx == 0;
        if (idx > 0 && idx - 1 < _presets.Count)
        {
            _config = _presets[idx - 1].Config with { };
            ApplyConfigToUi();
        }
    }

    private void ApplyConfigToUi()
    {
        _suppressEvents = true;
        SampleRateBox.Text = _config.SampleRateSeconds.ToString();
        StartDelayBox.Text = _config.StartDelayMinutes.ToString();
        RolloverToggle.IsChecked = _config.EnableRollover;
        OneSecondCheck.IsChecked = _config.UseOneSecondTest;
        EnableTempCheck.IsChecked = _config.EnableTemperature;
        EnableHumCheck.IsChecked = _config.EnableHumidity;
        TempResCombo.SelectedIndex = _config.TemperatureResolution == SensorResolution.High11Or12Bit ? 1 : 0;
        HumResCombo.SelectedIndex = _config.HumidityResolution == SensorResolution.High11Or12Bit ? 1 : 0;
        _suppressEvents = false;
        UpdateSummary();
    }

    private void OnConfigInputChanged(object? sender, RoutedEventArgs e) => HandleConfigChanged();
    private void OnConfigInputChanged(object? sender, TextChangedEventArgs e) => HandleConfigChanged();
    private void OnConfigInputChanged(object? sender, SelectionChangedEventArgs e) => HandleConfigChanged();

    private void HandleConfigChanged()
    {
        if (_suppressEvents) return;
        ReadUiIntoConfig();
        if (PresetCombo.SelectedIndex > 0 && _presets[PresetCombo.SelectedIndex - 1].Config != _config)
        {
            _suppressEvents = true;
            PresetCombo.SelectedIndex = 0;
            SavePresetButton.IsVisible = true;
            _suppressEvents = false;
        }
        UpdateSummary();
    }

    private void OnQuickRateClick(object? sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string raw } && int.TryParse(raw, out int sec))
        {
            OneSecondCheck.IsChecked = false;
            SampleRateBox.Text = sec.ToString();
            HandleConfigChanged();
        }
    }

    private void ReadUiIntoConfig()
    {
        if (int.TryParse(SampleRateBox.Text, out int rate)) _config.SampleRateSeconds = Math.Max(1, rate);
        if (int.TryParse(StartDelayBox.Text, out int delay)) _config.StartDelayMinutes = Math.Max(0, delay);
        _config.EnableRollover = RolloverToggle.IsChecked ?? false;
        _config.UseOneSecondTest = OneSecondCheck.IsChecked ?? false;
        _config.EnableTemperature = EnableTempCheck.IsChecked ?? true;
        _config.EnableHumidity = EnableHumCheck.IsChecked ?? true;
        _config.TemperatureResolution = TempResCombo.SelectedIndex == 1 ? SensorResolution.High11Or12Bit : SensorResolution.Low8Bit;
        _config.HumidityResolution = HumResCombo.SelectedIndex == 1 ? SensorResolution.High11Or12Bit : SensorResolution.Low8Bit;
    }

    private void UpdateSummary()
    {
        var model = _vm.SelectedDeviceModel;
        int cap = _config.MaxSamples(model);
        TimeSpan dur = _config.MaxDuration(model);
        CapacityText.Text = $"{cap} readings";
        DurationText.Text = MissionConfig.FormatDuration(dur);
        EndDateText.Text = DateTimeOffset.Now.Add(dur).LocalDateTime.ToString("dd MMM yyyy HH:mm");
    }

    private void OnSavePresetClick(object? sender, RoutedEventArgs e)
    {
        ReadUiIntoConfig();
        _vm.SavePreset($"Custom {_config.SampleRateSeconds}s", _config with { });
        Close();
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
