using System.Diagnostics;
using System.IO;
using System.Text;
using BAASCapture.Core;
using BAASCapture.Interop;

namespace BAASCapture.Services;

public enum BackendLaunchErrorKind
{
    BackendScriptNotFound,
    PythonNotFound,
    LaunchTimedOut,
    ExitedEarly
}

public sealed class BackendLaunchException : Exception
{
    public BackendLaunchErrorKind Kind { get; }
    public int ExitCode { get; }

    public BackendLaunchException(BackendLaunchErrorKind kind, string message, int exitCode = 0)
        : base(message)
    {
        Kind = kind;
        ExitCode = exitCode;
    }
}

/// <summary>
/// Manages the lifecycle of the shared cross-platform Python backend subprocess on Windows.
/// Binds the subprocess to a Win32 Job Object so it always terminates cleanly on exit or crash.
/// </summary>
public sealed class BackendProcessManager : IDisposable
{
    private readonly object _lock = new();
    private readonly JobObjectGuard _jobGuard = new();
    private Process? _process;

    public Uri? BaseUri { get; private set; }

    public static string? ResolveBackendScript()
    {
        var bases = new[]
        {
            AppContext.BaseDirectory,
            Environment.CurrentDirectory
        };
        foreach (var start in bases)
        {
            var dir = start;
            for (var depth = 0; depth < 7 && !string.IsNullOrEmpty(dir); depth++)
            {
                var candidate = Path.Combine(dir, "backend", "server.py");
                if (File.Exists(candidate))
                {
                    return Path.GetFullPath(candidate);
                }
                dir = Path.GetDirectoryName(dir);
            }
        }
        return null;
    }

    public static string? ResolveSkillFilePath()
    {
        var bases = new[]
        {
            AppContext.BaseDirectory,
            Environment.CurrentDirectory
        };
        foreach (var start in bases)
        {
            var dir = start;
            for (var depth = 0; depth < 7 && !string.IsNullOrEmpty(dir); depth++)
            {
                var candidate = Path.Combine(dir, "skills", "baas-capture", "SKILL.md");
                if (File.Exists(candidate))
                {
                    return Path.GetFullPath(candidate);
                }
                dir = Path.GetDirectoryName(dir);
            }
        }
        return null;
    }

    public static string? ResolvePythonBinary(string? preferred, string? repoRoot = null)
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var rawCandidates = new List<string>();

        if (!string.IsNullOrWhiteSpace(preferred))
        {
            rawCandidates.Add(EnvironmentSupport.NormalizePath(preferred));
        }

        var envPy = Environment.GetEnvironmentVariable("BAAS_CAPTURE_PYTHON");
        if (!string.IsNullOrWhiteSpace(envPy))
        {
            rawCandidates.Add(EnvironmentSupport.NormalizePath(envPy));
        }

        if (!string.IsNullOrWhiteSpace(repoRoot))
        {
            var normRepo = EnvironmentSupport.NormalizePath(repoRoot);
            rawCandidates.Add(Path.Combine(normRepo, ".venv", "Scripts", "python.exe"));
            rawCandidates.Add(Path.Combine(normRepo, "venv", "Scripts", "python.exe"));
            rawCandidates.Add(Path.Combine(normRepo, "env", "python.exe"));
            rawCandidates.Add(Path.Combine(normRepo, "toolkit", "python", "python.exe"));
        }

        // Dedicated app venv (created by the 1-click PowerShell setup snippet)
        rawCandidates.Add(Path.Combine(localApp, "BAASCapture", ".venv", "Scripts", "python.exe"));

        var venv = Environment.GetEnvironmentVariable("VIRTUAL_ENV");
        if (!string.IsNullOrWhiteSpace(venv))
        {
            rawCandidates.Add(Path.Combine(venv, "Scripts", "python.exe"));
        }

        var conda = Environment.GetEnvironmentVariable("CONDA_PREFIX");
        if (!string.IsNullOrWhiteSpace(conda))
        {
            rawCandidates.Add(Path.Combine(conda, "python.exe"));
        }

        // Standard Windows Python & Conda installations
        rawCandidates.Add(Path.Combine(home, "BAAS-Runtime", ".venv", "Scripts", "python.exe"));
        rawCandidates.Add(Path.Combine(home, "miniforge3", "python.exe"));
        rawCandidates.Add(Path.Combine(home, "miniconda3", "python.exe"));
        rawCandidates.Add(Path.Combine(home, "anaconda3", "python.exe"));

        // PATH lookup
        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var seg in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            var trimmed = seg.Trim().Trim('"');
            if (trimmed.Contains("WindowsApps", StringComparison.OrdinalIgnoreCase)) continue;
            var cand = Path.Combine(trimmed, "python.exe");
            if (File.Exists(cand))
            {
                rawCandidates.Add(cand);
            }
        }

        // Standard per-user Python installations (%LOCALAPPDATA%\Programs\Python\Python*)
        var pyPrograms = Path.Combine(localApp, "Programs", "Python");
        if (Directory.Exists(pyPrograms))
        {
            try
            {
                foreach (var dir in Directory.EnumerateDirectories(pyPrograms, "Python*").OrderByDescending(d => d, StringComparer.OrdinalIgnoreCase))
                {
                    rawCandidates.Add(Path.Combine(dir, "python.exe"));
                }
            }
            catch
            {
                // Ignore directory access issues
            }
        }

        // Python Launcher (`py -0p`) discovery
        rawCandidates.AddRange(QueryPyLauncherPaths());

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var raw in rawCandidates)
        {
            var norm = EnvironmentSupport.NormalizePath(raw);
            if (string.IsNullOrEmpty(norm) || !seen.Add(norm)) continue;
            if (!File.Exists(norm)) continue;
            if (PythonHasCv2AndNumpy(norm))
            {
                return norm;
            }
        }
        return null;
    }

    private static IEnumerable<string> QueryPyLauncherPaths()
    {
        var results = new List<string>();
        try
        {
            var psi = new ProcessStartInfo("py.exe", "-0p")
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            using var p = Process.Start(psi);
            if (p is null) return results;
            var output = p.StandardOutput.ReadToEnd();
            p.WaitForExit(2000);
            foreach (var line in output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
            {
                var idx = line.IndexOf(":\\", StringComparison.Ordinal);
                if (idx >= 1)
                {
                    var pathPart = line[(idx - 1)..].Trim();
                    if (pathPart.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && File.Exists(pathPart))
                    {
                        results.Add(pathPart);
                    }
                }
            }
        }
        catch
        {
            // py launcher not installed
        }
        return results;
    }

    private static bool PythonHasCv2AndNumpy(string pythonPath)
    {
        try
        {
            var psi = new ProcessStartInfo(pythonPath)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            psi.ArgumentList.Add("-c");
            psi.ArgumentList.Add("import importlib.util, sys; sys.exit(0 if importlib.util.find_spec('cv2') and importlib.util.find_spec('numpy') else 1)");
            using var p = Process.Start(psi);
            if (p is null) return false;
            if (!p.WaitForExit(4000))
            {
                try { p.Kill(entireProcessTree: true); } catch { }
                return false;
            }
            return p.ExitCode == 0;
        }
        catch
        {
            return false;
        }
    }

    public async Task<(Uri Url, string PythonPath)> StartAsync(
        string repoRoot,
        string? preferredPython,
        string? cachedPython = null,
        CancellationToken ct = default)
    {
        Stop();

        var scriptPath = ResolveBackendScript();
        if (string.IsNullOrEmpty(scriptPath))
        {
            throw new BackendLaunchException(
                BackendLaunchErrorKind.BackendScriptNotFound,
                "未找到共享后端脚本 backend/server.py。"
            );
        }

        // Fast warm-start path: launch preferred or last-known-good Python directly without spawning a probe subprocess.
        // server.py validates cv2/numpy via ~1ms find_spec and exits with code 42 if missing.
        string? fastCandidate = null;
        if (!string.IsNullOrWhiteSpace(preferredPython))
        {
            var norm = EnvironmentSupport.NormalizePath(preferredPython);
            if (File.Exists(norm)) fastCandidate = norm;
        }
        else if (!string.IsNullOrWhiteSpace(cachedPython))
        {
            var norm = EnvironmentSupport.NormalizePath(cachedPython);
            if (File.Exists(norm)) fastCandidate = norm;
        }

        if (fastCandidate is not null)
        {
            try
            {
                var url = await LaunchServerAsync(scriptPath, fastCandidate, repoRoot, ct).ConfigureAwait(false);
                return (url, fastCandidate);
            }
            catch (BackendLaunchException ex) when (ex.Kind == BackendLaunchErrorKind.ExitedEarly && ex.ExitCode == 42)
            {
                // Cached/preferred interpreter no longer has cv2/numpy — fall back to full discovery.
            }
        }

        var pythonPath = await Task.Run(() => ResolvePythonBinary(preferredPython, repoRoot), ct).ConfigureAwait(false);
        if (string.IsNullOrEmpty(pythonPath))
        {
            throw new BackendLaunchException(
                BackendLaunchErrorKind.PythonNotFound,
                "未找到带 OpenCV (cv2) 与 NumPy 的 Python 环境，可复制命令一键建环境或手动指定路径。"
            );
        }

        var launchedUrl = await LaunchServerAsync(scriptPath, pythonPath, repoRoot, ct).ConfigureAwait(false);
        return (launchedUrl, pythonPath);
    }

    private async Task<Uri> LaunchServerAsync(
        string scriptPath,
        string pythonPath,
        string repoRoot,
        CancellationToken ct)
    {
        Stop();

        var psi = new ProcessStartInfo(pythonPath)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };
        psi.ArgumentList.Add("-u");
        psi.ArgumentList.Add(scriptPath);
        psi.ArgumentList.Add("--host");
        psi.ArgumentList.Add("127.0.0.1");
        psi.ArgumentList.Add("--port");
        psi.ArgumentList.Add("0");
        psi.ArgumentList.Add("--repo");
        psi.ArgumentList.Add(repoRoot ?? "");
        psi.ArgumentList.Add("--parent-pid");
        psi.ArgumentList.Add(Environment.ProcessId.ToString());
        psi.Environment["PYTHONUTF8"] = "1";
        psi.Environment["PYTHONIOENCODING"] = "utf-8";

        var proc = new Process
        {
            StartInfo = psi,
            EnableRaisingEvents = true
        };

        var readyTcs = new TaskCompletionSource<Uri>(TaskCreationOptions.RunContinuationsAsynchronously);
        var stderrBuffer = new StringBuilder();

        proc.OutputDataReceived += (_, e) =>
        {
            if (string.IsNullOrEmpty(e.Data)) return;
            if (e.Data.StartsWith("READY ", StringComparison.Ordinal))
            {
                var urlStr = e.Data["READY ".Length..].Trim();
                if (Uri.TryCreate(urlStr, UriKind.Absolute, out var uri))
                {
                    readyTcs.TrySetResult(uri);
                }
            }
        };

        proc.ErrorDataReceived += (_, e) =>
        {
            if (e.Data is null) return;
            lock (stderrBuffer)
            {
                if (stderrBuffer.Length < 4096)
                {
                    stderrBuffer.AppendLine(e.Data);
                }
            }
        };

        proc.Exited += (_, _) =>
        {
            string err;
            lock (stderrBuffer) err = stderrBuffer.ToString().Trim();
            var exitCode = 1;
            try { exitCode = proc.ExitCode; } catch { }
            var suffix = string.IsNullOrEmpty(err) ? "" : $"\n{err}";
            readyTcs.TrySetException(new BackendLaunchException(
                BackendLaunchErrorKind.ExitedEarly,
                $"本地后端异常退出 (code {exitCode})。{suffix}",
                exitCode
            ));
        };

        if (!proc.Start())
        {
            throw new BackendLaunchException(BackendLaunchErrorKind.ExitedEarly, "无法启动 Python 进程。");
        }

        _jobGuard.AssignProcess(proc);

        lock (_lock)
        {
            _process = proc;
        }

        proc.BeginOutputReadLine();
        proc.BeginErrorReadLine();

        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeoutCts.CancelAfter(TimeSpan.FromSeconds(10));

        try
        {
            var url = await readyTcs.Task.WaitAsync(timeoutCts.Token).ConfigureAwait(false);
            lock (_lock)
            {
                BaseUri = url;
            }
            return url;
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            Stop();
            string err;
            lock (stderrBuffer) err = stderrBuffer.ToString().Trim();
            var suffix = string.IsNullOrEmpty(err) ? "" : $"\n{err}";
            throw new BackendLaunchException(
                BackendLaunchErrorKind.LaunchTimedOut,
                $"本地后端启动超时。{suffix}"
            );
        }
        catch
        {
            Stop();
            throw;
        }
    }

    public void Stop()
    {
        Process? proc;
        lock (_lock)
        {
            proc = _process;
            _process = null;
            BaseUri = null;
        }

        if (proc is null) return;
        try
        {
            if (!proc.HasExited)
            {
                proc.Kill(entireProcessTree: true);
                proc.WaitForExit(1500);
            }
        }
        catch
        {
            // Ignore process already exited
        }
        finally
        {
            proc.Dispose();
        }
    }

    public void Dispose()
    {
        Stop();
        _jobGuard.Dispose();
    }
}
