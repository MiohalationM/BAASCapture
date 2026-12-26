using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;
using BAASCapture.Core;
using BAASCapture.Interop;

namespace BAASCapture.Services;

public sealed class AppSettings
{
    public string RepoRoot { get; set; } = "";
    public List<string> RecentRepos { get; set; } = new();
    public string PythonPath { get; set; } = "";
    public string CachedPythonPath { get; set; } = "";
    public string AdbPath { get; set; } = "";
    public string SelectedSerial { get; set; } = "";
    public string SelectedLocale { get; set; } = "Global_zh-tw";
    public string SelectedModule { get; set; } = "total_assault";
    public bool SoundEnabled { get; set; } = true;
    public AppearanceMode AppearanceMode { get; set; } = AppearanceMode.System;
    public SurfaceMaterial SurfaceMaterial { get; set; } =
        Win32Backdrop.SupportsSystemBackdrop ? SurfaceMaterial.Mica : SurfaceMaterial.Solid;
    public bool AutoDimOnUnfocus { get; set; } = false;
    public AppWorkspaceMode WorkspaceMode { get; set; } = AppWorkspaceMode.Template;
    public ShortcutMap Shortcuts { get; set; } = new();
}

public static class SettingsStore
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true,
        Converters = { new JsonStringEnumConverter() }
    };

    public static string SettingsPath
    {
        get
        {
            var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return Path.Combine(localApp, "BAASCapture", "windows-settings.json");
        }
    }

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(SettingsPath))
            {
                var json = File.ReadAllText(SettingsPath);
                var parsed = JsonSerializer.Deserialize<AppSettings>(json, JsonOptions);
                if (parsed is not null)
                {
                    parsed.RecentRepos ??= new List<string>();
                    parsed.Shortcuts ??= new ShortcutMap();
                    return parsed;
                }
            }
        }
        catch
        {
            // Corrupt config falls back cleanly to defaults
        }
        return new AppSettings();
    }

    public static void Save(AppSettings settings)
    {
        try
        {
            var path = SettingsPath;
            var dir = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir))
            {
                Directory.CreateDirectory(dir);
            }
            var tmp = path + ".tmp";
            var json = JsonSerializer.Serialize(settings, JsonOptions);
            File.WriteAllText(tmp, json);
            File.Move(tmp, path, overwrite: true);
        }
        catch
        {
            // Non-fatal persistence error
        }
    }
}
