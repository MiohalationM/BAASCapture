using System.Text.Encodings.Web;
using System.Text.Json;

namespace BAASCapture.Core;

/// <summary>
/// Portable, zero-personal-path environment helpers for Windows BAAS contributors.
/// </summary>
public static class EnvironmentSupport
{
    private static readonly StringComparer PathComparer =
        OperatingSystem.IsWindows() ? StringComparer.OrdinalIgnoreCase : StringComparer.Ordinal;

    /// <summary>
    /// Returns true if <paramref name="path"/> looks like a valid blue_archive_auto_script checkout
    /// containing src/images/&lt;locale&gt;/x_y_range/.
    /// </summary>
    public static bool IsValidBAASRepo(string? path)
    {
        var norm = NormalizePath(path);
        if (string.IsNullOrEmpty(norm)) return false;

        var imagesRoot = Path.Combine(norm, "src", "images");
        if (!Directory.Exists(imagesRoot)) return false;

        try
        {
            foreach (var dir in Directory.EnumerateDirectories(imagesRoot))
            {
                if (Directory.Exists(Path.Combine(dir, "x_y_range")))
                {
                    return true;
                }
            }
        }
        catch
        {
            return false;
        }
        return false;
    }

    public static string NormalizePath(string? path)
    {
        if (string.IsNullOrWhiteSpace(path)) return "";
        var trimmed = path.Trim().Trim('"');
        if (trimmed.StartsWith('~'))
        {
            var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            trimmed = trimmed.Length == 1
                ? home
                : Path.Combine(home, trimmed[1..].TrimStart('/', '\\'));
        }
        trimmed = Environment.ExpandEnvironmentVariables(trimmed);
        try
        {
            var full = Path.GetFullPath(trimmed);
            if (full.Length > 3)
            {
                full = full.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            }
            return full;
        }
        catch
        {
            return trimmed;
        }
    }

    public static List<string> UpdateRecentRepos(IEnumerable<string> current, string adding, int limit = 8)
    {
        var norm = NormalizePath(adding);
        var result = new List<string>(limit);
        var seen = new HashSet<string>(PathComparer);

        if (!string.IsNullOrEmpty(norm))
        {
            result.Add(norm);
            seen.Add(norm);
        }

        foreach (var item in current)
        {
            if (result.Count >= limit) break;
            var n = NormalizePath(item);
            if (!string.IsNullOrEmpty(n) && seen.Add(n))
            {
                result.Add(n);
            }
        }
        return result;
    }

    /// <summary>
    /// Auto-discover valid blue_archive_auto_script checkouts across standard developer locations.
    /// Bounded shallow scan only — no hardcoded usernames or personal folder names.
    /// </summary>
    public static List<string> DiscoverBAASRepos(
        string? saved = null,
        IEnumerable<string>? recent = null,
        string? envRepo = null,
        string? homeDir = null,
        bool includeDriveRoots = true)
    {
        var home = string.IsNullOrWhiteSpace(homeDir)
            ? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)
            : homeDir;
        envRepo ??= Environment.GetEnvironmentVariable("BAAS_REPO_ROOT");

        var candidates = new List<string>();
        if (!string.IsNullOrWhiteSpace(saved)) candidates.Add(saved);
        if (!string.IsNullOrWhiteSpace(envRepo)) candidates.Add(envRepo);
        if (recent is not null) candidates.AddRange(recent);

        var directRoots = new[]
        {
            Path.Combine(home, "blue_archive_auto_script"),
            Path.Combine(home, "Projects", "blue_archive_auto_script"),
            Path.Combine(home, "Project", "blue_archive_auto_script"),
            Path.Combine(home, "Developer", "blue_archive_auto_script"),
            Path.Combine(home, "Code", "blue_archive_auto_script"),
            Path.Combine(home, "Workspace", "blue_archive_auto_script"),
            Path.Combine(home, "workspace", "blue_archive_auto_script"),
            Path.Combine(home, "source", "repos", "blue_archive_auto_script"),
            Path.Combine(home, "src", "blue_archive_auto_script"),
            Path.Combine(home, "Desktop", "blue_archive_auto_script")
        };
        candidates.AddRange(directRoots);

        var workspaceParents = new List<string>
        {
            Path.Combine(home, "Projects"),
            Path.Combine(home, "Project"),
            Path.Combine(home, "Developer"),
            Path.Combine(home, "Code"),
            Path.Combine(home, "Workspace"),
            Path.Combine(home, "source", "repos")
        };

        if (includeDriveRoots && OperatingSystem.IsWindows())
        {
            foreach (var drive in new[] { @"C:\", @"D:\", @"E:\" })
            {
                if (!Directory.Exists(drive)) continue;
                candidates.Add(Path.Combine(drive, "blue_archive_auto_script"));
                candidates.Add(Path.Combine(drive, "BAAS", "blue_archive_auto_script"));
                foreach (var folder in new[] { "Projects", "Project", "Code", "Workspace", "workspace", "src" })
                {
                    var parent = Path.Combine(drive, folder);
                    candidates.Add(Path.Combine(parent, "blue_archive_auto_script"));
                    workspaceParents.Add(parent);
                }
            }
        }

        // One-level bounded check inside common workspace parent folders
        foreach (var parent in workspaceParents.Distinct(PathComparer))
        {
            if (!Directory.Exists(parent)) continue;
            try
            {
                foreach (var child in Directory.EnumerateDirectories(parent).OrderBy(p => p, PathComparer))
                {
                    var name = Path.GetFileName(child);
                    if (string.IsNullOrEmpty(name) || name.StartsWith('.')) continue;
                    candidates.Add(Path.Combine(child, "blue_archive_auto_script"));
                }
            }
            catch
            {
                // Ignore inaccessible system directories
            }
        }

        var found = new List<string>();
        var seen = new HashSet<string>(PathComparer);
        foreach (var raw in candidates)
        {
            var norm = NormalizePath(raw);
            if (!string.IsNullOrEmpty(norm) && seen.Add(norm) && IsValidBAASRepo(norm))
            {
                found.Add(norm);
            }
        }
        return found;
    }

    /// <summary>
    /// Build a portable MCP JSON config snippet without hardcoding --repo.
    /// Every MCP tool dynamically accepts repo from the AI workspace or falls back to the live HUD repo.
    /// </summary>
    public static string BuildPortableMCPJSON(string pythonPath, string mcpScriptPath)
    {
        var payload = new Dictionary<string, object>
        {
            ["mcpServers"] = new Dictionary<string, object>
            {
                ["baas-capture"] = new Dictionary<string, object>
                {
                    ["command"] = pythonPath,
                    ["args"] = new[] { mcpScriptPath }
                }
            }
        };
        var opts = new JsonSerializerOptions
        {
            WriteIndented = true,
            Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
        };
        return JsonSerializer.Serialize(payload, opts);
    }

    /// <summary>
    /// Build a one-line CLI registration command for Claude Code on Windows (`claude mcp add`).
    /// </summary>
    public static string BuildClaudeMCPCommand(string pythonPath, string mcpScriptPath) =>
        $"claude mcp add baas-capture -- \"{pythonPath}\" \"{mcpScriptPath}\"";

    /// <summary>
    /// Build a one-line PowerShell command that creates a dedicated lightweight venv with OpenCV + NumPy + Protobuf
    /// inside %LOCALAPPDATA%\BAASCapture\.venv, automatically discovered on retry.
    /// </summary>
    public static string BuildPythonSetupCommand() =>
        "$venv = Join-Path $env:LOCALAPPDATA 'BAASCapture\\.venv'; if (Get-Command uv -ErrorAction SilentlyContinue) { uv venv $venv; uv pip install --python \"$venv\\Scripts\\python.exe\" opencv-python-headless numpy protobuf } else { python -m venv $venv; & \"$venv\\Scripts\\pip.exe\" install -U opencv-python-headless numpy protobuf }";
}
