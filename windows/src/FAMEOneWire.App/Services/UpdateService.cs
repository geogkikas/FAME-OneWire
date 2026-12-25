using System.Diagnostics;
using System.IO.Compression;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace FAMEOneWire.App.Services;

public sealed record AvailableUpdate(
    string Version,
    string TagName,
    string ZipUrl,
    string? Sha256Url,
    string HtmlUrl);

public static class UpdateService
{
    private const string ReleasesApiUrl = "https://api.github.com/repos/geogkikas/FAME-OneWire/releases";

    private static readonly HttpClient Http = CreateClient();

    private static HttpClient CreateClient()
    {
        var client = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
        client.DefaultRequestHeaders.Add("User-Agent", "FAME-OneWire");
        client.DefaultRequestHeaders.Add("Accept", "application/vnd.github+json");
        return client;
    }

    public static string CurrentVersion
    {
        get
        {
            var v = Assembly.GetExecutingAssembly().GetName().Version;
            return v is null ? "2.0.0" : $"{v.Major}.{v.Minor}.{Math.Max(0, v.Build)}";
        }
    }

    public static async Task<AvailableUpdate?> CheckForUpdateAsync(CancellationToken ct = default)
    {
        using var response = await Http.GetAsync(ReleasesApiUrl, ct);
        response.EnsureSuccessStatusCode();
        string json = await response.Content.ReadAsStringAsync(ct);

        var releases = JsonSerializer.Deserialize<List<GitHubReleaseDto>>(json) ?? new();
        var candidate = releases.FirstOrDefault(r =>
        {
            if (r.Draft || r.Prerelease) return false;
            string tag = (r.TagName ?? "").ToLowerInvariant();
            if (tag.Contains("classic") || tag.StartsWith("macos-v")) return false;
            return r.Assets.Any(a => (a.Name ?? "").EndsWith("-Windows-x64.zip", StringComparison.OrdinalIgnoreCase));
        });

        if (candidate is null || string.IsNullOrWhiteSpace(candidate.TagName))
            return null;

        string latestVersion = NormalizeVersion(candidate.TagName);
        if (!IsVersionNewer(latestVersion, CurrentVersion))
            return null;

        var zipAsset = candidate.Assets.FirstOrDefault(a =>
            (a.Name ?? "").EndsWith("-Windows-x64.zip", StringComparison.OrdinalIgnoreCase));
        if (zipAsset is null || string.IsNullOrWhiteSpace(zipAsset.BrowserDownloadUrl))
            return null;

        var shaAsset = candidate.Assets.FirstOrDefault(a =>
            string.Equals(a.Name, $"{zipAsset.Name}.sha256", StringComparison.OrdinalIgnoreCase));

        return new AvailableUpdate(
            Version: latestVersion,
            TagName: candidate.TagName,
            ZipUrl: zipAsset.BrowserDownloadUrl,
            Sha256Url: shaAsset?.BrowserDownloadUrl,
            HtmlUrl: candidate.HtmlUrl ?? "https://github.com/geogkikas/FAME-OneWire/releases");
    }

    public static async Task DownloadAndInstallAsync(
        AvailableUpdate update,
        Action<string> onStatus,
        CancellationToken ct = default)
    {
        string currentExe = Environment.ProcessPath ?? throw new InvalidOperationException("Cannot determine executable path.");
        if (Path.GetFileName(currentExe).Equals("dotnet.exe", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Self-update is only available in published FAMEOneWire.exe builds.");

        string tempDir = Path.Combine(Path.GetTempPath(), $"fame-onewire-update-{Guid.NewGuid():N}");
        string extractDir = Path.Combine(tempDir, "extracted");
        Directory.CreateDirectory(extractDir);

        onStatus($"Downloading v{update.Version}…");
        byte[] zipBytes = await Http.GetByteArrayAsync(update.ZipUrl, ct);
        string zipPath = Path.Combine(tempDir, "update.zip");
        await File.WriteAllBytesAsync(zipPath, zipBytes, ct);

        if (!string.IsNullOrWhiteSpace(update.Sha256Url))
        {
            onStatus("Verifying SHA-256 checksum…");
            string shaText = await Http.GetStringAsync(update.Sha256Url, ct);
            string expectedHex = shaText.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).FirstOrDefault()?.ToLowerInvariant() ?? "";
            if (expectedHex.Length == 64)
            {
                string actualHex = Convert.ToHexString(SHA256.HashData(zipBytes)).ToLowerInvariant();
                if (!string.Equals(actualHex, expectedHex, StringComparison.Ordinal))
                {
                    try { Directory.Delete(tempDir, true); } catch { }
                    throw new InvalidOperationException("SHA-256 verification failed. Update aborted.");
                }
            }
        }

        onStatus("Extracting update…");
        ZipFile.ExtractToDirectory(zipPath, extractDir, overwriteFiles: true);
        string? newExe = Directory.GetFiles(extractDir, "FAMEOneWire.exe", SearchOption.AllDirectories).FirstOrDefault();
        if (newExe is null)
        {
            try { Directory.Delete(tempDir, true); } catch { }
            throw new InvalidOperationException("Downloaded archive did not contain FAMEOneWire.exe.");
        }

        onStatus($"Restarting to apply v{update.Version}…");
        int pid = Environment.ProcessId;
        string scriptPath = Path.Combine(tempDir, "apply_update.cmd");
        string script = $"""
            @echo off
            setlocal
            :wait
            tasklist /FI "PID eq {pid}" 2>NUL | find /I "{pid}" >NUL
            if not errorlevel 1 (
              timeout /t 1 /nobreak >NUL
              goto wait
            )
            move /Y "{newExe}" "{currentExe}" >NUL
            start "" "{currentExe}"
            rmdir /S /Q "{tempDir}" >NUL 2>&1
            """;
        await File.WriteAllTextAsync(scriptPath, script, ct);

        Process.Start(new ProcessStartInfo
        {
            FileName = "cmd.exe",
            Arguments = $"/c \"{scriptPath}\"",
            CreateNoWindow = true,
            UseShellExecute = false
        });
    }

    public static string NormalizeVersion(string tag)
    {
        string s = tag.Trim();
        foreach (string prefix in new[] { "windows-v", "windows-V", "macos-v", "macos-V", "v", "V" })
        {
            if (s.StartsWith(prefix, StringComparison.Ordinal))
            {
                s = s[prefix.Length..];
                break;
            }
        }
        int dash = s.IndexOf('-');
        if (dash >= 0) s = s[..dash];
        return s;
    }

    public static bool IsVersionNewer(string candidate, string current)
    {
        int[] a = NormalizeVersion(candidate).Split('.').Select(p => int.TryParse(p, out int v) ? v : 0).ToArray();
        int[] b = NormalizeVersion(current).Split('.').Select(p => int.TryParse(p, out int v) ? v : 0).ToArray();
        int count = Math.Max(a.Length, b.Length);
        for (int i = 0; i < count; i++)
        {
            int va = i < a.Length ? a[i] : 0;
            int vb = i < b.Length ? b[i] : 0;
            if (va != vb) return va > vb;
        }
        return false;
    }

    private sealed class GitHubReleaseDto
    {
        [JsonPropertyName("tag_name")] public string? TagName { get; set; }
        [JsonPropertyName("html_url")] public string? HtmlUrl { get; set; }
        [JsonPropertyName("draft")] public bool Draft { get; set; }
        [JsonPropertyName("prerelease")] public bool Prerelease { get; set; }
        [JsonPropertyName("assets")] public List<GitHubAssetDto> Assets { get; set; } = new();
    }

    private sealed class GitHubAssetDto
    {
        [JsonPropertyName("name")] public string? Name { get; set; }
        [JsonPropertyName("browser_download_url")] public string? BrowserDownloadUrl { get; set; }
    }
}
