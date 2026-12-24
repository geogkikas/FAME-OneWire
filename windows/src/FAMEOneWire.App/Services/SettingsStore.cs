using System.Text.Json;
using FAMEOneWire.Core.Devices;

namespace FAMEOneWire.App.Services;

public sealed class AppSettings
{
    public string LastExportFolderPath { get; set; } = "";
    public string LastParticipantId { get; set; } = "";
    public Guid? LastTurnaroundPresetId { get; set; }
    public Dictionary<string, string> SensorAliases { get; set; } = new();
    public List<StudyPreset> StudyPresets { get; set; } = StudyPreset.BuiltInDefaults.ToList();
    public bool FactoryHumidityCalibration { get; set; } = true;
    public bool TempCompensatedHumidity { get; set; } = true;
    public bool SaturationDriftCompensated { get; set; } = true;
    public bool LimitSaturationDrift { get; set; } = true;
}

public static class SettingsStore
{
    private static readonly string SettingsPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "FAMEOneWire",
        "settings.json");

    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(SettingsPath))
            {
                string json = File.ReadAllText(SettingsPath);
                return JsonSerializer.Deserialize<AppSettings>(json, JsonOptions) ?? new AppSettings();
            }
        }
        catch { }
        return new AppSettings();
    }

    public static void Save(AppSettings settings)
    {
        try
        {
            string? dir = Path.GetDirectoryName(SettingsPath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.WriteAllText(SettingsPath, JsonSerializer.Serialize(settings, JsonOptions));
        }
        catch { }
    }
}
