using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using BAASCapture.Core;

namespace BAASCapture.Services;

/// <summary>
/// Pure Win32 Shell_NotifyIconW system tray icon + themed WPF ContextMenu.
/// Zero WinForms / System.Drawing overhead (~25 MB lower RAM than WinForms NotifyIcon).
/// </summary>
public sealed class TrayIconService : IDisposable
{
    private const uint NIM_ADD = 0x00000000;
    private const uint NIM_DELETE = 0x00000002;
    private const uint NIF_MESSAGE = 0x00000001;
    private const uint NIF_ICON = 0x00000002;
    private const uint NIF_TIP = 0x00000004;

    private const int WM_TRAY = 0x8001;
    private const int WM_LBUTTONUP = 0x0202;
    private const int WM_RBUTTONUP = 0x0205;
    private const uint IMAGE_ICON = 1;
    private const uint LR_LOADFROMFILE = 0x00000010;
    private const uint LR_DEFAULTSIZE = 0x00000040;

    private readonly Action _onToggleHud;
    private readonly Action _onCapture;
    private readonly Action _onToggleMini;
    private readonly Action _onQuit;

    private HwndSource? _messageWindow;
    private IntPtr _hIcon;
    private bool _added;
    private string? _tempIconPath;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NOTIFYICONDATAW
    {
        public uint cbSize;
        public IntPtr hWnd;
        public uint uID;
        public uint uFlags;
        public uint uCallbackMessage;
        public IntPtr hIcon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string szTip;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern bool Shell_NotifyIconW(uint dwMessage, ref NOTIFYICONDATAW lpData);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr LoadImageW(IntPtr hInst, string name, uint type, int cx, int cy, uint fuLoad);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr ExtractIconW(IntPtr hInst, string lpszExeFileName, int nIconIndex);

    public TrayIconService(
        Action onToggleHud,
        Action onCapture,
        Action onToggleMini,
        Action onQuit)
    {
        _onToggleHud = onToggleHud;
        _onCapture = onCapture;
        _onToggleMini = onToggleMini;
        _onQuit = onQuit;

        var p = new HwndSourceParameters("BAASCaptureTraySink")
        {
            Width = 0,
            Height = 0,
            WindowStyle = 0
        };
        _messageWindow = new HwndSource(p);
        _messageWindow.AddHook(WndProc);

        _hIcon = LoadTrayIconHandle();

        var data = new NOTIFYICONDATAW
        {
            cbSize = (uint)Marshal.SizeOf<NOTIFYICONDATAW>(),
            hWnd = _messageWindow.Handle,
            uID = 1,
            uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP,
            uCallbackMessage = WM_TRAY,
            hIcon = _hIcon,
            szTip = AppBrand.DisplayName
        };
        _added = Shell_NotifyIconW(NIM_ADD, ref data);
    }

    private IntPtr LoadTrayIconHandle()
    {
        // First extract application icon from our own exe (zero temp files)
        try
        {
            var exePath = Environment.ProcessPath;
            if (!string.IsNullOrEmpty(exePath) && File.Exists(exePath))
            {
                var h = ExtractIconW(IntPtr.Zero, exePath, 0);
                if (h != IntPtr.Zero && h.ToInt64() != 1)
                {
                    return h;
                }
            }
        }
        catch { }

        // Fallback: load from embedded pack resource via small temp icon
        try
        {
            var uri = new Uri("pack://application:,,,/Resources/AppIcon.ico", UriKind.Absolute);
            var streamInfo = Application.GetResourceStream(uri);
            if (streamInfo?.Stream is not null)
            {
                _tempIconPath = Path.Combine(Path.GetTempPath(), $"baascapture_tray_{Environment.ProcessId}.ico");
                using (var fs = File.Create(_tempIconPath))
                {
                    streamInfo.Stream.CopyTo(fs);
                }
                return LoadImageW(IntPtr.Zero, _tempIconPath, IMAGE_ICON, 32, 32, LR_LOADFROMFILE | LR_DEFAULTSIZE);
            }
        }
        catch { }

        return IntPtr.Zero;
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_TRAY)
        {
            var mouseMsg = lParam.ToInt32() & 0xFFFF;
            if (mouseMsg == WM_LBUTTONUP)
            {
                handled = true;
                Application.Current?.Dispatcher.BeginInvoke(_onToggleHud);
            }
            else if (mouseMsg == WM_RBUTTONUP)
            {
                handled = true;
                Application.Current?.Dispatcher.BeginInvoke(ShowTrayContextMenu);
            }
        }
        return IntPtr.Zero;
    }

    private void ShowTrayContextMenu()
    {
        var menu = new ContextMenu
        {
            Style = (Style)Application.Current.FindResource("ModernContextMenu")
        };
        var itemStyle = (Style)Application.Current.FindResource("ModernMenuItem");

        AddItem(menu, itemStyle, "显示 / 隐藏悬浮窗", _onToggleHud);
        AddItem(menu, itemStyle, "拍摄当前项", _onCapture);
        AddItem(menu, itemStyle, "切换迷你折叠态", _onToggleMini);
        menu.Items.Add(new Separator { Margin = new Thickness(4, 3, 4, 3) });
        AddItem(menu, itemStyle, $"退出 {AppBrand.DisplayName}", _onQuit);

        if (_messageWindow is not null)
        {
            SetForegroundWindow(_messageWindow.Handle);
        }
        menu.IsOpen = true;
    }

    private static void AddItem(ContextMenu menu, Style style, string header, Action callback)
    {
        var mi = new MenuItem { Header = header, Style = style };
        mi.Click += (_, _) => callback();
        menu.Items.Add(mi);
    }

    public void Dispose()
    {
        if (_added && _messageWindow is not null)
        {
            var data = new NOTIFYICONDATAW
            {
                cbSize = (uint)Marshal.SizeOf<NOTIFYICONDATAW>(),
                hWnd = _messageWindow.Handle,
                uID = 1
            };
            Shell_NotifyIconW(NIM_DELETE, ref data);
            _added = false;
        }
        if (_hIcon != IntPtr.Zero)
        {
            DestroyIcon(_hIcon);
            _hIcon = IntPtr.Zero;
        }
        if (!string.IsNullOrEmpty(_tempIconPath) && File.Exists(_tempIconPath))
        {
            try { File.Delete(_tempIconPath); } catch { }
            _tempIconPath = null;
        }
        _messageWindow?.Dispose();
        _messageWindow = null;
    }
}
