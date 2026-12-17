import AppKit
import SwiftUI
import BAASCaptureCore

// MARK: - Device Picker Popover (Emulator-Agnostic)

struct DeviceSelectorPopover: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var manualAddress = ""
    @State private var connectFeedback = ""

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ADB 设备连接（支持任意模拟器 / 真机）")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button {
                    Task { await vm.refreshDevices(probeLocal: false) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .help("刷新已连接设备")
            }

            if vm.devices.isEmpty {
                Text("当前无已连接设备。可点击下方自动扫描常见端口，或手动输入任意 host:port 连接。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 4) {
                    ForEach(vm.devices) { dev in
                        Button {
                            Task { await vm.selectDevice(dev.serial) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: dev.transport == "usb" ? "cable.connector" : "antenna.radiowaves.left.and.right")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(dev.serial == vm.selectedSerial ? theme.accentText : theme.textMuted)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(dev.label)
                                        .font(.system(size: 12, weight: dev.serial == vm.selectedSerial ? .semibold : .regular))
                                        .lineLimit(1)
                                    Text("\(dev.transport.uppercased()) · \(dev.state)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(theme.textMuted)
                                }
                                Spacer()
                                if dev.serial == vm.selectedSerial {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(theme.accentText)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                dev.serial == vm.selectedSerial ? theme.accent.opacity(0.15) : theme.surface,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.hairline))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if vm.deviceHealth.connected {
                VStack(alignment: .leading, spacing: 4) {
                    Text("设备体检")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.textMuted)
                    Text("分辨率：\(vm.deviceHealth.wmSizeRaw.isEmpty ? "未知" : vm.deviceHealth.wmSizeRaw)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(vm.deviceHealth.resolutionOk ? theme.emerald : theme.amber)

                    if !vm.deviceHealth.pointerLocationOff {
                        HStack {
                            Text("pointer_location 已开启（违反采集规范）")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.crimson)
                            Spacer()
                            Button("一键关闭") {
                                Task { await vm.fixPointerLocation() }
                            }
                            .controlSize(.mini)
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.hairline))
            }

            Divider()

            HStack(spacing: 6) {
                TextField("手动地址 host:port（如 127.0.0.1:5555）", text: $manualAddress)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                Button("连接") {
                    Task {
                        connectFeedback = await vm.connectCustomDevice(address: manualAddress)
                    }
                }
                .controlSize(.small)
                .disabled(manualAddress.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if !connectFeedback.isEmpty {
                Text(connectFeedback)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.textSecondary)
            }

            Button {
                Task { await vm.refreshDevices(probeLocal: true) }
            } label: {
                HStack {
                    if vm.isScanningDevices {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "magnifyingglass")
                    }
                    Text("自动扫描本机常见模拟器端口")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(vm.isScanningDevices)
        }
        .padding(12)
        .frame(width: 320)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }
}

// MARK: - Live BAAS 5-Server Audit Hotspots Sheet

struct AuditHotspotsSheet: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("BAAS 仓库实时缺口审计")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("刷新扫描") {
                    Task { await vm.reloadRepoAndSession() }
                }
                .controlSize(.small)
                Button("完成") {
                    vm.showAuditSheet = false
                }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }

            if let audit = vm.auditSummary {
                HStack(spacing: 6) {
                    ForEach(audit.locales, id: \.self) { loc in
                        let c = audit.perLocale[loc]
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loc)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            Text("缺 \(c?.missing ?? 0) · 偏 \(c?.mismatched ?? 0)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle((c?.missing ?? 0) > 0 ? theme.amber : theme.emerald)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.hairline))
                    }
                }

                Text("点击任意缺口项直接切入对应服务器与模块的采集任务：")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)

                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(audit.hotspots) { spot in
                            Button {
                                Task { await vm.jumpToHotspot(spot) }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(spot.priority)
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(spot.priority == "P0" ? theme.crimson : theme.amber)
                                        .frame(width: 26)
                                    Text(spot.locale)
                                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        .frame(width: 102, alignment: .leading)
                                    Text(spot.module)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(theme.textPrimary)
                                    Spacer()
                                    if spot.missing > 0 {
                                        Text("缺 \(spot.missing)")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(theme.crimson)
                                    }
                                    if spot.underscore > 0 {
                                        Text("下划线 \(spot.underscore)")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(theme.amber)
                                    }
                                    if spot.mismatched > 0 {
                                        Text("尺寸偏 \(spot.mismatched)")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(theme.textSecondary)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10))
                                        .foregroundStyle(theme.textMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(theme.surface, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.hairline))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.trailing, 14)
                }
            } else {
                Text("未检测到有效的 BAAS 仓库结构。")
                    .foregroundStyle(theme.textMuted)
            }
        }
        .padding(16)
        .frame(width: 560, height: 420)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }
}

// MARK: - Settings, Appearance, Shortcut Recorder & MCP Sheet

struct SettingsSheet: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var recordingAction: HotKeyAction?
    @State private var keyMonitor: Any?
    @State private var conflictMessage: String?

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("设置、外观与快捷键")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button("完成") {
                        stopRecording()
                        vm.showSettingsSheet = false
                    }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                }

                // Appearance & Surface Material
                VStack(alignment: .leading, spacing: 8) {
                    Text("外观与背景材质")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)

                    HStack {
                        Text("色彩外观")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { vm.appearanceMode },
                            set: { vm.updateAppearance($0) }
                        )) {
                            ForEach(AppearanceMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                    }

                    HStack {
                        Text("窗口材质")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { vm.surfaceMaterial },
                            set: { vm.updateSurfaceMaterial($0) }
                        )) {
                            ForEach(SurfaceMaterial.allCases) { mat in
                                Text(mat.title).tag(mat)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                    }

                    Toggle("鼠标移开 HUD 时自动微微半透（移回立刻 100% 清晰）", isOn: Binding(
                        get: { vm.autoDimOnUnfocus },
                        set: { vm.updateAutoDim($0) }
                    ))
                    .font(.system(size: 12))

                    Toggle("相机机械快门与警示音效", isOn: Binding(
                        get: { vm.soundEnabled },
                        set: { val in
                            vm.soundEnabled = val
                            vm.savePreferences()
                        }
                    ))
                    .font(.system(size: 12))
                }

                Divider()

                // Global Hotkeys
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("全局快捷键（免辅助功能权限，模拟器聚焦时直接生效）")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        Button("恢复默认") {
                            conflictMessage = nil
                            vm.resetShortcuts()
                        }
                        .controlSize(.mini)
                    }

                    VStack(spacing: 4) {
                        ForEach(HotKeyAction.allCases) { action in
                            HStack {
                                Text(action.title)
                                    .font(.system(size: 12))
                                Spacer()
                                Button {
                                    startRecording(for: action)
                                } label: {
                                    Text(recordingAction == action ? "请按下组合键..." : vm.shortcuts.spec(for: action).displayString)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            recordingAction == action ? theme.accent : theme.surfaceElevated,
                                            in: RoundedRectangle(cornerRadius: 6)
                                        )
                                        .foregroundStyle(recordingAction == action ? .white : theme.textPrimary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.hairline))
                        }
                    }

                    if let conflictMessage {
                        Text(conflictMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.amber)
                    }
                }

                Divider()

                // Repo, Engine & MCP
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("BAAS 仓库、共享引擎与 MCP 联动")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        Button("复制 MCP 配置 JSON") {
                            vm.copyMCPConfigSnippet()
                        }
                        .controlSize(.mini)
                    }

                    HStack(spacing: 6) {
                        TextField("BAAS 仓库路径", text: $vm.repoRoot)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        Button("选择目录") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url {
                                vm.repoRoot = url.path
                                vm.savePreferences()
                                Task { await vm.reloadRepoAndSession() }
                            }
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 6) {
                        TextField("Python 路径（留空自动查找带 OpenCV 环境）", text: $vm.pythonPath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        Button("重启引擎") {
                            vm.savePreferences()
                            Task { await vm.start() }
                        }
                        .controlSize(.small)
                    }
                }

                Divider()

                // Compact About & Diagnostics
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(AppBrand.displayName) \(AppBrand.versionDisplay)")
                            .font(.system(size: 12, weight: .semibold))
                        Text("\(AppBrand.bundleIdentifier) · 仅本机运行，不上传任何数据")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    Button("复制脱敏诊断") {
                        vm.copyDiagnosticSummary()
                    }
                    .controlSize(.small)
                }
            }
            .padding(16)
        }
        .frame(width: 500, height: 560)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
        .onDisappear { stopRecording() }
    }

    private func startRecording(for action: HotKeyAction) {
        stopRecording()
        recordingAction = action
        conflictMessage = nil
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let spec = ShortcutSpec(
                keyCode: UInt32(event.keyCode),
                option: flags.contains(.option),
                shift: flags.contains(.shift),
                command: flags.contains(.command),
                control: flags.contains(.control)
            )
            guard spec.hasModifier else {
                conflictMessage = "全局快捷键必须至少包含 ⌥ / ⇧ / ⌘ / ⌃ 中的一个修饰键。"
                return nil
            }
            if let existing = vm.shortcuts.conflict(for: spec, excluding: action) {
                conflictMessage = "该快捷键已被「\(existing.title)」占用。"
                return nil
            }
            vm.updateShortcut(spec, for: action)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recordingAction = nil
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

// MARK: - BAAS Real compare_image Verification Sheet

struct VerifyReportSheet: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let r = vm.verifyReport {
                    Image(systemName: r.passed ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(r.passed ? theme.emerald : theme.amber)
                    Text(r.passed ? "BAAS 引擎校验全部通过" : "发现 \(r.errorCount) 项待修复")
                        .font(.system(size: 15, weight: .semibold))
                } else {
                    Text("BAAS 校验结果")
                        .font(.system(size: 15, weight: .semibold))
                }
                Spacer()
                if let md = vm.verifyReport?.markdownReport {
                    Button("复制 PR 校验表") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(md, forType: .string)
                        vm.showBanner("已复制 Markdown 校验表，可直接贴入 PR 描述", isError: false)
                    }
                    .controlSize(.small)
                }
                Button("关闭") {
                    vm.showVerifySheet = false
                }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }

            if let report = vm.verifyReport {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(report.rows) { row in
                            HStack(spacing: 8) {
                                Image(systemName: row.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(row.ok ? theme.emerald : theme.crimson)
                                    .font(.system(size: 12))
                                Text(row.key)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                if let pos = row.posScore {
                                    Text(String(format: "正 %.4f", pos))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(theme.emerald)
                                }
                                if let nk = row.maxNegKey, let ns = row.maxNegScore {
                                    Text(String(format: "负(%@) %.3f", nk, ns))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.textMuted)
                                }
                                if !row.exists {
                                    Text("未落盘仓库")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(theme.amber)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.hairline))
                        }
                    }
                    .padding(.trailing, 14)
                }
            }
        }
        .padding(16)
        .frame(width: 560, height: 420)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }
}
