using System.Text.Json.Serialization;

namespace BAASCapture.Core;

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum HotKeyAction
{
    Capture,
    RetakeLast,
    SkipNext,
    PreviousItem,
    ToggleLoupe,
    ToggleHud
}

public static class HotKeyActionExtensions
{
    public static readonly HotKeyAction[] All =
    {
        HotKeyAction.Capture,
        HotKeyAction.RetakeLast,
        HotKeyAction.SkipNext,
        HotKeyAction.PreviousItem,
        HotKeyAction.ToggleLoupe,
        HotKeyAction.ToggleHud
    };

    public static string Title(this HotKeyAction action) => action switch
    {
        HotKeyAction.Capture => "拍摄当前项",
        HotKeyAction.RetakeLast => "撤回并重拍上一张",
        HotKeyAction.SkipNext => "跳过并前往下一项",
        HotKeyAction.PreviousItem => "回到上一项",
        HotKeyAction.ToggleLoupe => "放大 / 收起刚拍大图",
        HotKeyAction.ToggleHud => "隐藏 / 唤出悬浮窗",
        _ => action.ToString()
    };

    public static string ShortTitle(this HotKeyAction action) => action switch
    {
        HotKeyAction.Capture => "拍摄",
        HotKeyAction.RetakeLast => "重拍",
        HotKeyAction.SkipNext => "跳过",
        HotKeyAction.PreviousItem => "上一项",
        HotKeyAction.ToggleLoupe => "大图",
        HotKeyAction.ToggleHud => "显隐",
        _ => action.ToString()
    };

    public static int Win32Id(this HotKeyAction action) => action switch
    {
        HotKeyAction.Capture => 0x4201,
        HotKeyAction.RetakeLast => 0x4202,
        HotKeyAction.SkipNext => 0x4203,
        HotKeyAction.PreviousItem => 0x4204,
        HotKeyAction.ToggleLoupe => 0x4205,
        HotKeyAction.ToggleHud => 0x4206,
        _ => 0x4200
    };
}

/// <summary>
/// Win32 RegisterHotKey-compatible global hotkey specification (zero admin/hook overhead).
/// </summary>
public sealed record ShortcutSpec(
    [property: JsonPropertyName("virtualKey")] uint VirtualKey,
    [property: JsonPropertyName("alt")] bool Alt = true,
    [property: JsonPropertyName("shift")] bool Shift = true,
    [property: JsonPropertyName("control")] bool Control = false,
    [property: JsonPropertyName("win")] bool Win = false
)
{
    // Win32 RegisterHotKey modifier flags
    public const uint MOD_ALT = 0x0001;
    public const uint MOD_CONTROL = 0x0002;
    public const uint MOD_SHIFT = 0x0004;
    public const uint MOD_WIN = 0x0008;
    public const uint MOD_NOREPEAT = 0x4000;

    [JsonIgnore]
    public bool HasModifier => Alt || Shift || Control || Win;

    [JsonIgnore]
    public uint Win32Modifiers
    {
        get
        {
            uint m = MOD_NOREPEAT;
            if (Alt) m |= MOD_ALT;
            if (Control) m |= MOD_CONTROL;
            if (Shift) m |= MOD_SHIFT;
            if (Win) m |= MOD_WIN;
            return m;
        }
    }

    [JsonIgnore]
    public string DisplayString
    {
        get
        {
            var parts = new List<string>(5);
            if (Control) parts.Add("Ctrl");
            if (Alt) parts.Add("Alt");
            if (Shift) parts.Add("Shift");
            if (Win) parts.Add("Win");
            parts.Add(KeyLabel(VirtualKey));
            return string.Join("+", parts);
        }
    }

    public static string KeyLabel(uint vk)
    {
        if (vk is >= 0x41 and <= 0x5A) return ((char)vk).ToString(); // A-Z
        if (vk is >= 0x30 and <= 0x39) return ((char)vk).ToString(); // 0-9
        if (vk is >= 0x70 and <= 0x87) return $"F{vk - 0x6F}";        // F1-F24
        return vk switch
        {
            0x20 => "Space",
            0x1B => "Esc",
            0x09 => "Tab",
            0x0D => "Enter",
            0x08 => "Backspace",
            0x2D => "Ins",
            0x2E => "Del",
            0x24 => "Home",
            0x23 => "End",
            0x21 => "PgUp",
            0x22 => "PgDn",
            0x25 => "Left",
            0x26 => "Up",
            0x27 => "Right",
            0x28 => "Down",
            0xBA => ";",
            0xBB => "=",
            0xBC => ",",
            0xBD => "-",
            0xBE => ".",
            0xBF => "/",
            0xC0 => "`",
            0xDB => "[",
            0xDC => "\\",
            0xDD => "]",
            0xDE => "'",
            _ => $"VK(0x{vk:X2})"
        };
    }

    public static Dictionary<HotKeyAction, ShortcutSpec> CreateDefaults() => new()
    {
        [HotKeyAction.Capture] = new ShortcutSpec(0x53, Alt: true, Shift: true),      // Alt+Shift+S
        [HotKeyAction.RetakeLast] = new ShortcutSpec(0x52, Alt: true, Shift: true),   // Alt+Shift+R
        [HotKeyAction.SkipNext] = new ShortcutSpec(0x4E, Alt: true, Shift: true),     // Alt+Shift+N
        [HotKeyAction.PreviousItem] = new ShortcutSpec(0x50, Alt: true, Shift: true), // Alt+Shift+P
        [HotKeyAction.ToggleLoupe] = new ShortcutSpec(0x56, Alt: true, Shift: true),  // Alt+Shift+V
        [HotKeyAction.ToggleHud] = new ShortcutSpec(0x48, Alt: true, Shift: true)     // Alt+Shift+H
    };
}

public sealed class ShortcutMap
{
    [JsonPropertyName("bindings")]
    public Dictionary<HotKeyAction, ShortcutSpec> Bindings { get; set; }

    public ShortcutMap()
    {
        Bindings = ShortcutSpec.CreateDefaults();
    }

    public ShortcutMap(Dictionary<HotKeyAction, ShortcutSpec>? bindings)
    {
        Bindings = bindings is not null
            ? new Dictionary<HotKeyAction, ShortcutSpec>(bindings)
            : ShortcutSpec.CreateDefaults();
    }

    public ShortcutSpec SpecFor(HotKeyAction action)
    {
        if (Bindings.TryGetValue(action, out var spec))
        {
            return spec;
        }
        return ShortcutSpec.CreateDefaults()[action];
    }

    public void Set(HotKeyAction action, ShortcutSpec spec)
    {
        Bindings[action] = spec;
    }

    public void ResetDefaults()
    {
        Bindings = ShortcutSpec.CreateDefaults();
    }

    public HotKeyAction? FindConflict(ShortcutSpec spec, HotKeyAction excluding)
    {
        foreach (var action in HotKeyActionExtensions.All)
        {
            if (action == excluding) continue;
            if (SpecFor(action) == spec)
            {
                return action;
            }
        }
        return null;
    }
}
