using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using BAASCapture.Core;
using Microsoft.Win32;

namespace BAASCapture.Interop;

/// <summary>
/// Native Windows 11 DWM Mica / Acrylic backdrop, rounded corners, immersive dark mode, and hover alpha helper.
/// </summary>
public static class Win32Backdrop
{
    private const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
    private const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
    private const int DWMWA_SYSTEMBACKDROP_TYPE = 38;

    private const int DWMWCP_ROUND = 2;

    private const int DWMSBT_AUTO = 0;
    private const int DWMSBT_NONE = 1;
    private const int DWMSBT_MAINWINDOW = 2;      // Mica
    private const int DWMSBT_TRANSIENTWINDOW = 3; // Acrylic
    private const int DWMSBT_TABBEDWINDOW = 4;    // Mica Alt

    private const int GWL_STYLE = -16;
    private const int GWL_EXSTYLE = -20;
    private const int WS_SYSMENU = 0x00080000;
    private const int WS_EX_LAYERED = 0x00080000;
    private const uint LWA_ALPHA = 0x00000002;
    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOMOVE = 0x0002;
    private const uint SWP_NOZORDER = 0x0004;
    private const uint SWP_NOACTIVATE = 0x0010;
    private const uint SWP_FRAMECHANGED = 0x0020;

    [StructLayout(LayoutKind.Sequential)]
    private struct MARGINS
    {
        public int Left;
        public int Right;
        public int Top;
        public int Bottom;
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);

    [DllImport("dwmapi.dll")]
    private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref MARGINS pMarInset);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    private static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

    [DllImport("user32.dll")]
    private static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint crKey, byte bAlpha, uint dwFlags);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    public static bool IsWindows11OrGreater =>
        OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000);

    public static bool SupportsSystemBackdrop =>
        OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22621);

    public static bool IsSystemDarkMode()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            var val = key?.GetValue("AppsUseLightTheme");
            if (val is int i) return i == 0;
        }
        catch
        {
            // Fallback to dark
        }
        return true;
    }

    public static bool ResolveIsDark(AppearanceMode mode) => mode switch
    {
        AppearanceMode.Dark => true,
        AppearanceMode.Light => false,
        _ => IsSystemDarkMode()
    };

    /// <summary>
    /// Apply Windows 11 DWM rounded corners, immersive dark mode, and Mica / Acrylic / Solid backdrop.
    /// </summary>
    public static void ApplyBackdrop(Window window, bool isDark, SurfaceMaterial material)
    {
        var helper = new WindowInteropHelper(window);
        var hwnd = helper.Handle;
        if (hwnd == IntPtr.Zero) return;

        // 0. Strip WS_SYSMENU so Win11 DWM never paints a ghost native caption close button in the top-right corner
        var style = GetWindowLongPtr64(hwnd, GWL_STYLE).ToInt64();
        if ((style & WS_SYSMENU) != 0)
        {
            SetWindowLongPtr64(hwnd, GWL_STYLE, new IntPtr(style & ~WS_SYSMENU));
            SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
        }

        // 1. Dark/Light titlebar & backdrop tint
        int dark = isDark ? 1 : 0;
        _ = DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref dark, sizeof(int));

        // 2. Native Windows 11 rounded corners
        if (IsWindows11OrGreater)
        {
            int corner = DWMWCP_ROUND;
            _ = DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref corner, sizeof(int));
        }

        // 3. Extend glass frame across full client area so DWM Mica/Acrylic shines behind WPF
        var margins = new MARGINS { Left = -1, Right = -1, Top = -1, Bottom = -1 };
        _ = DwmExtendFrameIntoClientArea(hwnd, ref margins);

        // 4. Select system backdrop type on Win11 22H2+ (build 22621+)
        if (SupportsSystemBackdrop)
        {
            int backdropType = material switch
            {
                SurfaceMaterial.Mica => DWMSBT_MAINWINDOW,
                SurfaceMaterial.Acrylic => DWMSBT_TRANSIENTWINDOW,
                _ => DWMSBT_NONE
            };
            _ = DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ref backdropType, sizeof(int));
        }

        // 5. Make WPF composition target transparent when using Mica/Acrylic so DWM backdrop renders cleanly
        var source = HwndSource.FromHwnd(hwnd);
        if (source?.CompositionTarget is not null)
        {
            source.CompositionTarget.BackgroundColor = material == SurfaceMaterial.Solid
                ? (isDark ? Color.FromRgb(21, 23, 28) : Color.FromRgb(245, 246, 248))
                : Colors.Transparent;
        }
        window.Background = Brushes.Transparent;
    }

    /// <summary>
    /// Smoothly dim/restore window alpha via Win32 WS_EX_LAYERED without requiring WPF AllowsTransparency=True
    /// (preserving DWM hardware acceleration &amp; Mica/Acrylic when opaque).
    /// </summary>
    public static void SetWindowAlpha(Window window, double opacity)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd == IntPtr.Zero) return;

        var clamped = Math.Clamp(opacity, 0.2, 1.0);
        var exStyle = GetWindowLongPtr64(hwnd, GWL_EXSTYLE).ToInt64();
        if (clamped >= 0.995)
        {
            if ((exStyle & WS_EX_LAYERED) != 0)
            {
                SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA);
                SetWindowLongPtr64(hwnd, GWL_EXSTYLE, new IntPtr(exStyle & ~WS_EX_LAYERED));
            }
        }
        else
        {
            if ((exStyle & WS_EX_LAYERED) == 0)
            {
                SetWindowLongPtr64(hwnd, GWL_EXSTYLE, new IntPtr(exStyle | WS_EX_LAYERED));
            }
            SetLayeredWindowAttributes(hwnd, 0, (byte)Math.Round(clamped * 255.0), LWA_ALPHA);
        }
    }
}
