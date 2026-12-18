using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;

namespace BAASCapture.Interop;

/// <summary>
/// Makes a WPF Window behave like macOS NSPanel.nonactivatingPanel:
/// always-on-top, zero focus stealing from Android emulators on button clicks,
/// while allowing focus when clicking editable TextBoxes.
/// </summary>
public static class NonActivatingWindow
{
    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TOOLWINDOW = 0x00000080;
    private const int WS_EX_TOPMOST = 0x00000008;
    private const int WS_EX_NOACTIVATE = 0x08000000;

    private const int WM_MOUSEACTIVATE = 0x0021;
    private const int MA_ACTIVATE = 1;
    private const int MA_NOACTIVATE = 3;

    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOMOVE = 0x0002;
    private const uint SWP_NOACTIVATE = 0x0010;
    private const uint SWP_SHOWWINDOW = 0x0040;
    private static readonly IntPtr HWND_TOPMOST = new(-1);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    private static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    private static extern int GetWindowLong32(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
    private static extern int SetWindowLong32(IntPtr hWnd, int nIndex, int dwNewLong);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    private static long GetExStyle(IntPtr hwnd) =>
        IntPtr.Size == 8 ? GetWindowLongPtr64(hwnd, GWL_EXSTYLE).ToInt64() : GetWindowLong32(hwnd, GWL_EXSTYLE);

    private static void SetExStyle(IntPtr hwnd, long style)
    {
        if (IntPtr.Size == 8)
            SetWindowLongPtr64(hwnd, GWL_EXSTYLE, new IntPtr(style));
        else
            SetWindowLong32(hwnd, GWL_EXSTYLE, (int)style);
    }

    public static void Attach(Window window, bool hideFromTaskbarAltTab = true)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd == IntPtr.Zero) return;

        var exStyle = GetExStyle(hwnd);
        exStyle |= WS_EX_NOACTIVATE | WS_EX_TOPMOST;
        if (hideFromTaskbarAltTab)
        {
            exStyle |= WS_EX_TOOLWINDOW;
        }
        SetExStyle(hwnd, exStyle);

        var source = HwndSource.FromHwnd(hwnd);
        source?.AddHook((IntPtr h, int msg, IntPtr wParam, IntPtr lParam, ref bool handled) =>
        {
            if (msg == WM_MOUSEACTIVATE)
            {
                if (IsCursorOverTextInput(window))
                {
                    handled = true;
                    return new IntPtr(MA_ACTIVATE);
                }
                handled = true;
                return new IntPtr(MA_NOACTIVATE);
            }
            return IntPtr.Zero;
        });
    }

    /// <summary>
    /// Show the floating window on top without stealing foreground focus from the emulator.
    /// </summary>
    public static void ShowWithoutActivation(Window window)
    {
        window.ShowActivated = false;
        if (!window.IsVisible)
        {
            window.Show();
        }
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd != IntPtr.Zero)
        {
            SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
        }
    }

    /// <summary>
    /// Ensure a TextBox inside a non-activating Popup or floating panel can receive keyboard typing cleanly.
    /// </summary>
    public static void FocusTextInput(UIElement element)
    {
        var source = PresentationSource.FromVisual(element) as HwndSource;
        if (source is not null)
        {
            SetForegroundWindow(source.Handle);
        }
        element.Focus();
    }

    private static bool IsCursorOverTextInput(Window window)
    {
        try
        {
            if (!GetCursorPos(out var pt)) return false;
            var clientPt = window.PointFromScreen(new Point(pt.X, pt.Y));
            var hit = VisualTreeHelper.HitTest(window, clientPt)?.VisualHit;
            while (hit is not null)
            {
                if (hit is TextBoxBase or PasswordBox) return true;
                if (hit is ComboBox { IsEditable: true }) return true;
                hit = VisualTreeHelper.GetParent(hit);
            }
        }
        catch
        {
            // Ignore hit-test edge cases during layout transitions
        }
        return false;
    }
}
