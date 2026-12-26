import AppKit
import SwiftUI
import UniformTypeIdentifiers
import BAASCaptureCore

/// Restrained macOS developer-tool palette (adaptive light & dark, >= 4.5:1 text contrast).
struct StudioTheme {
    let isDark: Bool

    var canvas: Color {
        isDark ? Color(red: 0.082, green: 0.090, blue: 0.110) : Color(red: 0.961, green: 0.965, blue: 0.973)
    }

    var vibrancyScrim: Color {
        // Ultra-light tint so true macOS behind-window frosted glass remains clearly visible
        isDark ? Color.black.opacity(0.14) : Color.white.opacity(0.10)
    }

    var chromeBar: Color {
        isDark ? Color(red: 0.106, green: 0.116, blue: 0.141) : Color(red: 0.985, green: 0.987, blue: 0.992)
    }

    var surface: Color {
        isDark ? Color(red: 0.118, green: 0.129, blue: 0.157) : Color.white
    }

    var surfaceHover: Color {
        isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.045)
    }

    var surfaceControl: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
    }

    var previewWell: Color {
        // Subtle neutral specimen backdrop in both light & dark modes (never harsh black in Light mode)
        isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.045)
    }

    var hairline: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.075)
    }

    var hairlineStrong: Color {
        isDark ? Color.white.opacity(0.15) : Color.black.opacity(0.14)
    }

    var accent: Color {
        isDark ? Color(red: 0.090, green: 0.545, blue: 0.980) : Color(red: 0.043, green: 0.443, blue: 0.875)
    }

    var accentText: Color {
        isDark ? Color(red: 0.310, green: 0.753, blue: 0.992) : Color(red: 0.031, green: 0.400, blue: 0.808)
    }

    var emerald: Color {
        isDark ? Color(red: 0.184, green: 0.808, blue: 0.443) : Color(red: 0.075, green: 0.533, blue: 0.251)
    }

    var amber: Color {
        isDark ? Color(red: 0.969, green: 0.655, blue: 0.145) : Color(red: 0.725, green: 0.404, blue: 0.016)
    }

    var crimson: Color {
        isDark ? Color(red: 0.957, green: 0.345, blue: 0.345) : Color(red: 0.765, green: 0.145, blue: 0.173)
    }

    var textPrimary: Color {
        isDark ? Color(white: 0.945) : Color(red: 0.098, green: 0.110, blue: 0.137)
    }

    var textSecondary: Color {
        isDark ? Color(red: 0.65, green: 0.69, blue: 0.76) : Color(red: 0.31, green: 0.35, blue: 0.41)
    }

    var textMuted: Color {
        isDark ? Color(red: 0.57, green: 0.61, blue: 0.68) : Color(red: 0.36, green: 0.40, blue: 0.46)
    }
}

struct HUDRootView: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flashOpacity: Double = 0

    private var shutterTint: Color {
        if vm.battleLive.recording { return theme.crimson }
        if vm.battleAssemble.running || vm.battleAutoRun.running { return theme.accent }
        if vm.isCapturing { return theme.accent }
        switch vm.captureResult {
        case .saved: return theme.emerald
        case .warning: return theme.amber
        case .failed: return theme.crimson
        }
    }
    @State private var isDropTargeted = false

    private var theme: StudioTheme {
        StudioTheme(isDark: colorScheme == .dark)
    }

    var body: some View {
        ZStack {
            if vm.surfaceMaterial == .vibrancy {
                VisualEffectSurface(material: .popover, blendingMode: .behindWindow)
                    .ignoresSafeArea()
                theme.vibrancyScrim.ignoresSafeArea()
            } else {
                theme.canvas.ignoresSafeArea()
            }

            VStack(spacing: 0) {
                TopChromeBar(vm: vm, theme: theme)
                Divider().overlay(theme.hairline)

                if let err = vm.backendError {
                    BackendErrorBanner(
                        theme: theme,
                        error: err,
                        isMissingPython: vm.backendErrorIsMissingPython,
                        onCopySetup: { vm.copyPythonSetupCommand() },
                        onChoosePython: { vm.choosePythonWithOpenPanel() },
                        retry: { Task { await vm.start() } }
                    )
                } else if !vm.backendReady {
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("启动本地引擎…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if vm.workspaceMode == .battle {
                    if vm.isMiniMode {
                        BattleMiniStrip(vm: vm, theme: theme)
                    } else {
                        BattleMissionSection(vm: vm, theme: theme)
                        Divider().overlay(theme.hairline)

                        if let lastRes = vm.battleState?.lastResult, !vm.battleLive.recording {
                            BattleReviewStrip(vm: vm, theme: theme, result: lastRes)
                            Divider().overlay(theme.hairline)
                        }

                        BattleQueueSection(vm: vm, theme: theme)
                        Divider().overlay(theme.hairline)

                        BattleFooterBar(vm: vm, theme: theme)
                    }
                } else if !vm.hasValidRepo {
                    RepoOnboardingSection(vm: vm, theme: theme)
                    Divider().overlay(theme.hairline)
                    BottomFooterBar(vm: vm, theme: theme)
                } else if vm.isMiniMode {
                    MiniMissionStrip(vm: vm, theme: theme)
                } else {
                    MissionFocusSection(vm: vm, theme: theme)
                    Divider().overlay(theme.hairline)

                    if let lastTask = vm.navigator.lastCapturedTask, let cap = lastTask.capture {
                        InstantReviewStrip(vm: vm, theme: theme, task: lastTask, capture: cap)
                        Divider().overlay(theme.hairline)
                    }

                    TaskChecklistSection(vm: vm, theme: theme)
                    Divider().overlay(theme.hairline)

                    BottomFooterBar(vm: vm, theme: theme)
                }
            }
            .ignoresSafeArea(.container, edges: .top)

            if isDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(theme.accent.opacity(0.10))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    VStack(spacing: 6) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(theme.accentText)
                        Text("释放以切换 BAAS 仓库")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(theme.surface.opacity(0.94), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.hairlineStrong))
                }
                .padding(6)
                .allowsHitTesting(false)
            }

            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(shutterTint, lineWidth: 2)
                .opacity((vm.isCapturing || vm.battleLive.recording || vm.battleAssemble.running || vm.battleAutoRun.running) ? 0.72 : flashOpacity)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(theme.textPrimary)
        .onHover { vm.setHUDHovered($0) }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .task(id: vm.captureFlashToken) {
            guard vm.captureFlashToken > 0, !reduceMotion else { return }
            flashOpacity = 0.85
            try? await Task.sleep(for: .milliseconds(32))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.12)) { flashOpacity = 0 }
        }
        .sheet(isPresented: $vm.showAuditSheet) {
            AuditHotspotsSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showSettingsSheet) {
            SettingsSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showVerifySheet) {
            VerifyReportSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showAddBattleSheet) {
            AddBattleItemSheet(vm: vm)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let typeId = UTType.fileURL.identifier
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(typeId) }) else {
            return false
        }
        let viewModel = vm
        provider.loadItem(forTypeIdentifier: typeId, options: nil) { item, _ in
            let droppedURL: URL?
            if let data = item as? Data {
                droppedURL = URL(dataRepresentation: data, relativeTo: nil)
            } else if let url = item as? URL {
                droppedURL = url
            } else {
                droppedURL = nil
            }
            guard let droppedURL else { return }
            Task { @MainActor in
                await viewModel.handleDroppedFolderURL(droppedURL)
            }
        }
        return true
    }
}

// MARK: - 1. Unified Compact Chrome (2 Clean Rows)

private struct TopChromeBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    private var locales: [String] {
        let list = vm.auditSummary?.locales ?? []
        return list.isEmpty ? ["Global_zh-tw", "Global_ko-kr", "Global_en-us", "CN", "JP"] : list
    }

    private var deviceDotColor: Color {
        if !vm.deviceHealth.connected { return theme.crimson }
        return vm.allDeviceChecksOk ? theme.emerald : theme.amber
    }

    var body: some View {
        VStack(spacing: 6) {
            // Row 1: Quiet macOS Title Bar aligned cleanly with native close button
            HStack(spacing: 6) {
                Spacer().frame(width: 22)

                Text(AppBrand.displayName)
                    .font(.system(size: 12.5, weight: .semibold))

                // Mode Switch: Template Capture vs Battle MCAP Recording
                HStack(spacing: 1) {
                    ForEach(AppWorkspaceMode.allCases) { mode in
                        let selected = vm.workspaceMode == mode
                        Button {
                            vm.switchWorkspaceMode(mode)
                        } label: {
                            Text(mode.title)
                                .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : theme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    selected ? (mode == .battle && vm.battleLive.recording ? theme.crimson : theme.accent) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(1.5)
                .background(theme.surfaceControl, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))

                if vm.workspaceMode == .template, vm.planSource != nil {
                    Button {
                        vm.showMCPPopover.toggle()
                    } label: {
                        Text("MCP")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.accentText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("管理 MCP 动态编排")
                    .popover(isPresented: $vm.showMCPPopover, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("当前由 MCP 编排清单")
                                .font(.system(size: 12, weight: .semibold))
                            Text("\(vm.selectedLocale) / \(vm.selectedModule)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                            Button("清除编排，恢复默认") {
                                Task { await vm.clearCurrentPlan() }
                            }
                            .controlSize(.small)
                        }
                        .padding(12)
                        .frame(width: 210)
                    }
                }

                Spacer()

                if vm.workspaceMode == .battle {
                    Text("\(vm.battleRecordedCount)/\(vm.battleTotalCount)")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            vm.battleLive.recording
                                ? theme.crimson
                                : (vm.battleTotalCount > 0 && vm.battleRecordedCount == vm.battleTotalCount ? theme.emerald : theme.textSecondary)
                        )
                } else {
                    Text("\(vm.navigator.capturedCount)/\(vm.navigator.totalCount)")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(vm.navigator.isAllCaptured ? theme.emerald : theme.textSecondary)
                }

                ToolbarIconButton(
                    theme: theme,
                    symbol: vm.isMiniMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                    help: vm.isMiniMode ? "展开面板" : "迷你条"
                ) {
                    vm.toggleMiniMode()
                }

                if vm.workspaceMode == .template {
                    ToolbarIconButton(theme: theme, symbol: "checklist", help: "模板审计") {
                        vm.showAuditSheet = true
                    }
                }

                ToolbarIconButton(theme: theme, symbol: "gearshape", help: "设置") {
                    vm.showSettingsSheet = true
                }
            }

            // Row 2: Unified Context Bar (Device · Locale · Module · Refresh)
            HStack(spacing: 0) {
                Button {
                    vm.showDevicePopover.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(deviceDotColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(vm.currentDeviceButtonLabel)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $vm.showDevicePopover, arrowEdge: .bottom) {
                    DeviceSelectorPopover(vm: vm)
                }

                if vm.workspaceMode == .battle {
                    Rectangle().fill(theme.hairline).frame(width: 1, height: 14)

                    Text("\(vm.battleState?.server ?? "Global") · \(vm.battleState?.language ?? "zh-tw")")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 8)
                        .frame(height: 26)

                    Spacer(minLength: 2)

                    if !vm.isMiniMode {
                        Rectangle().fill(theme.hairline).frame(width: 1, height: 14)
                        Button {
                            Task { await vm.refreshBattleState() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(theme.textSecondary)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("刷新录屏清单")
                    }
                } else if !vm.isMiniMode {
                    Rectangle().fill(theme.hairline).frame(width: 1, height: 14)

                    Menu {
                        ForEach(locales, id: \.self) { loc in
                            Button {
                                Task { await vm.switchLocale(loc) }
                            } label: {
                                if let counts = vm.auditSummary?.perLocale[loc], counts.missing > 0 {
                                    Text("\(loc)  ·  缺 \(counts.missing)")
                                } else {
                                    Text(loc)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(shortLocale(vm.selectedLocale))
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    Rectangle().fill(theme.hairline).frame(width: 1, height: 14)

                    Menu {
                        ForEach(vm.modules) { mod in
                            Button {
                                Task { await vm.switchModule(mod.id) }
                            } label: {
                                let pri = mod.priority.isEmpty ? "" : "[\(mod.priority)] "
                                let gap = mod.gapSummary.isEmpty ? "" : "  ·  \(mod.gapSummary)"
                                Text("\(pri)\(mod.id)\(gap)")
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(vm.selectedModule)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)

                    Rectangle().fill(theme.hairline).frame(width: 1, height: 14)

                    Button {
                        Task { await vm.reloadTasks() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("刷新清单")
                } else {
                    Spacer()
                    Text("\(shortLocale(vm.selectedLocale)) · \(vm.selectedModule)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                        .padding(.trailing, 8)
                }
            }
            .background(
                vm.surfaceMaterial == .vibrancy ? theme.surface.opacity(0.45) : theme.surface,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.hairline))
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 9)
        .background(vm.surfaceMaterial == .vibrancy ? Color.clear : theme.chromeBar)
        .overlay(alignment: .bottomLeading) {
            // Razor 2pt completion hairline (zero vertical footprint)
            let progress: Double = {
                if vm.workspaceMode == .battle {
                    if vm.battleLive.recording, vm.battleLive.durationSec > 0 {
                        return min(1.0, max(0.0, vm.battleLive.elapsedSec / vm.battleLive.durationSec))
                    }
                    return vm.battleTotalCount > 0
                        ? Double(vm.battleRecordedCount) / Double(vm.battleTotalCount)
                        : 0
                }
                return vm.navigator.totalCount > 0
                    ? Double(vm.navigator.capturedCount) / Double(vm.navigator.totalCount)
                    : 0
            }()
            let barTint: Color = {
                if vm.workspaceMode == .battle {
                    if vm.battleLive.recording { return theme.crimson }
                    return (vm.battleTotalCount > 0 && vm.battleRecordedCount == vm.battleTotalCount) ? theme.emerald : theme.accent
                }
                return vm.navigator.isAllCaptured ? theme.emerald : theme.accent
            }()
            GeometryReader { geo in
                Rectangle()
                    .fill(barTint)
                    .frame(width: geo.size.width * progress, height: 2)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: progress)
            }
            .frame(height: 2)
        }
    }

    private func shortLocale(_ loc: String) -> String {
        switch loc {
        case "Global_zh-tw": return "繁中"
        case "Global_ko-kr": return "韩文"
        case "Global_en-us": return "英文"
        case "CN": return "CN"
        case "JP": return "JP"
        default: return loc
        }
    }
}

// MARK: - Mini Collapsed Bar Mode

private struct ShutterButton: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme
    let retake: Bool

    var body: some View {
        Button {
            Task { await vm.captureCurrent() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: vm.isCapturing ? "camera.aperture" : "camera.fill")
                    .frame(width: 15)
                Text(vm.isCapturing ? "拍摄中…" : (retake ? "重拍" : "拍摄"))
                Spacer(minLength: 4)
                if vm.isMiniMode, !vm.isCapturing, !vm.statusBannerIsError {
                    if let last = vm.navigator.lastCapturedTask,
                       let timing = vm.lastTiming, timing.capturedAt == last.capture?.capturedAt {
                        Text(last.capture?.quality.warnings.isEmpty == false ? "#\(last.index) 待检查" : "✓ #\(last.index) · \(timing.milliseconds) ms")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .help(vm.statusBanner ?? "已保存")
                    }
                }
                KeycapPill(theme: theme, text: vm.shortcuts.spec(for: .capture).displayString, inverted: true)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .frame(height: vm.isMiniMode ? 29 : 31)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.accent).brightness(vm.isCapturing ? -0.09 : 0))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(vm.isCapturing)
    }
}

private struct MiniMissionStrip: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let task = vm.navigator.activeTask {
                HStack(spacing: 6) {
                    Text("#\(task.index)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.accentText)
                    Text(task.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    CostTag(theme: theme, cost: task.cost)
                }

                let message = vm.statusBannerIsError ? (vm.statusBanner ?? task.instruction) : task.instruction
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(vm.statusBannerIsError ? theme.crimson : theme.textSecondary)
                    .lineLimit(2)
                    .frame(height: 29, alignment: .topLeading)
                    .help(message)

                HStack(spacing: 6) {
                    ShutterButton(vm: vm, theme: theme, retake: task.isCaptured)

                    CompactControlButton(theme: theme, symbol: "arrow.counterclockwise", help: "重拍上一张") {
                        Task { await vm.retakeLast() }
                    }
                    CompactControlButton(theme: theme, symbol: "forward.end.fill", help: "跳过") {
                        vm.skipCurrent()
                    }
                }
            }
        }
        .padding(12)
    }
}

// MARK: - 2. Active Mission Stage

private struct MissionFocusSection: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let task = vm.navigator.activeTask {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("#\(task.index)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.accentText)

                    Text(task.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    Spacer()

                    CostTag(theme: theme, cost: task.cost)
                }

                // Shutter & Step Controls
                HStack(spacing: 6) {
                    ShutterButton(vm: vm, theme: theme, retake: task.isCaptured)

                    CompactControlButton(
                        theme: theme,
                        symbol: "chevron.left",
                        help: "上一项 \(vm.shortcuts.spec(for: .previousItem).displayString)"
                    ) {
                        vm.movePrevious()
                    }

                    CompactControlButton(
                        theme: theme,
                        symbol: "forward.end.fill",
                        help: "跳过 \(vm.shortcuts.spec(for: .skipNext).displayString)"
                    ) {
                        vm.skipCurrent()
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.instruction)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !task.caution.isEmpty && task.caution != task.cost.badgeTitle {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(theme.amber)
                            Text(task.caution)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(theme.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                // Reference Specimen Well
                VStack(alignment: .leading, spacing: 4) {
                    if let ref = task.reference {
                        ZStack(alignment: .topTrailing) {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(theme.previewWell)
                            FramePreview(path: ref.path)
                                .id(vm.taskRevision)
                                .frame(maxWidth: .infinity, maxHeight: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .shadow(color: Color.black.opacity(theme.isDark ? 0.35 : 0.14), radius: 2, y: 1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                            Text(ref.locale)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(theme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                                .padding(4)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(theme.hairline)
                        )
                    }

                    HStack {
                        Text(task.key)
                            .help(task.key)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                        Spacer()
                        Text(task.boxLabel)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                    }
                }
            } else {
                Text("当前筛选无任务")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
            }
        }
        .padding(12)
    }
}

private struct CostTag: View {
    let theme: StudioTheme
    let cost: CostTier

    private var tint: Color {
        switch cost {
        case .free: return theme.emerald
        case .cancel: return theme.amber
        case .daily: return theme.crimson
        }
    }

    var body: some View {
        if let title = cost.badgeTitle {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
    }
}

// MARK: - 3. Last Capture Review Dock

private struct InstantReviewStrip: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme
    let task: CaptureTaskItem
    let capture: CaptureRecord

    private var statusColor: Color {
        if capture.quality.isError { return theme.crimson }
        if capture.quality.isWarning { return theme.amber }
        return theme.emerald
    }

    private var telemetryText: String {
        if let warn = capture.quality.warnings.first {
            return warn.message
        }
        return "\(capture.width)×\(capture.height) · Y=\(Int(capture.quality.roiMeanLuma))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: capture.quality.warnings.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusColor)

                Text("#\(task.index) \(task.key)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)

                Spacer()

                Button {
                    Task { await vm.retakeLast() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text("重拍")
                            .font(.system(size: 11, weight: .medium))
                        KeycapPill(theme: theme, text: vm.shortcuts.spec(for: .retakeLast).displayString, inverted: false)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(theme.surfaceControl, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 7) {
                Button {
                    vm.openLoupe(for: task.key)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.previewWell)
                        FramePreview(path: capture.focusPath)
                            .id(capture.capturedAt)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .padding(4)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 70)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(statusColor.opacity(0.55), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("局部 1:1 · 点击查看大图 \(vm.shortcuts.spec(for: .toggleLoupe).displayString)")

                Button {
                    vm.openLoupe(for: task.key)
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.previewWell)
                        FramePreview(path: capture.thumbPath)
                            .id(capture.capturedAt)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(3.5)
                            .background(Color.black.opacity(0.62), in: Circle())
                            .padding(4)
                    }
                    .frame(width: 124, height: 70)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(theme.hairlineStrong, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("整屏缩略图 · 点击查看大图 \(vm.shortcuts.spec(for: .toggleLoupe).displayString)")
            }

            HStack(spacing: 6) {
                Text(telemetryText)
                    .font(.system(size: 10.5, design: capture.quality.warnings.isEmpty ? .monospaced : .default))
                    .foregroundStyle(capture.quality.warnings.isEmpty ? theme.textMuted : statusColor)
                    .lineLimit(1)
                    .help(telemetryText)
                Spacer(minLength: 0)
                if let timing = vm.lastTiming, timing.capturedAt == capture.capturedAt {
                    Text("\(timing.milliseconds) ms")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.textSecondary)
                        .help("从触发拍摄到收到保存和质检结果的耗时")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(vm.surfaceMaterial == .vibrancy ? Color.clear : theme.chromeBar.opacity(0.72))
    }
}

// MARK: - 4. Developer Checklist (Locale-Keyed, Scrollbar-Safe, Hover Actions)

private struct TaskChecklistSection: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    private var groupedTasks: [(String, [CaptureTaskItem])] {
        var order: [String] = []
        var dict: [String: [CaptureTaskItem]] = [:]
        for t in vm.navigator.visibleTasks {
            if dict[t.group] == nil {
                order.append(t.group)
                dict[t.group] = []
            }
            dict[t.group]?.append(t)
        }
        return order.map { ($0, dict[$0] ?? []) }
    }

    private var scopeID: String {
        "\(vm.selectedLocale)/\(vm.selectedModule)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("清单")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.textMuted)

                Spacer()

                Toggle(isOn: Binding(
                    get: { vm.navigator.gapsOnly },
                    set: { val in
                        vm.navigator.gapsOnly = val
                        vm.navigator.ensureValidActiveKey()
                    }
                )) {
                    Text("仅缺口")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }
            .padding(.leading, 12)
            .padding(.trailing, 18)
            .padding(.vertical, 6)

            let activeKey = vm.navigator.activeTask?.key
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groupedTasks, id: \.0) { groupName, items in
                            let doneCount = items.filter(\.isCaptured).count
                            HStack {
                                Text(groupName)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(theme.textMuted)
                                Spacer()
                                Text("\(doneCount)/\(items.count)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.textMuted)
                            }
                            .padding(.leading, 12)
                            .padding(.trailing, 22)
                            .padding(.top, 7)
                            .padding(.bottom, 2)

                            ForEach(items) { task in
                                let rowID = "\(scopeID)/\(task.key)"
                                TaskChecklistRow(
                                    theme: theme,
                                    task: task,
                                    isActive: activeKey == task.key,
                                    isSkipped: vm.navigator.skippedKeys.contains(task.key),
                                    onSelect: { vm.navigator.select(key: task.key) },
                                    onPreview: { vm.openLoupe(for: task.key) },
                                    onClear: { Task { await vm.clearCapture(key: task.key) } }
                                )
                                .id(rowID)
                            }
                        }
                    }
                    // Force fresh row identity when switching locale/module so LazyVStack never reuses stale rows
                    .id(scopeID)
                    .padding(.bottom, 10)
                }
                .onChange(of: vm.navigator.activeKey) { _, newKey in
                    if let newKey {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.10)) {
                            proxy.scrollTo("\(scopeID)/\(newKey)")
                        }
                    }
                }
            }
        }
    }
}

private struct TaskChecklistRow: View {
    let theme: StudioTheme
    let task: CaptureTaskItem
    let isActive: Bool
    let isSkipped: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onClear: () -> Void

    @State private var isHovered = false

    private var statusIcon: (String, Color) {
        if let cap = task.capture {
            if cap.quality.isError { return ("exclamationmark.circle.fill", theme.crimson) }
            if cap.quality.isWarning { return ("exclamationmark.triangle.fill", theme.amber) }
            return ("checkmark.circle.fill", theme.emerald)
        }
        if isActive { return ("largecircle.fill.circle", theme.accentText) }
        if isSkipped { return ("forward.circle", theme.textMuted) }
        return ("circle", theme.textMuted.opacity(0.75))
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: statusIcon.0)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(statusIcon.1)
                .frame(width: 15)

            Text("\(task.index).")
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.textMuted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: 24, alignment: .trailing)

            VStack(alignment: .leading, spacing: 1) {
                Text(task.title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(task.isCaptured ? theme.textSecondary : theme.textPrimary)
                    .lineLimit(1)
                Text(task.key)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if task.isCaptured {
                HStack(spacing: 4) {
                    Button(action: onPreview) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("查看大图")

                    Button(action: onClear) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("清除")
                }
                .opacity(isHovered || isActive ? 1.0 : 0.45)
            } else if !task.audit.issues.isEmpty {
                Text(auditShortBadge(task.audit.issues))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(theme.amber)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(theme.amber.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .padding(.vertical, 5)
        .background(
            isActive
                ? theme.accent.opacity(theme.isDark ? 0.16 : 0.11)
                : (isHovered ? theme.surfaceHover : Color.clear),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .padding(.leading, 6)
        // Reserve 16pt outside + 14pt inside = 30pt safe gutter away from macOS overlay scrollbars
        .padding(.trailing, 16)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
    }

    private func auditShortBadge(_ issues: [String]) -> String {
        if issues.contains("missing") { return "缺" }
        if issues.contains("underscore_filename") { return "命名" }
        if issues.contains("size_mismatch") { return "尺寸" }
        return "待修"
    }
}

// MARK: - 5. Quiet Developer Footer

private struct BottomFooterBar: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        VStack(spacing: 6) {
            if let banner = vm.statusBanner, banner != vm.navigator.lastCapturedTask?.capture?.quality.warnings.first?.message {
                HStack(spacing: 6) {
                    Circle()
                        .fill(vm.statusBannerIsError ? theme.crimson : theme.accentText)
                        .frame(width: 5, height: 5)
                    Text(banner)
                        .font(.system(size: 11))
                        .foregroundStyle(vm.statusBannerIsError ? theme.crimson : theme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                }
            }

            HStack(spacing: 6) {
                if !vm.gitBranch.isEmpty {
                    Button {
                        vm.showGitPopover.toggle()
                        if vm.showGitPopover { Task { await vm.syncHUDState(applyRemoteControl: false) } }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(vm.gitBranch)
                                .font(.system(size: 10, design: .monospaced))
                                .lineLimit(1)
                            if vm.gitDirtyCount > 0 {
                                Text("*\(vm.gitDirtyCount)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(theme.amber)
                            }
                        }
                        .foregroundStyle(theme.textMuted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(theme.surfaceHover.opacity(0.6), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("查看或切换 Git 分支")
                    .popover(isPresented: $vm.showGitPopover, arrowEdge: .top) {
                        GitBranchPopover(vm: vm)
                    }
                }

                Spacer(minLength: 4)

                FooterActionButton(theme: theme, symbol: "sparkles", title: "提示词") {
                    vm.copyAgentWorkflowPrompt()
                }
                .help("复制附带当前路径与 MCP 步骤的任务提示词")

                FooterActionButton(theme: theme, symbol: "folder", title: nil) {
                    vm.revealSessionInFinder()
                }
                .help("打开无损原图目录")

                FooterActionButton(theme: theme, symbol: "checkmark.shield", title: vm.isVerifying ? "校验中" : "校验") {
                    Task { await vm.runVerify() }
                }
                .disabled(vm.isVerifying)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(vm.surfaceMaterial == .vibrancy ? Color.clear : theme.chromeBar)
    }
}

// MARK: - On-Demand 640x360 Loupe Inspector (Live 1280x720 Coords + RGB Eyedropper + Optional Crop Box)

struct LoupeInspectorView: View {
    @Bindable var vm: CaptureViewModel

    var body: some View {
        LoupeFrame(vm: vm)
            .id(vm.navigator.lastCapturedTask?.capture?.capturedAt)
    }
}

private struct LoupeFrame: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme

    @State private var hoverPoint: (x: Int, y: Int)?
    @State private var hoverRGB: (r: Int, g: Int, b: Int)?
    @State private var cachedBitmap: NSBitmapImageRep?
    @State private var copyFeedback: String?

    @State private var cropMode = false
    @State private var boxX1 = 0
    @State private var boxY1 = 0
    @State private var boxX2 = 100
    @State private var boxY2 = 40
    @State private var dragStart: CGPoint?

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(spacing: 10) {
            if let task = vm.navigator.lastCapturedTask, let cap = task.capture {
                HStack(spacing: 8) {
                    Spacer().frame(width: 24)
                    Text("#\(task.index) \(task.title)")
                        .font(.system(size: 13, weight: .semibold))
                    Text(task.key)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                    Spacer()

                    Button {
                        if !cropMode && task.box.count == 4 {
                            boxX1 = task.box[0]
                            boxY1 = task.box[1]
                            boxX2 = task.box[2]
                            boxY2 = task.box[3]
                        }
                        cropMode.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "crop")
                            Text("裁剪框")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(cropMode ? theme.accent : theme.surfaceControl, in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(cropMode ? .white : theme.textPrimary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task {
                            vm.closeLoupe()
                            await vm.retakeLast()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                            Text("重拍")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.surfaceControl, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)

                    Button("关闭") {
                        vm.closeLoupe()
                    }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                }

                // 640x360 exact 0.5x canvas with live 1280x720 pixel sampling & optional crop drag
                ZStack(alignment: .topLeading) {
                    if let image = cachedBitmap?.cgImage {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 640, height: 360)
                        if !cropMode, task.box.count == 4 {
                            Rectangle()
                                .stroke(theme.emerald, lineWidth: 1.5)
                                .shadow(color: .black.opacity(0.6), radius: 1)
                                .frame(width: CGFloat(max(1, task.box[2] - task.box[0])) / 2,
                                       height: CGFloat(max(1, task.box[3] - task.box[1])) / 2)
                                .offset(x: CGFloat(task.box[0]) / 2, y: CGFloat(task.box[1]) / 2)
                                .allowsHitTesting(false)
                        }
                    }

                    // Live crosshair when inspecting coordinates
                    if !cropMode, let pt = hoverPoint {
                        let px = CGFloat(pt.x) / 2.0
                        let py = CGFloat(pt.y) / 2.0
                        Path { p in
                            p.move(to: CGPoint(x: px, y: 0))
                            p.addLine(to: CGPoint(x: px, y: 360))
                            p.move(to: CGPoint(x: 0, y: py))
                            p.addLine(to: CGPoint(x: 640, y: py))
                        }
                        .stroke(theme.accentText.opacity(0.65), lineWidth: 1)
                        .allowsHitTesting(false)
                    }

                    // Interactive crop rectangle overlay
                    if cropMode {
                        let rx = CGFloat(min(boxX1, boxX2)) / 2.0
                        let ry = CGFloat(min(boxY1, boxY2)) / 2.0
                        let rw = max(2, CGFloat(abs(boxX2 - boxX1)) / 2.0)
                        let rh = max(2, CGFloat(abs(boxY2 - boxY1)) / 2.0)
                        Rectangle()
                            .strokeBorder(theme.emerald, lineWidth: 1.5)
                            .background(theme.emerald.opacity(0.10))
                            .frame(width: rw, height: rh)
                            .offset(x: rx, y: ry)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: 640, height: 360)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.hairlineStrong)
                )
                .task(id: cap.rawPath) {
                    guard let image = await FrameDecoder.shared.decode(cap.rawPath), !Task.isCancelled else { return }
                    cachedBitmap = NSBitmapImageRep(cgImage: image)
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        let gx = max(0, min(1279, Int((loc.x * 2.0).rounded())))
                        let gy = max(0, min(719, Int((loc.y * 2.0).rounded())))
                        hoverPoint = (gx, gy)
                        hoverRGB = sampleRawRGB(x: gx, y: gy)
                    case .ended:
                        hoverPoint = nil
                        hoverRGB = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if cropMode {
                                if dragStart == nil { dragStart = value.startLocation }
                                let p0 = value.startLocation
                                let p1 = value.location
                                let xA = max(0, min(1280, Int((min(p0.x, p1.x) * 2.0).rounded())))
                                let yA = max(0, min(720, Int((min(p0.y, p1.y) * 2.0).rounded())))
                                let xB = max(0, min(1280, Int((max(p0.x, p1.x) * 2.0).rounded())))
                                let yB = max(0, min(720, Int((max(p0.y, p1.y) * 2.0).rounded())))
                                if xB - xA >= 4 && yB - yA >= 4 {
                                    boxX1 = xA; boxY1 = yA; boxX2 = xB; boxY2 = yB
                                }
                            }
                        }
                        .onEnded { value in
                            dragStart = nil
                            if !cropMode {
                                let gx = max(0, min(1279, Int((value.location.x * 2.0).rounded())))
                                let gy = max(0, min(719, Int((value.location.y * 2.0).rounded())))
                                let copyRGB = NSEvent.modifierFlags.contains(.option)
                                if copyRGB, let rgb = sampleRawRGB(x: gx, y: gy) {
                                    let s = "(\(rgb.r), \(rgb.g), \(rgb.b))"
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(s, forType: .string)
                                    copyFeedback = "已复制 RGB \(s)"
                                } else {
                                    let s = "(\(gx), \(gy))"
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(s, forType: .string)
                                    copyFeedback = "已复制坐标 \(s)"
                                }
                            }
                        }
                )
                .allowsHitTesting(cachedBitmap != nil)

                // Crop nudge bar when cropMode is active
                if cropMode {
                    HStack(spacing: 8) {
                        CoordStepper(label: "x1", value: $boxX1, range: 0...1279)
                        CoordStepper(label: "y1", value: $boxY1, range: 0...719)
                        CoordStepper(label: "x2", value: $boxX2, range: 1...1280)
                        CoordStepper(label: "y2", value: $boxY2, range: 1...720)
                        Text("\(max(0, boxX2 - boxX1))×\(max(0, boxY2 - boxY1))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                        Spacer()
                        Button("写入仓库") {
                            let ordered = [min(boxX1, boxX2), min(boxY1, boxY2), max(boxX1, boxX2), max(boxY1, boxY2)]
                            Task { await vm.applyCropBox(key: task.key, capturedAt: cap.capturedAt, box: ordered) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(cachedBitmap == nil || vm.isCapturing || abs(boxX2 - boxX1) < 4 || abs(boxY2 - boxY1) < 4)
                    }
                } else {
                    HStack(spacing: 10) {
                        if let pt = hoverPoint, let rgb = hoverRGB {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(red: Double(rgb.r) / 255.0, green: Double(rgb.g) / 255.0, blue: Double(rgb.b) / 255.0))
                                .frame(width: 13, height: 13)
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(theme.hairlineStrong))
                            Text("(\(pt.x), \(pt.y))  RGB(\(rgb.r), \(rgb.g), \(rgb.b))")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                        } else {
                            Text("\(String(cap.width))×\(String(cap.height)) BGR · \(task.boxLabel)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(theme.textSecondary)
                        }

                        Spacer()

                        if let copyFeedback {
                            Text(copyFeedback)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(theme.accentText)
                        } else if let warn = cap.quality.warnings.first {
                            Text(warn.message)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.amber)
                        } else {
                            Text("单击复制坐标 · ⌥单击复制 RGB")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.textMuted)
                        }
                    }
                }
            } else {
                Text("暂无截图")
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 640, height: 360)
            }
        }
        .padding(14)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }

    private func sampleRawRGB(x: Int, y: Int) -> (r: Int, g: Int, b: Int)? {
        guard let rep = cachedBitmap, x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh,
              let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
        return (
            r: Int((color.redComponent * 255.0).rounded()),
            g: Int((color.greenComponent * 255.0).rounded()),
            b: Int((color.blueComponent * 255.0).rounded())
        )
    }
}

private struct CoordStepper: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
            TextField("", value: $value, format: .number)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 48)
            Stepper("", value: $value, in: range)
                .labelsHidden()
                .controlSize(.mini)
        }
    }
}

// MARK: - Reusable Micro-Controls with Proper Hover States

private struct ToolbarIconButton: View {
    let theme: StudioTheme
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hovered ? theme.textPrimary : theme.textSecondary)
                .frame(width: 24, height: 22)
                .background(hovered ? theme.surfaceHover : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovered = $0 }
    }
}

struct CompactControlButton: View {
    let theme: StudioTheme
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovered ? theme.textPrimary : theme.textSecondary)
                .frame(width: 31, height: 31)
                .background(hovered ? theme.surfaceControl : theme.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.hairline))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovered = $0 }
    }
}

struct FooterActionButton: View {
    let theme: StudioTheme
    let symbol: String
    let title: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .medium))
                if let title {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .foregroundStyle(hovered ? theme.textPrimary : theme.textSecondary)
            .padding(.horizontal, title == nil ? 6 : 8)
            .frame(height: 24)
            .background(hovered ? theme.surfaceControl : theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct KeycapPill: View {
    let theme: StudioTheme
    let text: String
    let inverted: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .tracking(0.6)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(
                inverted ? Color.white.opacity(0.20) : theme.canvas.opacity(0.8),
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
            .foregroundStyle(inverted ? .white : theme.textSecondary)
    }
}

private struct RepoOnboardingSection: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    private var cardBackground: Color {
        vm.surfaceMaterial == .vibrancy ? theme.surface.opacity(0.68) : theme.surface
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Card 1: Drag & Drop / Repo Binding Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(theme.accent.opacity(0.14))
                            Image(systemName: "folder.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(theme.accentText)
                        }
                        .frame(width: 32, height: 32)

                        VStack(alignment: .leading, spacing: 1) {
                            Text("绑定 BAAS 仓库")
                                .font(.system(size: 14, weight: .semibold))
                            Text("blue_archive_auto_script")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                        }
                    }

                    Text("选择本地仓库或 worktree 目录，或直接将文件夹拖入此悬浮窗即可开始无损采集与 5 服审计。")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            vm.chooseRepoWithOpenPanel()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "folder")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("选择仓库目录")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .padding(.horizontal, 13)
                            .frame(height: 31)
                            .background(theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            vm.showSettingsSheet = true
                        } label: {
                            Text("设置与 MCP")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.textSecondary)
                                .padding(.horizontal, 11)
                                .frame(height: 31)
                                .background(theme.surfaceControl, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.hairline))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.hairlineStrong))

                // Card 2: Quick Shortcuts & MCP Hint Card
                VStack(alignment: .leading, spacing: 6) {
                    Text("快捷提示")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.textMuted)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("· \(vm.shortcuts.spec(for: .capture).displayString) 拍摄并推进  ·  \(vm.shortcuts.spec(for: .retakeLast).displayString) 撤回重拍")
                            .font(.system(size: 11))
                            .tracking(0.3)
                            .foregroundStyle(theme.textSecondary)
                        Text("· \(vm.shortcuts.spec(for: .toggleLoupe).displayString) 大图吸色/裁剪  ·  \(vm.shortcuts.spec(for: .toggleHUD).displayString) 显隐窗口")
                            .font(.system(size: 11))
                            .tracking(0.3)
                            .foregroundStyle(theme.textSecondary)
                    }

                    Text("设置页可切换毛玻璃外观，并一键复制通用 MCP 配置与 Skill 文档。")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.hairline))

                if !vm.recentRepos.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("最近仓库")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                        ForEach(vm.recentRepos.prefix(4), id: \.self) { path in
                            Button {
                                Task { _ = await vm.switchRepo(to: path) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 10))
                                        .foregroundStyle(theme.textMuted)
                                    Text(path)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(cardBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BackendErrorBanner: View {
    let theme: StudioTheme
    let error: String
    let isMissingPython: Bool
    let onCopySetup: () -> Void
    let onChoosePython: () -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(theme.crimson)
                Text("后端未就绪")
                    .font(.system(size: 13.5, weight: .semibold))
            }
            Text(error)
                .font(.system(size: 12))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Button("重试", action: retry)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                if isMissingPython {
                    Button("复制建环境命令", action: onCopySetup)
                        .controlSize(.small)
                    Button("选择 Python", action: onChoosePython)
                        .controlSize(.small)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
