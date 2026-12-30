using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using FAMEOneWire.App.Services;
using FAMEOneWire.App.ViewModels;
using FAMEOneWire.Core.Diagnostics;

namespace FAMEOneWire.App.Views;

public partial class HardwareDiagnosticsWindow : Window
{
    private readonly MainWindowViewModel _vm;
    private DiagnosticMode _mode = DiagnosticMode.ReadOnly;
    private DiagnosticReport? _report;
    private bool _isRunning;
    private volatile bool _skipWait;

    public HardwareDiagnosticsWindow() : this(new MainWindowViewModel()) { }

    public HardwareDiagnosticsWindow(MainWindowViewModel vm)
    {
        _vm = vm;
        InitializeComponent();
        WindowsTitleBarHelper.ApplyDarkTitleBar(this);

        if (vm.SelectedRom is { } rom)
            DeviceBadgeText.Text = $"{vm.DisplayName(rom)} · {rom.HexString}";
        else
            DeviceBadgeText.Text = "No Sensor";

        bool hasData = (vm.MissionData?.Status.SampleCount ?? 0) > 0 || (vm.MissionData?.Status.IsMissionActive ?? false);
        ConfirmEraseCheck.IsVisible = hasData;
        UpdateModeUi();
        UpdateCanRun();
    }

    private void UpdateModeUi()
    {
        bool isRo = _mode == DiagnosticMode.ReadOnly;
        ModeReadOnlyBtn.Background = Brush.Parse(isRo ? "#0A84FF" : "#00000000");
        ModeReadOnlyBtn.Foreground = Brush.Parse(isRo ? "#FFFFFF" : "#AEAEB2");
        ModeActiveBtn.Background = Brush.Parse(!isRo ? "#0A84FF" : "#00000000");
        ModeActiveBtn.Foreground = Brush.Parse(!isRo ? "#FFFFFF" : "#AEAEB2");
        ActiveWarningBanner.IsVisible = !isRo;
        UpdateCanRun();
    }

    private void UpdateCanRun()
    {
        bool needsConfirm = _mode == DiagnosticMode.ActiveFull && ConfirmEraseCheck.IsVisible;
        bool confirmed = !needsConfirm || (ConfirmEraseCheck.IsChecked == true);
        RunBtn.IsEnabled = !_isRunning && _vm.HasSupportedLoggerSelected && confirmed;
        ModeReadOnlyBtn.IsEnabled = !_isRunning;
        ModeActiveBtn.IsEnabled = !_isRunning;
        ConfirmEraseCheck.IsEnabled = !_isRunning;
        CloseBtn.IsEnabled = !_isRunning;
        CopySummaryBtn.IsEnabled = !_isRunning && _report is not null;
        SaveReportBtn.IsEnabled = !_isRunning && _report is not null;
    }

    private void OnModeReadOnlyClick(object? sender, RoutedEventArgs e)
    {
        _mode = DiagnosticMode.ReadOnly;
        UpdateModeUi();
    }

    private void OnModeActiveClick(object? sender, RoutedEventArgs e)
    {
        _mode = DiagnosticMode.ActiveFull;
        UpdateModeUi();
    }

    private void OnConfirmEraseChanged(object? sender, RoutedEventArgs e) => UpdateCanRun();

    private void OnSkipWaitClick(object? sender, RoutedEventArgs e) => _skipWait = true;

    private async void OnRunClick(object? sender, RoutedEventArgs e)
    {
        _isRunning = true;
        _skipWait = false;
        _report = null;
        StatusMessageText.Text = "";
        ChecksPanel.Children.Clear();
        RunBtnText.Text = "Running Diagnostics…";
        RunningBar.IsVisible = true;
        SkipWaitBtn.IsVisible = false;
        UpdateCanRun();

        try
        {
            _report = await _vm.RunDiagnosticsAsync(
                _mode,
                () => _skipWait,
                check => Dispatcher.UIThread.Post(() => AppendCheckRow(check)),
                rem => Dispatcher.UIThread.Post(() =>
                {
                    SkipWaitBtn.IsVisible = rem > 0;
                    SkipWaitBtn.Content = $"Skip Wait ({rem}s)";
                }));

            if (_report is null)
                StatusMessageText.Text = "No supported logger selected.";
        }
        catch (Exception ex)
        {
            StatusMessageText.Text = ex.Message;
        }
        finally
        {
            _isRunning = false;
            RunBtnText.Text = "Run Diagnostics";
            RunningBar.IsVisible = false;
            SkipWaitBtn.IsVisible = false;
            UpdateCanRun();
        }
    }

    private void AppendCheckRow(DiagnosticCheck check)
    {
        var (iconKey, colorHex) = check.Status switch
        {
            DiagnosticCheckStatus.Pass => ("IconCheckmark", "#30D158"),
            DiagnosticCheckStatus.Warn => ("IconWarningTriangle", "#FF9F0A"),
            DiagnosticCheckStatus.Fail => ("IconStop", "#FF453A"),
            _ => ("IconPauseCircle", "#8E8E93")
        };

        var icon = new PathIcon
        {
            Width = 13,
            Height = 13,
            Foreground = Brush.Parse(colorHex),
            VerticalAlignment = Avalonia.Layout.VerticalAlignment.Top,
            Margin = new Thickness(0, 2, 0, 0)
        };
        if (Application.Current?.TryFindResource(iconKey, out object? res) == true && res is StreamGeometry geo)
            icon.Data = geo;

        var header = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto") };
        header.Children.Add(new TextBlock { Text = check.Title, FontSize = 12, FontWeight = FontWeight.SemiBold, Foreground = Brush.Parse("#F2F2F7") });
        var dur = new TextBlock { Text = $"{check.DurationMs} ms", FontSize = 11, FontFamily = new FontFamily("Consolas,Menlo,monospace"), Foreground = Brush.Parse("#8E8E93") };
        Grid.SetColumn(dur, 1);
        header.Children.Add(dur);

        var body = new StackPanel { Spacing = 2 };
        body.Children.Add(header);
        body.Children.Add(new TextBlock { Text = check.Detail, FontSize = 11, Foreground = Brush.Parse("#AEAEB2"), TextWrapping = TextWrapping.Wrap });

        var rowGrid = new Grid { ColumnDefinitions = new ColumnDefinitions("Auto,*"), ColumnSpacing = 10 };
        rowGrid.Children.Add(icon);
        Grid.SetColumn(body, 1);
        rowGrid.Children.Add(body);

        ChecksPanel.Children.Add(new Border
        {
            Background = Brush.Parse("#3A3A3D"),
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(10, 7),
            Child = rowGrid
        });
    }

    private async void OnCopySummaryClick(object? sender, RoutedEventArgs e)
    {
        if (_report is null) return;
        var clip = TopLevel.GetTopLevel(this)?.Clipboard;
        if (clip is not null)
            await clip.SetTextAsync(_report.SummaryText());
        StatusMessageText.Text = "Copied summary to clipboard.";
    }

    private async void OnSaveReportClick(object? sender, RoutedEventArgs e)
    {
        if (_report is null) return;
        try
        {
            string stamp = DateTimeOffset.UtcNow.ToString("yyyy-MM-ddTHH-mm-ss", CultureInfo.InvariantCulture);
            var file = await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
            {
                SuggestedFileName = $"FAME_DIAG_{_report.DetectedModel}_{_report.RomHex}_{stamp}.json",
                DefaultExtension = "json"
            });
            if (file is null) return;
            await using var stream = await file.OpenWriteAsync();
            using var writer = new StreamWriter(stream);
            await writer.WriteAsync(_report.ToPrettyJson());
            StatusMessageText.Text = $"Saved {file.Name}";
        }
        catch (Exception ex)
        {
            StatusMessageText.Text = $"Save failed: {ex.Message}";
        }
    }

    private void OnCloseClick(object? sender, RoutedEventArgs e) => Close();
}
