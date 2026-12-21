using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Threading;
using BAASCapture.Core;
using BAASCapture.Interop;
using BAASCapture.Services;
using Microsoft.Win32;

namespace BAASCapture.ViewModels;

public sealed class TaskGroupViewModel
{
    public string Name { get; }
    public int DoneCount { get; }
    public int TotalCount { get; }
    public string CounterText => $"{DoneCount}/{TotalCount}";
    public List<TaskRowViewModel> Items { get; }

    public TaskGroupViewModel(string name, List<TaskRowViewModel> items)
    {
        Name = name;
        Items = items;
        TotalCount = items.Count;
        DoneCount = items.Count(i => i.Task.IsCaptured);
    }
}

public sealed class TaskRowViewModel
{
    public CaptureTaskItem Task { get; }
    public bool IsActive { get; }
    public bool IsSkipped { get; }

    public string IndexText => $"{Task.Index}.";
    public string Title => Task.Title;
    public string Key => Task.Key;
    public bool IsCaptured => Task.IsCaptured;
    public bool HasAuditBadge => !Task.IsCaptured && Task.Audit.Issues.Count > 0;

    public string AuditShortBadge
    {
        get
        {
            var issues = Task.Audit.Issues;
            if (issues.Contains("missing")) return "缺";
            if (issues.Contains("underscore_filename")) return "命名";
            if (issues.Contains("size_mismatch")) return "尺寸";
            return "待修";
        }
    }

    public string StatusKind
    {
        get
        {
            if (Task.Capture is { } cap)
            {
                if (cap.Quality.IsError) return "error";
                if (cap.Quality.IsWarning) return "warning";
                return "done";
            }
            if (IsActive) return "active";
            if (IsSkipped) return "skipped";
            return "pending";
        }
    }

    public TaskRowViewModel(CaptureTaskItem task, bool isActive, bool isSkipped)
    {
        Task = task;
        IsActive = isActive;
        IsSkipped = isSkipped;
    }
}

public sealed class CaptureViewModel : INotifyPropertyChanged, IDisposable
{
    private readonly BackendProcessManager _processManager = new();
    private BackendClient? _client;
    private DispatcherTimer? _healthTimer;
    private DispatcherTimer? _hudSyncTimer;
    private int? _lastSeenControlSeq;
    private double _lastSeenPlansMtime;
    private (string Repo, string Locale, string Module) Scope => (RepoRoot, SelectedLocale, SelectedModule);
    private (string, string, string)? _loadedScope;
    private bool _isEditingFrame;
    private bool _pollingHud;
    private int _requestId;
    private DateTimeOffset _lastAutoDeviceProbe = DateTimeOffset.MinValue;

    // Persistent settings
    private string _repoRoot = "";
    private List<string> _recentRepos = new();
    private string _pythonPath = "";
    private string _cachedPythonPath = "";
    private string _adbPath = "";
    private string _selectedSerial = "";
    private string _selectedLocale = "Global_zh-tw";
    private string _selectedModule = "total_assault";
    private ShortcutMap _shortcuts = new();
    private bool _soundEnabled = true;
    private AppearanceMode _appearanceMode = AppearanceMode.System;
    private SurfaceMaterial _surfaceMaterial = SurfaceMaterial.Mica;
    private bool _autoDimOnUnfocus;
    private bool _isMiniMode;
    private bool _isHudHovered = true;

    // Backend & Device state
    private bool _backendReady;
    private string _backendStatusText = "正在启动本地引擎…";
    private string? _backendError;
    private bool _backendErrorIsMissingPython;
    private string _resolvedPythonPath = "";
    private string _resolvedAdbPath = "";
    private List<ADBDevice> _devices = new();
    private bool _adbAvailable = true;
    private DeviceHealth _deviceHealth = DeviceHealth.Disconnected;
    private bool _isScanningDevices;

    // Repo & Session state
    private RepoAuditSummary? _auditSummary;
    private List<ModuleSummary> _modules = new();
    private SessionNavigator _navigator = new();
    private string _sessionDir = "";
    private string _moduleDisplayName = "";
    private string _modulePriority = "";
    private string? _planSource;
    private string _gitBranch = "";
    private List<string> _gitBranches = new();
    private int _gitDirtyCount;
    private List<string> _gitDirtyFiles = new();

    // Capture & UI state
    private bool _isCapturing;
    private bool _isVerifying;
    private string? _statusBanner;
    private bool _statusBannerIsError;
    public enum CaptureResult { Saved, Warning, Failed }
    public (string CapturedAt, long Milliseconds)? LastTiming { get; private set; }
    public int TaskRevision { get; private set; }
    private bool _showLoupe;
    private VerifyReport? _verifyReport;

    public event PropertyChangedEventHandler? PropertyChanged;

    // Window & controller callbacks
    public Action<bool>? OnToggleLoupeWindow;
    public Action? OnToggleHudVisibility;
    public Action<ShortcutMap>? OnShortcutsChanged;
    public Action<AppearanceMode, SurfaceMaterial>? OnAppearanceChanged;
    public Action<double>? OnAlphaChanged;
    public Action<bool>? OnMiniModeChanged;
    public Action? OnOpenDevicePopoverRequested;
    public Action? OnOpenVerifyWindowRequested;
    public Action? OnLoupeContentUpdated;
    public Action<CaptureResult>? OnCaptureFlash;
    public Action<string?>? OnActiveKeyChanged;

    public CaptureViewModel()
    {
        var saved = SettingsStore.Load();
        var discovered = EnvironmentSupport.DiscoverBAASRepos(saved.RepoRoot, saved.RecentRepos);
        string initialRepo;
        if (EnvironmentSupport.IsValidBAASRepo(saved.RepoRoot))
        {
            initialRepo = EnvironmentSupport.NormalizePath(saved.RepoRoot);
        }
        else
        {
            initialRepo = discovered.FirstOrDefault() ?? "";
        }

        var mergedRecents = saved.RecentRepos.Where(EnvironmentSupport.IsValidBAASRepo).ToList();
        foreach (var found in discovered)
        {
            mergedRecents = EnvironmentSupport.UpdateRecentRepos(mergedRecents, found);
        }
        if (!string.IsNullOrEmpty(initialRepo))
        {
            mergedRecents = EnvironmentSupport.UpdateRecentRepos(mergedRecents, initialRepo);
        }

        _repoRoot = initialRepo;
        _recentRepos = mergedRecents;
        _pythonPath = saved.PythonPath ?? "";
        _cachedPythonPath = saved.CachedPythonPath ?? "";
        _adbPath = saved.AdbPath ?? "";
        _selectedSerial = saved.SelectedSerial ?? "";
        _selectedLocale = string.IsNullOrWhiteSpace(saved.SelectedLocale) ? "Global_zh-tw" : saved.SelectedLocale;
        _selectedModule = string.IsNullOrWhiteSpace(saved.SelectedModule) ? "total_assault" : saved.SelectedModule;
        _soundEnabled = saved.SoundEnabled;
        _appearanceMode = saved.AppearanceMode;
        _surfaceMaterial = saved.SurfaceMaterial;
        _autoDimOnUnfocus = saved.AutoDimOnUnfocus;
        _shortcuts = saved.Shortcuts ?? new ShortcutMap();
    }

    // Properties
    public string RepoRoot { get => _repoRoot; set { if (Set(ref _repoRoot, value)) { Notify(nameof(HasValidRepo)); Notify(nameof(RepoShortName)); } } }
    public List<string> RecentRepos { get => _recentRepos; private set => Set(ref _recentRepos, value); }
    public string PythonPath { get => _pythonPath; set => Set(ref _pythonPath, value); }
    public string AdbPath { get => _adbPath; set => Set(ref _adbPath, value); }
    public string SelectedSerial { get => _selectedSerial; set { if (Set(ref _selectedSerial, value)) Notify(nameof(CurrentDeviceButtonLabel)); } }
    public string SelectedLocale { get => _selectedLocale; set { if (Set(ref _selectedLocale, value)) Notify(nameof(ShortSelectedLocale)); } }
    public string SelectedModule { get => _selectedModule; set => Set(ref _selectedModule, value); }
    public ShortcutMap Shortcuts { get => _shortcuts; private set => Set(ref _shortcuts, value); }
    public bool SoundEnabled { get => _soundEnabled; set { if (Set(ref _soundEnabled, value)) SavePreferences(); } }
    public AppearanceMode AppearanceMode { get => _appearanceMode; private set => Set(ref _appearanceMode, value); }
    public SurfaceMaterial SurfaceMaterial { get => _surfaceMaterial; private set => Set(ref _surfaceMaterial, value); }
    public bool AutoDimOnUnfocus { get => _autoDimOnUnfocus; private set => Set(ref _autoDimOnUnfocus, value); }
    public bool IsMiniMode { get => _isMiniMode; private set => Set(ref _isMiniMode, value); }
    public bool IsHudHovered { get => _isHudHovered; private set => Set(ref _isHudHovered, value); }

    public bool BackendReady { get => _backendReady; private set => Set(ref _backendReady, value); }
    public string BackendStatusText { get => _backendStatusText; private set => Set(ref _backendStatusText, value); }
    public string? BackendError { get => _backendError; private set => Set(ref _backendError, value); }
    public bool BackendErrorIsMissingPython { get => _backendErrorIsMissingPython; private set => Set(ref _backendErrorIsMissingPython, value); }
    public string ResolvedPythonPath { get => _resolvedPythonPath; private set => Set(ref _resolvedPythonPath, value); }
    public string ResolvedAdbPath { get => _resolvedAdbPath; private set => Set(ref _resolvedAdbPath, value); }
    public List<ADBDevice> Devices { get => _devices; private set { if (Set(ref _devices, value)) Notify(nameof(CurrentDeviceButtonLabel)); } }
    public bool AdbAvailable { get => _adbAvailable; private set => Set(ref _adbAvailable, value); }
    public DeviceHealth DeviceHealth { get => _deviceHealth; private set { if (Set(ref _deviceHealth, value)) Notify(nameof(AllDeviceChecksOk)); } }
    public bool IsScanningDevices { get => _isScanningDevices; private set => Set(ref _isScanningDevices, value); }

    public RepoAuditSummary? AuditSummary { get => _auditSummary; private set { if (Set(ref _auditSummary, value)) Notify(nameof(Locales)); } }
    public List<ModuleSummary> Modules { get => _modules; private set => Set(ref _modules, value); }
    public SessionNavigator Navigator { get => _navigator; private set { _navigator = value; NotifyNavigatorChanged(); } }
    public string SessionDir { get => _sessionDir; private set => Set(ref _sessionDir, value); }
    public string ModuleDisplayName { get => _moduleDisplayName; private set => Set(ref _moduleDisplayName, value); }
    public string ModulePriority { get => _modulePriority; private set => Set(ref _modulePriority, value); }
    public string? PlanSource { get => _planSource; private set => Set(ref _planSource, value); }
    public string GitBranch { get => _gitBranch; private set => Set(ref _gitBranch, value); }
    public List<string> GitBranches { get => _gitBranches; private set => Set(ref _gitBranches, value); }
    public int GitDirtyCount { get => _gitDirtyCount; private set => Set(ref _gitDirtyCount, value); }
    public List<string> GitDirtyFiles { get => _gitDirtyFiles; private set => Set(ref _gitDirtyFiles, value); }

    public bool IsCapturing { get => _isCapturing; private set => Set(ref _isCapturing, value); }
    public bool IsVerifying { get => _isVerifying; private set => Set(ref _isVerifying, value); }
    public string? StatusBanner { get => _statusBanner; private set => Set(ref _statusBanner, value); }
    public bool StatusBannerIsError { get => _statusBannerIsError; private set => Set(ref _statusBannerIsError, value); }
    public bool ShowLoupe { get => _showLoupe; private set => Set(ref _showLoupe, value); }
    public VerifyReport? VerifyReport { get => _verifyReport; private set => Set(ref _verifyReport, value); }

    public bool HasValidRepo => EnvironmentSupport.IsValidBAASRepo(RepoRoot);
    public string RepoShortName => string.IsNullOrWhiteSpace(RepoRoot) ? "未选择仓库" : Path.GetFileName(RepoRoot);
    public bool AllDeviceChecksOk => DeviceHealth.Connected && DeviceHealth.ResolutionOk && DeviceHealth.PointerLocationOff;

    public IReadOnlyList<string> Locales =>
        AuditSummary?.Locales is { Count: > 0 } list
            ? list
            : new[] { "Global_zh-tw", "Global_ko-kr", "Global_en-us", "CN", "JP" };

    public string ShortSelectedLocale => ShortLocale(SelectedLocale);

    public static string ShortLocale(string loc) => loc switch
    {
        "Global_zh-tw" => "繁中",
        "Global_ko-kr" => "韩文",
        "Global_en-us" => "英文",
        "CN" => "CN",
        "JP" => "JP",
        _ => loc
    };

    public string CurrentDeviceButtonLabel
    {
        get
        {
            var dev = Devices.FirstOrDefault(d => d.Serial == SelectedSerial);
            if (dev is not null)
            {
                return dev.Serial.Replace("127.0.0.1:", ":", StringComparison.Ordinal);
            }
            if (!string.IsNullOrWhiteSpace(SelectedSerial))
            {
                return SelectedSerial.Replace("127.0.0.1:", ":", StringComparison.Ordinal);
            }
            return "未连接";
        }
    }

    public bool GapsOnly
    {
        get => Navigator.GapsOnly;
        set
        {
            if (Navigator.GapsOnly == value) return;
            Navigator.GapsOnly = value;
            Navigator.EnsureValidActiveKey();
            NotifyNavigatorChanged();
        }
    }

    public List<TaskGroupViewModel> GroupedTasks
    {
        get
        {
            var order = new List<string>();
            var dict = new Dictionary<string, List<TaskRowViewModel>>(StringComparer.Ordinal);
            var activeKey = Navigator.ActiveTask?.Key;
            foreach (var t in Navigator.VisibleTasks)
            {
                if (!dict.TryGetValue(t.Group, out var list))
                {
                    list = new List<TaskRowViewModel>();
                    dict[t.Group] = list;
                    order.Add(t.Group);
                }
                list.Add(new TaskRowViewModel(t, activeKey == t.Key, Navigator.SkippedKeys.Contains(t.Key)));
            }
            return order.Select(g => new TaskGroupViewModel(g, dict[g])).ToList();
        }
    }

    public double CompletionProgress =>
        Navigator.TotalCount > 0 ? (double)Navigator.CapturedCount / Navigator.TotalCount : 0.0;

    public void SavePreferences()
    {
        SettingsStore.Save(new AppSettings
        {
            RepoRoot = RepoRoot,
            RecentRepos = RecentRepos,
            PythonPath = PythonPath,
            CachedPythonPath = _cachedPythonPath,
            AdbPath = AdbPath,
            SelectedSerial = SelectedSerial,
            SelectedLocale = SelectedLocale,
            SelectedModule = SelectedModule,
            SoundEnabled = SoundEnabled,
            AppearanceMode = AppearanceMode,
            SurfaceMaterial = SurfaceMaterial,
            AutoDimOnUnfocus = AutoDimOnUnfocus,
            Shortcuts = Shortcuts
        });
    }

    public void UpdateShortcut(HotKeyAction action, ShortcutSpec spec)
    {
        Shortcuts.Set(action, spec);
        SavePreferences();
        Notify(nameof(Shortcuts));
        OnShortcutsChanged?.Invoke(Shortcuts);
    }

    public void ResetShortcuts()
    {
        Shortcuts.ResetDefaults();
        SavePreferences();
        Notify(nameof(Shortcuts));
        OnShortcutsChanged?.Invoke(Shortcuts);
    }

    public void UpdateAppearance(AppearanceMode mode)
    {
        AppearanceMode = mode;
        SavePreferences();
        OnAppearanceChanged?.Invoke(AppearanceMode, SurfaceMaterial);
    }

    public void UpdateSurfaceMaterial(SurfaceMaterial material)
    {
        SurfaceMaterial = material;
        SavePreferences();
        OnAppearanceChanged?.Invoke(AppearanceMode, SurfaceMaterial);
    }

    public void UpdateAutoDim(bool enabled)
    {
        AutoDimOnUnfocus = enabled;
        SavePreferences();
        UpdatePanelAlpha();
    }

    public void SetHudHovered(bool hovered)
    {
        IsHudHovered = hovered;
        UpdatePanelAlpha();
    }

    public void UpdatePanelAlpha()
    {
        var target = (AutoDimOnUnfocus && !IsHudHovered) ? 0.76 : 1.0;
        OnAlphaChanged?.Invoke(target);
    }

    public void ToggleMiniMode()
    {
        IsMiniMode = !IsMiniMode;
        OnMiniModeChanged?.Invoke(IsMiniMode);
    }

    // MARK: - MCP, Skill & Clipboard Helpers

    private (string Python, string Script) ResolvedMcpPaths()
    {
        string python;
        if (!string.IsNullOrWhiteSpace(PythonPath))
            python = EnvironmentSupport.NormalizePath(PythonPath);
        else if (!string.IsNullOrWhiteSpace(ResolvedPythonPath))
            python = ResolvedPythonPath;
        else
            python = BackendProcessManager.ResolvePythonBinary(null, RepoRoot) ?? "python";

        var serverScript = BackendProcessManager.ResolveBackendScript();
        var mcpScript = serverScript is not null
            ? Path.Combine(Path.GetDirectoryName(serverScript)!, "mcp_server.py")
            : @"backend\mcp_server.py";
        return (python, mcpScript);
    }

    public void CopyMcpConfigSnippet()
    {
        var (python, script) = ResolvedMcpPaths();
        var snippet = EnvironmentSupport.BuildPortableMCPJSON(python, script);
        CopyToClipboard(snippet);
        ShowBanner("已复制通用 MCP JSON（自动跟随当前仓库）", isError: false);
    }

    public void CopyClaudeMcpCommand()
    {
        var (python, script) = ResolvedMcpPaths();
        var cmd = EnvironmentSupport.BuildClaudeMCPCommand(python, script);
        CopyToClipboard(cmd);
        ShowBanner("已复制 Claude Code 注册命令", isError: false);
    }

    public void CopyPythonSetupCommand()
    {
        CopyToClipboard(EnvironmentSupport.BuildPythonSetupCommand());
        ShowBanner("已复制 PowerShell 建环境命令，执行后点击重试", isError: false);
    }

    public void CopySkillDocument()
    {
        var skillPath = BackendProcessManager.ResolveSkillFilePath();
        if (string.IsNullOrEmpty(skillPath) || !File.Exists(skillPath))
        {
            ShowBanner("未找到 SKILL.md", isError: true);
            return;
        }
        try
        {
            CopyToClipboard(File.ReadAllText(skillPath));
            ShowBanner("已复制 Skill 文档", isError: false);
        }
        catch (Exception ex)
        {
            ShowBanner($"读取 Skill 失败：{ex.Message}", isError: true);
        }
    }

    public void RevealSkillFolder()
    {
        var skillPath = BackendProcessManager.ResolveSkillFilePath();
        if (string.IsNullOrEmpty(skillPath) || !File.Exists(skillPath))
        {
            ShowBanner("未找到 Skill 目录", isError: true);
            return;
        }
        try
        {
            Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{skillPath}\"") { UseShellExecute = true });
        }
        catch (Exception ex)
        {
            ShowBanner($"打开目录失败：{ex.Message}", isError: true);
        }
    }

    public void CopyAgentWorkflowPrompt()
    {
        var prompt = WorkflowPromptBuilder.BuildAgentPrompt(
            locale: SelectedLocale,
            module: SelectedModule,
            capturedCount: Navigator.CapturedCount,
            totalCount: Navigator.TotalCount,
            sessionDir: SessionDir,
            gitBranch: GitBranch,
            repoRoot: RepoRoot
        );
        CopyToClipboard(prompt);
        ShowBanner("已复制任务提示词", isError: false);
    }

    public void CopySessionPath()
    {
        if (string.IsNullOrEmpty(SessionDir)) return;
        CopyToClipboard(SessionDir);
        ShowBanner("已复制目录", isError: false);
    }

    public void RevealSessionInExplorer()
    {
        if (string.IsNullOrEmpty(SessionDir)) return;
        try
        {
            Directory.CreateDirectory(SessionDir);
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{SessionDir}\"") { UseShellExecute = true });
        }
        catch (Exception ex)
        {
            ShowBanner($"打开目录失败：{ex.Message}", isError: true);
        }
    }

    public void CopyDiagnosticSummary()
    {
        var raw = $"""
            App: {AppBrand.DisplayName} {AppBrand.VersionDisplay} ({AppBrand.BundleIdentifier}) [Windows]
            BackendReady: {BackendReady}
            Python: {ResolvedPythonPath}
            ADB: {ResolvedAdbPath}
            Repo: {RepoRoot}
            Locale/Module: {SelectedLocale} / {SelectedModule}
            DeviceConnected: {DeviceHealth.Connected} ({DeviceHealth.Width}x{DeviceHealth.Height}, ptrOff={DeviceHealth.PointerLocationOff})
            Progress: {Navigator.CapturedCount}/{Navigator.TotalCount}
            """;
        CopyToClipboard(DiagnosticRedactor.Redact(raw));
        ShowBanner("已复制诊断信息", isError: false);
    }

    public static void CopyToClipboard(string text)
    {
        try
        {
            Clipboard.SetDataObject(text, true);
        }
        catch
        {
            // Transient clipboard contention on Windows
        }
    }

    // MARK: - Repo, Python, ADB Selection

    public async Task<bool> SwitchRepoAsync(string rawPath)
    {
        var norm = EnvironmentSupport.NormalizePath(rawPath);
        if (!EnvironmentSupport.IsValidBAASRepo(norm))
        {
            ShowBanner("无效仓库：未找到 src/images/*/x_y_range/", isError: true);
            return false;
        }
        RepoRoot = norm;
        RecentRepos = EnvironmentSupport.UpdateRecentRepos(RecentRepos, norm);
        SavePreferences();

        if (!BackendReady)
        {
            await StartAsync();
            return true;
        }

        if (_client is not null)
        {
            try
            {
                var cfg = await _client.UpdateConfigAsync(lastRepo: norm);
                ResolvedAdbPath = cfg.ResolvedAdbPath;
            }
            catch { }
        }
        await ReloadRepoAndSessionAsync();
        await SyncHudStateAsync(applyRemoteControl: false);
        ShowBanner($"已切换仓库 {RepoShortName}", isError: false);
        return true;
    }

    public async Task HandleDroppedPathsAsync(string[] paths)
    {
        var first = paths.FirstOrDefault();
        if (string.IsNullOrWhiteSpace(first) || !Directory.Exists(first))
        {
            ShowBanner("请拖入 BAAS 仓库文件夹", isError: true);
            return;
        }
        await SwitchRepoAsync(first);
    }

    public void ChooseRepoWithDialog(Window? owner = null)
    {
        var dlg = new OpenFolderDialog
        {
            Title = "选择 blue_archive_auto_script 仓库目录",
            Multiselect = false
        };
        if (Directory.Exists(RepoRoot))
        {
            dlg.InitialDirectory = RepoRoot;
        }
        var ok = owner is not null ? dlg.ShowDialog(owner) : dlg.ShowDialog();
        if (ok == true && !string.IsNullOrWhiteSpace(dlg.FolderName))
        {
            _ = SwitchRepoAsync(dlg.FolderName);
        }
    }

    public void ChoosePythonWithDialog(Window? owner = null)
    {
        var dlg = new OpenFileDialog
        {
            Title = "选择带 OpenCV 的 Python 可执行文件",
            Filter = "Python 可执行文件 (python.exe)|python.exe|可执行文件 (*.exe)|*.exe|所有文件 (*.*)|*.*",
            Multiselect = false
        };
        var ok = owner is not null ? dlg.ShowDialog(owner) : dlg.ShowDialog();
        if (ok == true && !string.IsNullOrWhiteSpace(dlg.FileName))
        {
            PythonPath = dlg.FileName;
            SavePreferences();
            _ = StartAsync();
        }
    }

    public void ChooseAdbWithDialog(Window? owner = null)
    {
        var dlg = new OpenFileDialog
        {
            Title = "选择 adb.exe 可执行文件",
            Filter = "ADB 可执行文件 (*adb*.exe)|*adb*.exe|可执行文件 (*.exe;*.bat)|*.exe;*.bat|所有文件 (*.*)|*.*",
            Multiselect = false
        };
        var ok = owner is not null ? dlg.ShowDialog(owner) : dlg.ShowDialog();
        if (ok == true && !string.IsNullOrWhiteSpace(dlg.FileName))
        {
            AdbPath = dlg.FileName;
            SavePreferences();
            _ = ApplyAdbPathAsync();
        }
    }

    public async Task ApplyAdbPathAsync()
    {
        SavePreferences();
        if (_client is null) return;
        try
        {
            var cfg = await _client.UpdateConfigAsync(adbPath: AdbPath);
            ResolvedAdbPath = cfg.ResolvedAdbPath;
            await RefreshDevicesAsync(probeLocal: false);
            if (Devices.Count == 0)
            {
                await RefreshDevicesAsync(probeLocal: true);
            }
            ShowBanner($"已更新 ADB：{cfg.ResolvedAdbPath}", isError: false);
        }
        catch (Exception ex)
        {
            ShowBanner(ex.Message, isError: true);
        }
    }

    // MARK: - Lifecycle & Startup

    public async Task StartAsync()
    {
        BackendReady = false;
        _loadedScope = null;
        BackendError = null;
        BackendErrorIsMissingPython = false;
        BackendStatusText = "正在启动共享引擎…";

        try
        {
            var (url, pyPath) = await _processManager.StartAsync(
                repoRoot: RepoRoot,
                preferredPython: string.IsNullOrWhiteSpace(PythonPath) ? null : PythonPath,
                cachedPython: string.IsNullOrWhiteSpace(_cachedPythonPath) ? null : _cachedPythonPath
            );
            _client?.Dispose();
            var newClient = new BackendClient(url);
            _client = newClient;
            ResolvedPythonPath = pyPath;
            _cachedPythonPath = pyPath;
            SavePreferences();
            BackendReady = true;
            BackendStatusText = "就绪";

            if (HasValidRepo)
            {
                // Critical path first: load current module tasks + module list in parallel
                await Task.WhenAll(ReloadTasksAsync(), LoadModulesOnlyAsync());

                // Non-blocking background sync: config, ADB discovery, 5-server audit, Git state
                _ = SyncConfigAndDevicesAsync(newClient);
                _ = RefreshAuditOnlyAsync(newClient);
                _ = SyncHudStateAsync(applyRemoteControl: false);
            }
            else
            {
                try
                {
                    var cfg = await newClient.UpdateConfigAsync(lastRepo: null, adbPath: AdbPath);
                    ResolvedAdbPath = cfg.ResolvedAdbPath;
                    if (!string.IsNullOrWhiteSpace(cfg.LastRepo) && EnvironmentSupport.IsValidBAASRepo(cfg.LastRepo))
                    {
                        RepoRoot = EnvironmentSupport.NormalizePath(cfg.LastRepo);
                        RecentRepos = EnvironmentSupport.UpdateRecentRepos(RecentRepos, RepoRoot);
                        SavePreferences();
                        await ReloadRepoAndSessionAsync();
                        _ = SyncHudStateAsync(applyRemoteControl: false);
                    }
                    else
                    {
                        AuditSummary = null;
                        Modules = new List<ModuleSummary>();
                        Navigator = new SessionNavigator();
                    }
                }
                catch { }
                _ = SyncDevicesOnLaunchAsync();
            }

            StartPollingTimers();
        }
        catch (BackendLaunchException ex)
        {
            BackendErrorIsMissingPython = ex.Kind == BackendLaunchErrorKind.PythonNotFound;
            BackendError = ex.Message;
            BackendStatusText = "引擎启动失败";
        }
        catch (Exception ex)
        {
            BackendError = ex.Message;
            BackendStatusText = "引擎启动失败";
        }
    }

    private async Task LoadModulesOnlyAsync()
    {
        if (_client is null) return;
        try
        {
            var modResp = await _client.ListModulesAsync(RepoRoot, SelectedLocale);
            Modules = modResp.Modules;
            if (modResp.Modules.Count > 0 && !modResp.Modules.Any(m => m.Id == SelectedModule))
            {
                SelectedModule = modResp.Modules[0].Id;
                SavePreferences();
                await ReloadTasksAsync();
            }
        }
        catch { }
    }

    private async Task RefreshAuditOnlyAsync(BackendClient client)
    {
        try
        {
            var audit = await client.RepoAuditAsync(RepoRoot);
            AuditSummary = audit;
            if (audit.Locales.Count > 0 && !audit.Locales.Contains(SelectedLocale))
            {
                SelectedLocale = audit.Locales[0];
                SavePreferences();
                await ReloadModulesAndTasksAsync();
            }
        }
        catch { }
    }

    private async Task SyncConfigAndDevicesAsync(BackendClient client)
    {
        try
        {
            var cfg = await client.UpdateConfigAsync(
                lastRepo: HasValidRepo ? RepoRoot : null,
                adbPath: AdbPath
            );
            ResolvedAdbPath = cfg.ResolvedAdbPath;
        }
        catch { }
        await SyncDevicesOnLaunchAsync();
    }

    private async Task SyncDevicesOnLaunchAsync()
    {
        await RefreshDevicesAsync(probeLocal: false);
        if (Devices.Count == 0)
        {
            await RefreshDevicesAsync(probeLocal: true);
        }
    }

    private void StartPollingTimers()
    {
        _healthTimer?.Stop();
        _healthTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(15) };
        _healthTimer.Tick += async (_, _) =>
        {
            // Re-probe when a saved emulator was started after BAAS Capture.
            // A connected device keeps the cheap health-only path.
            if (DeviceHealth.Connected)
                await RefreshDeviceHealthAsync();
            else if (DateTimeOffset.UtcNow - _lastAutoDeviceProbe >= TimeSpan.FromSeconds(30))
            {
                _lastAutoDeviceProbe = DateTimeOffset.UtcNow;
                await RefreshDevicesAsync(probeLocal: true);
            }
        };
        _healthTimer.Start();

        _hudSyncTimer?.Stop();
        _hudSyncTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        _hudSyncTimer.Tick += async (_, _) => await SyncHudStateAsync(applyRemoteControl: true);
        _hudSyncTimer.Start();
    }

    public void Shutdown()
    {
        _healthTimer?.Stop();
        _healthTimer = null;
        _hudSyncTimer?.Stop();
        _hudSyncTimer = null;
        _client?.Dispose();
        _client = null;
        _processManager.Stop();
    }

    public void Dispose()
    {
        Shutdown();
        _processManager.Dispose();
    }

    // MARK: - HUD Sync, Devices, Audit, Tasks

    public async Task SyncHudStateAsync(bool applyRemoteControl)
    {
        if (_client is null) return;
        if (applyRemoteControl)
        {
            if (_pollingHud || IsCapturing || _isEditingFrame) return;
            _pollingHud = true;
        }
        var repo = RepoRoot;
        var client = _client;
        HUDStateResponse state;
        try
        {
            state = await client.HudStateAsync(repo, cachedGit: applyRemoteControl);
        }
        catch
        {
            return;
        }
        finally
        {
            if (applyRemoteControl) _pollingHud = false;
        }
        if (repo != RepoRoot || client != _client) return;

        if (applyRemoteControl && (IsCapturing || _isEditingFrame)) return;
        GitBranch = state.Git.Branch;
        var branches = state.Git.Branches ?? new List<string>();
        if (!GitBranches.SequenceEqual(branches)) GitBranches = branches;
        GitDirtyCount = state.Git.DirtyCount;
        if (!GitDirtyFiles.SequenceEqual(state.Git.DirtyFiles)) GitDirtyFiles = state.Git.DirtyFiles;

        if (_lastSeenControlSeq is null)
        {
            _lastSeenControlSeq = state.Seq;
            _lastSeenPlansMtime = state.PlansMtime;
            return;
        }

        if (applyRemoteControl && state.Seq > _lastSeenControlSeq.Value)
        {
            var previousRevision = TaskRevision;
            var changedRepo = false;
            if (!string.IsNullOrWhiteSpace(state.Repo) && EnvironmentSupport.IsValidBAASRepo(state.Repo))
            {
                var norm = EnvironmentSupport.NormalizePath(state.Repo);
                if (!string.Equals(norm, RepoRoot, StringComparison.OrdinalIgnoreCase))
                {
                    RepoRoot = norm;
                    RecentRepos = EnvironmentSupport.UpdateRecentRepos(RecentRepos, norm);
                    changedRepo = true;
                }
            }

            var changedLocaleOrMod = false;
            if (!string.IsNullOrWhiteSpace(state.Locale) && state.Locale != SelectedLocale)
            {
                SelectedLocale = state.Locale;
                changedLocaleOrMod = true;
            }
            if (!string.IsNullOrWhiteSpace(state.Module) && state.Module != SelectedModule)
            {
                SelectedModule = state.Module;
                changedLocaleOrMod = true;
            }
            if (state.GapsOnly.HasValue)
            {
                Navigator.GapsOnly = state.GapsOnly.Value;
            }
            SavePreferences();

            if (changedRepo)
                await ReloadRepoAndSessionAsync();
            else if (changedLocaleOrMod)
                await ReloadModulesAndTasksAsync();
            else if (HasValidRepo)
                await ReloadTasksAsync();

            if (TaskRevision == previousRevision || Scope != _loadedScope) return;
            _lastSeenControlSeq = state.Seq;
            _lastSeenPlansMtime = state.PlansMtime;
            if (!string.IsNullOrWhiteSpace(state.ActiveKey))
            {
                SelectTask(state.ActiveKey);
            }
            if (!string.IsNullOrWhiteSpace(state.Note))
            {
                ShowBanner(state.Note, isError: false);
            }
            return;
        }

        if (state.PlansMtime != _lastSeenPlansMtime && HasValidRepo)
        {
            var previousRevision = TaskRevision;
            await ReloadTasksAsync();
            if (TaskRevision == previousRevision) return;
            _lastSeenPlansMtime = state.PlansMtime;
            ShowBanner("已同步 MCP 清单", isError: false);
        }
    }

    public async Task RefreshDevicesAsync(bool probeLocal)
    {
        if (_client is null) return;
        if (probeLocal) _lastAutoDeviceProbe = DateTimeOffset.UtcNow;
        IsScanningDevices = true;
        try
        {
            var resp = await _client.ListDevicesAsync(probeLocal);
            AdbAvailable = resp.AdbAvailable;
            ResolvedAdbPath = resp.AdbPath;
            Devices = resp.Devices;
            if (string.IsNullOrEmpty(SelectedSerial) || !resp.Devices.Any(d => d.Serial == SelectedSerial))
            {
                var ready = resp.Devices.FirstOrDefault(d => d.IsReady);
                if (ready is not null)
                {
                    SelectedSerial = ready.Serial;
                    SavePreferences();
                }
            }
            await RefreshDeviceHealthAsync();
            if (DeviceHealth.Connected && !DeviceHealth.PointerLocationOff)
            {
                // Pointer coordinates obscure the captured frame. The app already
                // exposes this repair explicitly, so apply it once automatically.
                await FixPointerLocationAsync();
            }
        }
        catch (Exception ex)
        {
            ShowBanner(ex.Message, isError: true);
        }
        finally
        {
            IsScanningDevices = false;
        }
    }

    public async Task<string> ConnectCustomDeviceAsync(string address)
    {
        if (_client is null) return "后端未就绪";
        try
        {
            var res = await _client.ConnectDeviceAsync(address);
            if (res.Ok)
            {
                SelectedSerial = address.Trim();
                SavePreferences();
                await RefreshDevicesAsync(probeLocal: false);
            }
            return res.Message ?? (res.Ok ? "连接成功" : "连接失败");
        }
        catch (Exception ex)
        {
            return ex.Message;
        }
    }

    public async Task ReconnectSelectedDeviceAsync()
    {
        if (string.IsNullOrWhiteSpace(SelectedSerial))
        {
            await RefreshDevicesAsync(probeLocal: true);
            return;
        }
        if (SelectedSerial.Contains(':'))
        {
            var msg = await ConnectCustomDeviceAsync(SelectedSerial);
            ShowBanner(msg, isError: !DeviceHealth.Connected);
        }
        else
        {
            await RefreshDevicesAsync(probeLocal: false);
        }
    }

    public async Task SelectDeviceAsync(string serial)
    {
        SelectedSerial = serial;
        SavePreferences();
        await RefreshDeviceHealthAsync();
    }

    public async Task RefreshDeviceHealthAsync()
    {
        if (_client is null) return;
        if (string.IsNullOrWhiteSpace(SelectedSerial))
        {
            DeviceHealth = DeviceHealth.Disconnected;
            return;
        }
        try
        {
            DeviceHealth = await _client.DeviceHealthAsync(SelectedSerial);
        }
        catch
        {
            DeviceHealth = DeviceHealth.Disconnected;
        }
    }

    public async Task FixPointerLocationAsync()
    {
        if (_client is null || string.IsNullOrWhiteSpace(SelectedSerial)) return;
        try
        {
            var res = await _client.FixPointerLocationAsync(SelectedSerial);
            ShowBanner(res.Ok ? "已关闭 pointer_location 指针显示" : (res.Message ?? "关闭失败"), isError: !res.Ok);
            await RefreshDeviceHealthAsync();
        }
        catch (Exception ex)
        {
            ShowBanner(ex.Message, isError: true);
        }
    }

    public async Task ClearCurrentPlanAsync()
    {
        if (_client is null) return;
        try
        {
            await _client.ClearPlanAsync(SelectedLocale, SelectedModule);
            await ReloadTasksAsync();
            ShowBanner("已清除 MCP 编排", isError: false);
        }
        catch (Exception ex)
        {
            ShowBanner(ex.Message, isError: true);
        }
    }

    public async Task<string?> CheckoutGitBranchAsync(string branch, string? createFrom = null)
    {
        if (_client is null) return "后端未就绪";
        try
        {
            var res = await _client.GitCheckoutAsync(RepoRoot, branch, createFrom);
            await SyncHudStateAsync(applyRemoteControl: false);
            await ReloadRepoAndSessionAsync();
            ShowBanner($"已切至 {res.Branch}", isError: false);
            return null;
        }
        catch (Exception ex)
        {
            return ex.Message;
        }
    }

    public async Task ApplyCropBoxAsync(string key, string capturedAt, int[] box)
    {
        if (_client is null || _loadedScope != Scope || IsCapturing || _isEditingFrame
            || Navigator.LastCapturedTask?.Key != key || Navigator.LastCapturedTask?.Capture?.CapturedAt != capturedAt)
        {
            ShowBanner("截图已变化或正在处理，请重新检查裁剪框", isError: true);
            return;
        }
        var requested = Scope;
        var client = _client;
        _isEditingFrame = true;
        try
        {
            var res = await client.ApplyCropAsync(RepoRoot, SelectedLocale, SelectedModule, key, box, capturedAt: capturedAt);
            if (requested != Scope || _client != client) return;
            await ReloadTasksAsync();
            ShowBanner($"已写入 {res.Result.Key} ({res.Result.Size[0]}×{res.Result.Size[1]})", isError: false);
        }
        catch (Exception ex)
        {
            ShowBanner($"写入失败：{ex.Message}", isError: true);
        }
        finally
        {
            _isEditingFrame = false;
        }
    }

    public async Task ReloadRepoAndSessionAsync()
    {
        if (_client is null) return;
        try
        {
            var audit = await _client.RepoAuditAsync(RepoRoot);
            AuditSummary = audit;
            if (audit.Locales.Count > 0 && !audit.Locales.Contains(SelectedLocale))
            {
                SelectedLocale = audit.Locales[0];
            }
            await ReloadModulesAndTasksAsync();
        }
        catch (Exception ex)
        {
            ShowBanner($"读取 BAAS 仓库失败：{ex.Message}", isError: true);
        }
    }

    public async Task SwitchLocaleAsync(string locale)
    {
        SelectedLocale = locale;
        SavePreferences();
        await ReloadModulesAndTasksAsync();
    }

    public async Task SwitchModuleAsync(string module)
    {
        SelectedModule = module;
        SavePreferences();
        await ReloadTasksAsync();
    }

    public async Task JumpToHotspotAsync(AuditHotspot hotspot)
    {
        SelectedLocale = hotspot.Locale;
        SelectedModule = hotspot.Module;
        SavePreferences();
        await ReloadModulesAndTasksAsync();
    }

    private async Task ReloadModulesAndTasksAsync()
    {
        if (_client is null) return;
        try
        {
            var modResp = await _client.ListModulesAsync(RepoRoot, SelectedLocale);
            Modules = modResp.Modules;
            if (modResp.Modules.Count > 0 && !modResp.Modules.Any(m => m.Id == SelectedModule))
            {
                SelectedModule = modResp.Modules[0].Id;
            }
            await ReloadTasksAsync();
        }
        catch (Exception ex)
        {
            ShowBanner(ex.Message, isError: true);
        }
    }

    public async Task ReloadTasksAsync()
    {
        if (_client is null) return;
        try
        {
            var requested = Scope;
            var revision = ++_requestId;
            var client = _client;
            var resp = await client.SessionTasksAsync(RepoRoot, SelectedLocale, SelectedModule);
            if (revision != _requestId || requested != Scope || client != _client) return;
            if (_loadedScope != requested && ShowLoupe) CloseLoupe();
            _loadedScope = requested;
            TaskRevision++;
            SessionDir = resp.SessionDir;
            ModuleDisplayName = resp.DisplayName;
            ModulePriority = resp.Priority;
            PlanSource = resp.PlanSource;
            var keepGapsOnly = Navigator.GapsOnly;
            Navigator = new SessionNavigator(
                tasks: resp.Tasks,
                gapsOnly: keepGapsOnly,
                activeKey: null,
                lastCapturedKey: resp.LastCapturedKey
            );
            OnLoupeContentUpdated?.Invoke();
        }
        catch (Exception ex)
        {
            ShowBanner(ex.Message, isError: true);
        }
    }

    // MARK: - Hotkey & Capture Actions

    public void HandleHotKey(HotKeyAction action)
    {
        switch (action)
        {
            case HotKeyAction.Capture:
                _ = CaptureCurrentAsync();
                break;
            case HotKeyAction.RetakeLast:
                _ = RetakeLastAsync();
                break;
            case HotKeyAction.SkipNext:
                SkipCurrent();
                break;
            case HotKeyAction.PreviousItem:
                MovePrevious();
                break;
            case HotKeyAction.ToggleLoupe:
                ToggleLoupe();
                break;
            case HotKeyAction.ToggleHud:
                OnToggleHudVisibility?.Invoke();
                break;
        }
    }

    public void SelectTask(string key)
    {
        Navigator.Select(key);
        NotifyNavigatorChanged();
    }

    public async Task CaptureCurrentAsync()
    {
        if (_client is null || IsCapturing || _isEditingFrame) return;
        if (_loadedScope != Scope)
        {
            ShowBanner("当前清单未就绪，请刷新后再拍", isError: true);
            return;
        }
        var client = _client;
        var requested = Scope;
        var task = Navigator.ActiveTask;
        var shouldAutoVerify = false;
        if (task is null)
        {
            ShowBanner("无待拍项", isError: false);
            return;
        }
        if (string.IsNullOrWhiteSpace(SelectedSerial) || !DeviceHealth.Connected)
        {
            if (SoundEnabled) SoundFeedback.PlayWarning();
            ShowBanner("未连接 ADB 设备", isError: true);
            OnOpenDevicePopoverRequested?.Invoke();
            return;
        }

        var started = Stopwatch.GetTimestamp();
        IsCapturing = true;
        if (SoundEnabled) SoundFeedback.PlayShutter();

        try
        {
            var resp = await client.CaptureAsync(
                SelectedSerial,
                RepoRoot,
                SelectedLocale,
                SelectedModule,
                task.Key
            );
            if (requested != Scope || _loadedScope != requested || client != _client) return;
            var cap = resp.Capture;
            LastTiming = (cap.CapturedAt, (long)Stopwatch.GetElapsedTime(started).TotalMilliseconds);
            _requestId++;
            Navigator.RecordCapture(cap);
            shouldAutoVerify = Navigator.IsAllCaptured;
            OnCaptureFlash?.Invoke(cap.Quality.IsError ? CaptureResult.Failed
                : cap.Quality.IsWarning ? CaptureResult.Warning : CaptureResult.Saved);
            NotifyNavigatorChanged();
            OnLoupeContentUpdated?.Invoke();

            if (cap.Quality.IsError || cap.Quality.IsWarning)
            {
                if (SoundEnabled) SoundFeedback.PlayWarning();
                var first = cap.Quality.Warnings.FirstOrDefault();
                if (first is not null)
                {
                    ShowBanner(first.Message, isError: cap.Quality.IsError);
                }
            }
            else
            {
                StatusBanner = null;
                StatusBannerIsError = false;
            }
        }
        catch (Exception ex)
        {
            if (requested != Scope || client != _client) return;
            OnCaptureFlash?.Invoke(CaptureResult.Failed);
            if (SoundEnabled) SoundFeedback.PlayWarning();
            ShowBanner($"拍摄失败：{ex.Message}", isError: true);
        }
        finally
        {
            IsCapturing = false;
            if (shouldAutoVerify)
            {
                ShowBanner("已完成全部任务，正在自动校验", isError: false);
                _ = RunVerifyAsync();
            }
        }
    }

    public async Task RetakeLastAsync()
    {
        if (Navigator.LastCapturedTask is not { } last)
        {
            ShowBanner("无可撤回项", isError: false);
            return;
        }
        await ClearCaptureAsync(last.Key, retaking: true);
    }

    public async Task ClearCaptureAsync(string key, bool retaking = false)
    {
        if (_client is null || IsCapturing || _isEditingFrame || _loadedScope != Scope) return;
        var requested = Scope;
        var client = _client;
        var capture = Navigator.Tasks.FirstOrDefault(t => t.Key == key)?.Capture;
        if (capture is null) return;
        _isEditingFrame = true;
        try
        {
            await client.ClearCaptureAsync(SelectedLocale, SelectedModule, key, capturedAt: capture.CapturedAt);
            if (requested != Scope || client != _client) return;
            _requestId++;
            Navigator.ClearCapture(key);
            NotifyNavigatorChanged();
            OnLoupeContentUpdated?.Invoke();
            if (retaking)
            {
                if (SoundEnabled) SoundFeedback.PlayStep();
                ShowBanner($"已撤回 {key}", isError: false);
            }
        }
        catch (Exception ex)
        {
            ShowBanner($"撤回失败：{ex.Message}", isError: true);
        }
        finally
        {
            _isEditingFrame = false;
        }
    }

    public void SkipCurrent()
    {
        Navigator.SkipCurrent();
        if (SoundEnabled) SoundFeedback.PlayStep();
        NotifyNavigatorChanged();
    }

    public void MovePrevious()
    {
        Navigator.MovePrevious();
        if (SoundEnabled) SoundFeedback.PlayStep();
        NotifyNavigatorChanged();
    }

    public void ToggleLoupe()
    {
        if (ShowLoupe)
            CloseLoupe();
        else
            OpenLoupe(null);
    }

    public void OpenLoupe(string? key = null)
    {
        if (!string.IsNullOrEmpty(key))
        {
            var match = Navigator.Tasks.FirstOrDefault(t => t.Key == key && t.IsCaptured);
            if (match is not null)
            {
                Navigator.LastCapturedKey = match.Key;
                NotifyNavigatorChanged();
            }
        }
        if (Navigator.LastCapturedTask is null) return;
        ShowLoupe = true;
        OnToggleLoupeWindow?.Invoke(true);
    }

    public void CloseLoupe()
    {
        ShowLoupe = false;
        OnToggleLoupeWindow?.Invoke(false);
    }

    public async Task RunVerifyAsync()
    {
        if (_client is null || IsVerifying) return;
        IsVerifying = true;
        try
        {
            VerifyReport = await _client.VerifyModuleAsync(RepoRoot, SelectedLocale, SelectedModule);
            OnOpenVerifyWindowRequested?.Invoke();
        }
        catch (Exception ex)
        {
            ShowBanner($"校验失败：{ex.Message}", isError: true);
        }
        finally
        {
            IsVerifying = false;
        }
    }

    public void ShowBanner(string message, bool isError)
    {
        StatusBanner = message;
        StatusBannerIsError = isError;
    }

    private void NotifyNavigatorChanged()
    {
        Notify(nameof(Navigator));
        Notify(nameof(GapsOnly));
        Notify(nameof(GroupedTasks));
        Notify(nameof(CompletionProgress));
        OnActiveKeyChanged?.Invoke(Navigator.ActiveKey);
    }

    private bool Set<T>(ref T field, T value, [CallerMemberName] string? prop = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(prop));
        return true;
    }

    private void Notify(string prop) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(prop));
}
