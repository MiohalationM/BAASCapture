import Foundation

public enum HotKeyAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case capture
    case retakeLast
    case skipNext
    case previousItem
    case toggleLoupe
    case toggleHUD

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .capture: return "拍摄当前项"
        case .retakeLast: return "撤回并重拍上一张"
        case .skipNext: return "跳过并前往下一项"
        case .previousItem: return "回到上一项"
        case .toggleLoupe: return "放大 / 收起刚拍大图"
        case .toggleHUD: return "隐藏 / 唤出悬浮窗"
        }
    }

    public var shortTitle: String {
        switch self {
        case .capture: return "拍摄"
        case .retakeLast: return "重拍"
        case .skipNext: return "跳过"
        case .previousItem: return "上一项"
        case .toggleLoupe: return "大图"
        case .toggleHUD: return "显隐"
        }
    }

    public var carbonID: UInt32 {
        switch self {
        case .capture: return 1
        case .retakeLast: return 2
        case .skipNext: return 3
        case .previousItem: return 4
        case .toggleLoupe: return 5
        case .toggleHUD: return 6
        }
    }
}

/// Carbon-compatible global hotkey specification (no macOS Accessibility permission required).
public struct ShortcutSpec: Codable, Sendable, Equatable, Hashable {
    public let keyCode: UInt32
    public let option: Bool
    public let shift: Bool
    public let command: Bool
    public let control: Bool

    public init(
        keyCode: UInt32,
        option: Bool = true,
        shift: Bool = true,
        command: Bool = false,
        control: Bool = false
    ) {
        self.keyCode = keyCode
        self.option = option
        self.shift = shift
        self.command = command
        self.control = control
    }

    public var hasModifier: Bool {
        option || shift || command || control
    }

    public var displayString: String {
        var parts = ""
        if control { parts += "⌃" }
        if option { parts += "⌥" }
        if shift { parts += "⇧" }
        if command { parts += "⌘" }
        parts += Self.keyLabel(for: keyCode)
        return parts
    }

    public static func keyLabel(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 25: "9", 26: "7", 28: "8", 29: "0",
            31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K",
            45: "N", 46: "M", 49: "Space", 53: "Esc",
            96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
        ]
        return map[keyCode] ?? "Key(\(keyCode))"
    }

    public static let defaults: [HotKeyAction: ShortcutSpec] = [
        .capture: ShortcutSpec(keyCode: 1, option: true, shift: true),       // ⌥⇧S
        .retakeLast: ShortcutSpec(keyCode: 15, option: true, shift: true),   // ⌥⇧R
        .skipNext: ShortcutSpec(keyCode: 45, option: true, shift: true),     // ⌥⇧N
        .previousItem: ShortcutSpec(keyCode: 35, option: true, shift: true), // ⌥⇧P
        .toggleLoupe: ShortcutSpec(keyCode: 9, option: true, shift: true),   // ⌥⇧V
        .toggleHUD: ShortcutSpec(keyCode: 4, option: true, shift: true)      // ⌥⇧H
    ]
}

public struct ShortcutMap: Codable, Sendable, Equatable {
    public var bindings: [HotKeyAction: ShortcutSpec]

    public init(bindings: [HotKeyAction: ShortcutSpec] = ShortcutSpec.defaults) {
        self.bindings = bindings
    }

    public func spec(for action: HotKeyAction) -> ShortcutSpec {
        bindings[action] ?? ShortcutSpec.defaults[action]!
    }

    public mutating func set(_ spec: ShortcutSpec, for action: HotKeyAction) {
        bindings[action] = spec
    }

    public mutating func resetDefaults() {
        bindings = ShortcutSpec.defaults
    }

    public func conflict(for spec: ShortcutSpec, excluding action: HotKeyAction) -> HotKeyAction? {
        for (other, existing) in bindings where other != action {
            if existing == spec {
                return other
            }
        }
        return nil
    }

    public func conflictBannerMessage(for failedActions: [HotKeyAction]) -> String? {
        guard !failedActions.isEmpty else { return nil }
        let names = failedActions.map { "\($0.shortTitle)(\(spec(for: $0).displayString))" }
        return "部分热键被占用：\(names.joined(separator: "、"))"
    }
}
