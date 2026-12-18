using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using BAASCapture.Core;

namespace BAASCapture.Interop;

/// <summary>
/// Native Win32 RegisterHotKey global shortcut manager (zero admin privileges, zero hook overhead).
/// </summary>
public sealed class GlobalHotKeyManager : IDisposable
{
    private const int WM_HOTKEY = 0x0312;

    private readonly Action<HotKeyAction> _onTrigger;
    private readonly HashSet<int> _registeredIds = new();
    private IntPtr _hwnd;
    private HwndSource? _source;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    public GlobalHotKeyManager(Action<HotKeyAction> onTrigger)
    {
        _onTrigger = onTrigger;
    }

    public void Attach(Window window)
    {
        var helper = new WindowInteropHelper(window);
        _hwnd = helper.Handle;
        if (_hwnd == IntPtr.Zero) return;

        _source = HwndSource.FromHwnd(_hwnd);
        _source?.AddHook(WndProc);
    }

    public List<HotKeyAction> Register(ShortcutMap map)
    {
        UnregisterAll();
        var failed = new List<HotKeyAction>();
        if (_hwnd == IntPtr.Zero) return failed;

        foreach (var action in HotKeyActionExtensions.All)
        {
            var spec = map.SpecFor(action);
            if (!spec.HasModifier) continue;
            var id = action.Win32Id();
            if (RegisterHotKey(_hwnd, id, spec.Win32Modifiers, spec.VirtualKey))
            {
                _registeredIds.Add(id);
            }
            else
            {
                failed.Add(action);
            }
        }
        return failed;
    }

    public void UnregisterAll()
    {
        if (_hwnd == IntPtr.Zero) return;
        foreach (var id in _registeredIds)
        {
            UnregisterHotKey(_hwnd, id);
        }
        _registeredIds.Clear();
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_HOTKEY)
        {
            var id = wParam.ToInt32();
            foreach (var action in HotKeyActionExtensions.All)
            {
                if (action.Win32Id() == id)
                {
                    handled = true;
                    _onTrigger(action);
                    break;
                }
            }
        }
        return IntPtr.Zero;
    }

    public void Dispose()
    {
        UnregisterAll();
        _source?.RemoveHook(WndProc);
        _source = null;
        _hwnd = IntPtr.Zero;
    }
}
