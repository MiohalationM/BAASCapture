import AppKit
import SwiftUI
import BAASCaptureCore

// MARK: - Device Selector Popover

struct DeviceSelectorPopover: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var manualAddress = ""
    @State private var connectFeedback = ""

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ADB 设备")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button {
                    Task { await vm.refreshDevices(probeLocal: false) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("刷新")
            }

            if !vm.deviceHealth.connected && !vm.selectedSerial.isEmpty {
                Button {
                    Task { await vm.reconnectSelectedDevice() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.horizontal.circle")
                            .font(.system(size: 11.5))
                        Text("重连 \(vm.currentDeviceButtonLabel)")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .foregroundStyle(theme.accentText)
                }
                .buttonStyle(.plain)
            }

            if vm.devices.isEmpty {
                Text("未发现设备。可扫描本机端口或手动连接。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(vm.devices) { dev in
                        Button {
                            Task { await vm.selectDevice(dev.serial) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: dev.transport == "usb" ? "cable.connector" : "network")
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
                                dev.serial == vm.selectedSerial ? theme.accent.opacity(0.14) : theme.surface,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if vm.deviceHealth.connected {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("分辨率")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textMuted)
                        Spacer()
                        Text(vm.deviceHealth.wmSizeRaw.isEmpty ? "未知" : vm.deviceHealth.wmSizeRaw)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(vm.deviceHealth.resolutionOk ? theme.emerald : theme.amber)
                    }

                    HStack {
                        Text("pointer_location")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                        Spacer()
                        if vm.deviceHealth.pointerLocationOff {
                            Text("OFF")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(theme.emerald)
                        } else {
                            Button("关闭") {
                                Task { await vm.fixPointerLocation() }
                            }
                            .controlSize(.mini)
                        }
                    }
                }
                .padding(8)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
            }

            Divider().overlay(theme.hairline)

            HStack(spacing: 6) {
                TextField("127.0.0.1:5555", text: $manualAddress)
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
                HStack(spacing: 5) {
                    if vm.isScanningDevices {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                    }
                    Text("扫描本机端口")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(theme.surfaceControl, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(vm.isScanningDevices)

            if !vm.adbAvailable {
                Text("未检测到 adb，可在设置中手动指定路径")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.amber)
            } else if !vm.resolvedAdbPath.isEmpty {
                Text("ADB · \(vm.resolvedAdbPath)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(12)
        .frame(width: 300)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }
}

// MARK: - Live BAAS 5-Server Audit Sheet

struct AuditHotspotsSheet: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("模板审计")
                    .font(.system(size: 14.5, weight: .semibold))
                Spacer()
                Button("重扫") {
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
                        let missing = c?.missing ?? 0
                        let mismatched = c?.mismatched ?? 0
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loc)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            Text(summaryText(missing: missing, mismatched: mismatched))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(missing > 0 ? theme.amber : theme.emerald)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                    }
                }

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
                                        .frame(width: 24)
                                    Text(spot.locale)
                                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        .frame(width: 104, alignment: .leading)
                                    Text(spot.module)
                                        .font(.system(size: 11.5, design: .monospaced))
                                    Spacer()
                                    if spot.missing > 0 {
                                        Text("缺 \(spot.missing)")
                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(theme.crimson)
                                    }
                                    if spot.underscore > 0 {
                                        Text("命名 \(spot.underscore)")
                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(theme.amber)
                                    }
                                    if spot.mismatched > 0 {
                                        Text("偏 \(spot.mismatched)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(theme.textSecondary)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(theme.textMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.trailing, 14)
                }
            } else {
                Text("未识别到有效的 BAAS 仓库目录")
                    .foregroundStyle(theme.textMuted)
            }
        }
        .padding(16)
        .frame(width: 550, height: 400)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }

    private func summaryText(missing: Int, mismatched: Int) -> String {
        var parts: [String] = []
        if missing > 0 { parts.append("缺\(missing)") }
        if mismatched > 0 { parts.append("偏\(mismatched)") }
        return parts.isEmpty ? "正常" : parts.joined(separator: " ")
    }
}

// MARK: - Settings, Appearance, Hotkeys & MCP Sheet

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
                    Text("设置")
                        .font(.system(size: 14.5, weight: .semibold))
                    Spacer()
                    Button("完成") {
                        stopRecording()
                        vm.showSettingsSheet = false
                    }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                }

                // Appearance
                VStack(alignment: .leading, spacing: 8) {
                    Text("外观")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.textMuted)

                    HStack {
                        Text("色彩")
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
                        .frame(width: 220)
                    }

                    HStack {
                        Text("材质")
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
                        .frame(width: 220)
                    }

                    HStack(spacing: 18) {
                        Toggle("失焦自动淡化", isOn: Binding(
                            get: { vm.autoDimOnUnfocus },
                            set: { vm.updateAutoDim($0) }
                        ))
                        .font(.system(size: 12))

                        Toggle("快门音效", isOn: Binding(
                            get: { vm.soundEnabled },
                            set: { val in
                                vm.soundEnabled = val
                                vm.savePreferences()
                            }
                        ))
                        .font(.system(size: 12))
                    }
                }

                Divider().overlay(theme.hairline)

                // Hotkeys
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("全局快捷键")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                        Spacer()
                        Button("重置") {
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
                                    Text(recordingAction == action ? "按下组合键…" : vm.shortcuts.spec(for: action).displayString)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .tracking(0.6)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            recordingAction == action ? theme.accent : theme.surfaceControl,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        )
                                        .foregroundStyle(recordingAction == action ? .white : theme.textPrimary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                        }
                    }

                    if let conflictMessage {
                        Text(conflictMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.amber)
                    }
                }

                Divider().overlay(theme.hairline)

                // Workspace, Skill & MCP
                VStack(alignment: .leading, spacing: 8) {
                    Text("工作区、MCP 与 Agent Skill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.textMuted)

                    HStack(spacing: 6) {
                        Button("复制 MCP JSON") {
                            vm.copyMCPConfigSnippet()
                        }
                        .controlSize(.small)

                        Button("Claude CLI") {
                            vm.copyClaudeMCPCommand()
                        }
                        .controlSize(.small)

                        Button("复制 Skill") {
                            vm.copySkillDocument()
                        }
                        .controlSize(.small)

                        Button("Skill 目录") {
                            vm.revealSkillFolder()
                        }
                        .controlSize(.small)
                    }

                    Text("MCP 配置不绑定仓库路径，自动跟随当前工作区或 HUD 仓库。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.textMuted)

                    HStack(spacing: 6) {
                        Text("BAAS 仓库")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 62, alignment: .leading)
                        TextField("拖入文件夹或点击选择", text: $vm.repoRoot)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .onSubmit {
                                Task { _ = await vm.switchRepo(to: vm.repoRoot) }
                            }
                        if vm.recentRepos.count > 1 {
                            Menu {
                                ForEach(vm.recentRepos, id: \.self) { path in
                                    Button(path) {
                                        Task { _ = await vm.switchRepo(to: path) }
                                    }
                                }
                            } label: {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 11))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("最近仓库")
                        }
                        Button("选择") {
                            vm.chooseRepoWithOpenPanel()
                        }
                        .controlSize(.small)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Python")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textSecondary)
                                .frame(width: 62, alignment: .leading)
                            TextField("自动检测", text: $vm.pythonPath)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                            Button("选择") {
                                vm.choosePythonWithOpenPanel()
                            }
                            .controlSize(.small)
                            Button("重启") {
                                vm.savePreferences()
                                Task { await vm.start() }
                            }
                            .controlSize(.small)
                        }
                        if vm.pythonPath.isEmpty && !vm.resolvedPythonPath.isEmpty {
                            Text("当前使用：\(vm.resolvedPythonPath)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.leading, 68)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("ADB")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textSecondary)
                                .frame(width: 62, alignment: .leading)
                            TextField("自动检测", text: $vm.adbPath)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .onSubmit {
                                    Task { await vm.applyADBPath() }
                                }
                            Button("选择") {
                                vm.chooseADBWithOpenPanel()
                            }
                            .controlSize(.small)
                            Button("应用") {
                                Task { await vm.applyADBPath() }
                            }
                            .controlSize(.small)
                        }
                        if vm.adbPath.isEmpty && !vm.resolvedAdbPath.isEmpty {
                            Text("当前使用：\(vm.resolvedAdbPath)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.leading, 68)
                        }
                    }
                }

                Divider().overlay(theme.hairline)

                HStack {
                    Text("\(AppBrand.displayName) \(AppBrand.versionDisplay) · \(AppBrand.bundleIdentifier)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                    Button("复制诊断") {
                        vm.copyDiagnosticSummary()
                    }
                    .controlSize(.small)
                }
            }
            .padding(16)
        }
        .frame(width: 490, height: 575)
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
                conflictMessage = "需至少包含一个修饰键"
                return nil
            }
            if let existing = vm.shortcuts.conflict(for: spec, excluding: action) {
                conflictMessage = "与「\(existing.title)」冲突"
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

// MARK: - BAAS Verification Report Sheet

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
                    Text(r.passed ? "校验通过" : "\(r.errorCount) 项异常")
                        .font(.system(size: 14.5, weight: .semibold))
                } else {
                    Text("校验结果")
                        .font(.system(size: 14.5, weight: .semibold))
                }
                Spacer()
                if let md = vm.verifyReport?.markdownReport {
                    Button("复制 Markdown") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(md, forType: .string)
                        vm.showBanner("已复制 Markdown", isError: false)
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
                                    Text(String(format: "%.4f", pos))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(theme.emerald)
                                }
                                if let nk = row.maxNegKey, let ns = row.maxNegScore {
                                    Text(String(format: "neg(%@) %.3f", nk, ns))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.textMuted)
                                }
                                if !row.exists {
                                    Text("未落盘")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(theme.amber)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                        }
                    }
                    .padding(.trailing, 14)
                }
            }
        }
        .padding(16)
        .frame(width: 550, height: 400)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }
}

// MARK: - Git Branch Safety Popover

struct GitBranchPopover: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var newBranchName = ""
    @State private var baseRef = "origin/master"
    @State private var errorMsg: String?

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Git 分支")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                if vm.gitDirtyCount > 0 {
                    Text("\(vm.gitDirtyCount) 处未提交")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.amber)
                } else {
                    Text("工作区干净")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.emerald)
                }
            }

            if !vm.gitDirtyFiles.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(vm.gitDirtyFiles.prefix(8), id: \.self) { line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 72)
                .padding(6)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.hairline))
            }

            if !vm.gitBranches.isEmpty {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(vm.gitBranches, id: \.self) { br in
                            Button {
                                Task {
                                    errorMsg = await vm.checkoutGitBranch(br)
                                }
                            } label: {
                                HStack {
                                    Text(br)
                                        .font(.system(size: 11, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                    if br == vm.gitBranch {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(theme.accentText)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    br == vm.gitBranch ? theme.accent.opacity(0.14) : theme.surface,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(br == vm.gitBranch || vm.gitDirtyCount > 0)
                        }
                    }
                }
                .frame(maxHeight: 130)
            }

            Divider().overlay(theme.hairline)

            VStack(alignment: .leading, spacing: 6) {
                Text("新建分支（基于 \(baseRef)）")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                HStack(spacing: 6) {
                    TextField("feat/...", text: $newBranchName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                    Button("创建") {
                        let name = newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        Task {
                            errorMsg = await vm.checkoutGitBranch(name, createFrom: baseRef)
                        }
                    }
                    .controlSize(.small)
                    .disabled(newBranchName.trimmingCharacters(in: .whitespaces).isEmpty || vm.gitDirtyCount > 0)
                }
            }

            if let errorMsg {
                Text(errorMsg)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.crimson)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(width: 310)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }
}
