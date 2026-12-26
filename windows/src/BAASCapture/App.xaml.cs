using System.Threading;
using System.Windows;
using BAASCapture.Core;
using BAASCapture.Interop;
using BAASCapture.Services;
using BAASCapture.Theme;
using BAASCapture.ViewModels;
using BAASCapture.Views;
using Microsoft.Win32;

namespace BAASCapture;

public partial class App : Application
{
    private const string SingleInstanceMutexName = "Local\\io.github.miohalationm.baascapture.singleinstance";
    private const string ShowHudEventName = "Local\\io.github.miohalationm.baascapture.showhud";

    private Mutex? _instanceMutex;
    private EventWaitHandle? _showHudEvent;
    private CancellationTokenSource? _wakeListenerCts;

    private CaptureViewModel? _vm;
    private MainWindow? _mainWindow;
    private LoupeWindow? _loupeWindow;
    private GlobalHotKeyManager? _hotKeyManager;
    private TrayIconService? _trayIcon;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        var allowMultiple = e.Args.Any(a => string.Equals(a, "--allow-multiple", StringComparison.OrdinalIgnoreCase));
        if (!allowMultiple)
        {
            _instanceMutex = new Mutex(initiallyOwned: true, SingleInstanceMutexName, out var createdNew);
            if (!createdNew)
            {
                try
                {
                    using var existingEvent = EventWaitHandle.OpenExisting(ShowHudEventName);
                    existingEvent.Set();
                }
                catch { }
                _instanceMutex.Dispose();
                _instanceMutex = null;
                Shutdown();
                return;
            }
            StartWakeListener();
        }

        _vm = new CaptureViewModel();
        ApplyThemeToAll(_vm.AppearanceMode, _vm.SurfaceMaterial);

        _mainWindow = new MainWindow(_vm);
        _hotKeyManager = new GlobalHotKeyManager(action => _vm.HandleHotKey(action));

        _mainWindow.SourceInitialized += (_, _) =>
        {
            _hotKeyManager.Attach(_mainWindow);
            RegisterHotKeys(_vm.Shortcuts);
            ApplyBackdropToWindow(_mainWindow);
        };

        _vm.OnShortcutsChanged = RegisterHotKeys;
        _vm.OnAppearanceChanged = (mode, mat) => ApplyThemeToAll(mode, mat);
        _vm.OnToggleHudVisibility = ToggleHud;
        _vm.OnToggleLoupeWindow = SetLoupeVisible;
        _vm.OnAlphaChanged = alpha =>
        {
            if (_mainWindow is not null)
            {
                Win32Backdrop.SetWindowAlpha(_mainWindow, alpha);
            }
        };

        SystemEvents.UserPreferenceChanged += OnSystemPreferenceChanged;

        _trayIcon = new TrayIconService(
            onToggleHud: ToggleHud,
            onCapture: () => _vm.HandleHotKey(HotKeyAction.Capture),
            onToggleMini: () => _vm.ToggleMiniMode(),
            onQuit: ShutdownApp
        );

        NonActivatingWindow.ShowWithoutActivation(_mainWindow);
        _ = _vm.StartAsync();
    }

    private void StartWakeListener()
    {
        _showHudEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShowHudEventName);
        _wakeListenerCts = new CancellationTokenSource();
        var token = _wakeListenerCts.Token;
        var handles = new WaitHandle[] { _showHudEvent, token.WaitHandle };

        var thread = new Thread(() =>
        {
            while (!token.IsCancellationRequested)
            {
                var signaled = WaitHandle.WaitAny(handles);
                if (signaled == 0)
                {
                    Dispatcher.BeginInvoke(ShowHud);
                }
                else
                {
                    break;
                }
            }
        })
        {
            IsBackground = true,
            Name = "SingleInstanceWakeListener"
        };
        thread.Start();
    }

    private void RegisterHotKeys(ShortcutMap map)
    {
        if (_hotKeyManager is null || _vm is null) return;
        var failed = _hotKeyManager.Register(map);
        if (failed.Count > 0)
        {
            var names = string.Join("、", failed.Select(a => $"{a.ShortTitle()}({map.SpecFor(a).DisplayString})"));
            _vm.ShowBanner($"部分热键被占用：{names}", isError: true);
        }
    }

    private void OnSystemPreferenceChanged(object sender, UserPreferenceChangedEventArgs e)
    {
        if (e.Category != UserPreferenceCategory.General || _vm is null) return;
        if (_vm.AppearanceMode == AppearanceMode.System)
        {
            Dispatcher.BeginInvoke(() => ApplyThemeToAll(_vm.AppearanceMode, _vm.SurfaceMaterial));
        }
    }

    private void ApplyThemeToAll(AppearanceMode mode, SurfaceMaterial material)
    {
        var isDark = Win32Backdrop.ResolveIsDark(mode);
        StudioTheme.Apply(Resources, isDark, material);

        if (_mainWindow is not null)
        {
            ApplyBackdropToWindow(_mainWindow);
            _mainWindow.RefreshAll();
        }
        if (_loupeWindow is not null)
        {
            ApplyBackdropToWindow(_loupeWindow);
            if (_loupeWindow.IsVisible) _loupeWindow.RefreshContent();
        }

        foreach (Window w in Windows)
        {
            if (w != _mainWindow && w != _loupeWindow)
            {
                Win32Backdrop.ApplyBackdrop(w, isDark, material);
                if (w is AuditWindow aw) aw.RefreshContent();
                else if (w is VerifyWindow vw) vw.RefreshContent();
                else if (w is SettingsWindow sw) sw.RefreshContent();
            }
        }
    }

    public void ApplyBackdropToWindow(Window window)
    {
        if (_vm is null) return;
        var isDark = Win32Backdrop.ResolveIsDark(_vm.AppearanceMode);
        Win32Backdrop.ApplyBackdrop(window, isDark, _vm.SurfaceMaterial);
    }

    private void ShowHud()
    {
        if (_mainWindow is null) return;
        NonActivatingWindow.ShowWithoutActivation(_mainWindow);
        ApplyBackdropToWindow(_mainWindow);
    }

    private void ToggleHud()
    {
        if (_mainWindow is null) return;
        if (_mainWindow.IsVisible)
        {
            _mainWindow.Hide();
            _vm?.CloseLoupe();
        }
        else
        {
            ShowHud();
        }
    }

    private void SetLoupeVisible(bool visible)
    {
        if (!visible)
        {
            _loupeWindow?.Hide();
            return;
        }
        if (_vm is null || _mainWindow is null) return;

        if (_loupeWindow is null)
        {
            _loupeWindow = new LoupeWindow(_vm);
            _loupeWindow.SourceInitialized += (_, _) =>
            {
                NonActivatingWindow.Attach(_loupeWindow, hideFromTaskbarAltTab: true);
                ApplyBackdropToWindow(_loupeWindow);
            };
        }

        _loupeWindow.PositionBesideHud(_mainWindow);
        _loupeWindow.RefreshContent();
        NonActivatingWindow.ShowWithoutActivation(_loupeWindow);
        ApplyBackdropToWindow(_loupeWindow);
    }

    public void ShutdownApp()
    {
        CleanupResources();
        Shutdown();
    }

    private void CleanupResources()
    {
        SystemEvents.UserPreferenceChanged -= OnSystemPreferenceChanged;
        _wakeListenerCts?.Cancel();
        _wakeListenerCts?.Dispose();
        _wakeListenerCts = null;
        _showHudEvent?.Dispose();
        _showHudEvent = null;
        _hotKeyManager?.Dispose();
        _hotKeyManager = null;
        _trayIcon?.Dispose();
        _trayIcon = null;
        _vm?.Dispose();
        _vm = null;
        if (_instanceMutex is not null)
        {
            try { _instanceMutex.ReleaseMutex(); } catch { }
            _instanceMutex.Dispose();
            _instanceMutex = null;
        }
    }

    protected override void OnExit(ExitEventArgs e)
    {
        CleanupResources();
        base.OnExit(e);
    }
}
