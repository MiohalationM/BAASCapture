import AppKit
import SwiftUI
import BAASCaptureCore

/// Adaptive light/dark design tokens ensuring >= 4.5:1 contrast in both appearances.
struct StudioTheme {
    let isDark: Bool

    var canvas: Color {
        isDark ? Color(red: 0.075, green: 0.086, blue: 0.110) : Color(red: 0.965, green: 0.969, blue: 0.980)
    }

    var vibrancyScrim: Color {
        isDark ? Color(red: 0.075, green: 0.086, blue: 0.110).opacity(0.62) : Color.white.opacity(0.68)
    }

    var surface: Color {
        isDark ? Color(red: 0.112, green: 0.128, blue: 0.160) : Color.white
    }

    var surfaceElevated: Color {
        isDark ? Color(red: 0.148, green: 0.169, blue: 0.210) : Color(red: 0.925, green: 0.935, blue: 0.955)
    }

    var previewWell: Color {
        isDark ? Color.black.opacity(0.48) : Color(red: 0.12, green: 0.14, blue: 0.18).opacity(0.92)
    }

    var hairline: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.09)
    }

    var hairlineStrong: Color {
        isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.16)
    }

    var accent: Color {
        isDark ? Color(red: 0.071, green: 0.541, blue: 0.980) : Color(red: 0.043, green: 0.455, blue: 0.878)
    }

    var accentText: Color {
        isDark ? Color(red: 0.251, green: 0.761, blue: 0.980) : Color(red: 0.035, green: 0.412, blue: 0.812)
    }

    var emerald: Color {
        isDark ? Color(red: 0.165, green: 0.808, blue: 0.412) : Color(red: 0.078, green: 0.541, blue: 0.251)
    }

    var amber: Color {
        isDark ? Color(red: 0.969, green: 0.655, blue: 0.118) : Color(red: 0.745, green: 0.420, blue: 0.012)
    }

    var crimson: Color {
        isDark ? Color(red: 0.957, green: 0.322, blue: 0.322) : Color(red: 0.784, green: 0.137, blue: 0.165)
    }

    var textPrimary: Color {
        isDark ? Color(white: 0.95) : Color(red: 0.086, green: 0.102, blue: 0.133)
    }

    var textSecondary: Color {
        isDark ? Color(red: 0.67, green: 0.72, blue: 0.80) : Color(red: 0.29, green: 0.33, blue: 0.40)
    }

    var textMuted: Color {
        isDark ? Color(red: 0.50, green: 0.55, blue: 0.63) : Color(red: 0.43, green: 0.47, blue: 0.54)
    }
}

struct HUDRootView: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var flashOpacity: Double = 0

    private var theme: StudioTheme {
        StudioTheme(isDark: colorScheme == .dark)
    }

    var body: some View {
        ZStack {
            // Surface backing: crisp solid OR true frosted vibrancy with high-contrast scrim
            if vm.surfaceMaterial == .vibrancy {
                VisualEffectSurface(material: .hudWindow, blendingMode: .behindWindow)
                    .ignoresSafeArea()
                theme.vibrancyScrim.ignoresSafeArea()
            } else {
                theme.canvas.ignoresSafeArea()
            }

            VStack(spacing: 0) {
                TopControlHeader(vm: vm, theme: theme)
                Divider().overlay(theme.hairline)

                if let err = vm.backendError {
                    BackendErrorBanner(theme: theme, error: err) {
                        Task { await vm.start() }
                    }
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

                    BottomActionBar(vm: vm, theme: theme)
                }
            }

            // Single authored shutter confirmation flash around perimeter
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.emerald, lineWidth: 2.5)
                .opacity(flashOpacity)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(theme.textPrimary)
        .onHover { inside in
            vm.setHUDHovered(inside)
        }
        .onChange(of: vm.captureFlashToken) { _, _ in
            flashOpacity = 0.95
            withAnimation(.easeOut(duration: 0.36)) {
                flashOpacity = 0
            }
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
    }
}

// MARK: - 1. Top Status, Device Picker & Selectors

private struct TopControlHeader: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    private var locales: [String] {
        let list = vm.auditSummary?.locales ?? []
        return list.isEmpty ? ["Global_zh-tw", "Global_ko-kr", "Global_en-us", "CN", "JP"] : list
    }

    var body: some View {
        VStack(spacing: 7) {
            // Row 1: Title + Progress + Quick Toolbar
            HStack(spacing: 6) {
                Spacer().frame(width: 24)

                Image(systemName: "camera.aperture")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.accentText)

                Text(AppBrand.displayName)
                    .font(.system(size: 13, weight: .semibold))

                if vm.planSource != nil {
                    Text("MCP")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.accentText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(theme.accent.opacity(0.15), in: Capsule())
                        .help("当前清单含 AI/MCP 动态编排")
                }

                Spacer()

                Text("\(vm.navigator.capturedCount)/\(vm.navigator.totalCount)")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(vm.navigator.isAllCaptured ? theme.emerald : theme.accentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.surfaceElevated, in: Capsule())

                Button {
                    vm.toggleMiniMode()
                } label: {
                    Image(systemName: vm.isMiniMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(IconPillButtonStyle(theme: theme))
                .help(vm.isMiniMode ? "展开完整面板" : "折叠为迷你采集条")

                Button {
                    vm.showAuditSheet = true
                } label: {
                    Image(systemName: "checklist")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(IconPillButtonStyle(theme: theme))
                .help("BAAS 5 服缺口看板")

                Button {
                    vm.showSettingsSheet = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(IconPillButtonStyle(theme: theme))
                .help("外观、快捷键、MCP 与仓库设置")
            }

            // Row 2: Explicit Emulator-Agnostic Device Selector + Health LEDs
            HStack(spacing: 6) {
                Button {
                    vm.showDevicePopover.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(vm.deviceHealth.connected ? theme.emerald : theme.crimson)
                            .frame(width: 7, height: 7)
                        Text(vm.currentDeviceButtonLabel)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text("切换/连接")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.textMuted)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .frame(maxWidth: .infinity)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $vm.showDevicePopover, arrowEdge: .bottom) {
                    DeviceSelectorPopover(vm: vm)
                }

                // Resolution & Pointer quick LEDs
                HStack(spacing: 5) {
                    HealthDot(theme: theme, ok: vm.deviceHealth.resolutionOk, label: "720p")
                    HealthDot(theme: theme, ok: vm.deviceHealth.pointerLocationOff, label: "指针")
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4.5)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                .onTapGesture { vm.showDevicePopover = true }
            }

            // Row 3: Locale + Module selectors (hidden in Mini Mode)
            if !vm.isMiniMode {
                HStack(spacing: 6) {
                    Menu {
                        ForEach(locales, id: \.self) { loc in
                            Button {
                                Task { await vm.switchLocale(loc) }
                            } label: {
                                if let counts = vm.auditSummary?.perLocale[loc], counts.missing > 0 {
                                    Text("\(loc) (缺 \(counts.missing))")
                                } else {
                                    Text(loc)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(shortLocale(vm.selectedLocale))
                                .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Menu {
                        ForEach(vm.modules) { mod in
                            Button {
                                Task { await vm.switchModule(mod.id) }
                            } label: {
                                let badge = mod.gapCount > 0 ? " · 缺\(mod.missing)" : ""
                                Text("\(mod.priority.isEmpty ? "" : "[\(mod.priority)] ")\(mod.id)\(badge)")
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(vm.selectedModule)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                    }
                    .menuStyle(.borderlessButton)

                    Button {
                        Task { await vm.reloadTasks() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(IconPillButtonStyle(theme: theme))
                    .help("刷新清单与 MCP 动态编排")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 9)
    }

    private func shortLocale(_ loc: String) -> String {
        switch loc {
        case "Global_zh-tw": return "国际·繁中"
        case "Global_ko-kr": return "国际·韩文"
        case "Global_en-us": return "国际·英文"
        case "CN": return "国服 CN"
        case "JP": return "日服 JP"
        default: return loc
        }
    }
}

private struct HealthDot: View {
    let theme: StudioTheme
    let ok: Bool
    let label: String

    var body: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(ok ? theme.emerald : theme.amber)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(ok ? theme.textSecondary : theme.amber)
        }
    }
}

// MARK: - Mini Collapsed Bar Mode

private struct MiniMissionStrip: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let task = vm.navigator.activeTask {
                HStack(spacing: 6) {
                    Text("#\(task.index)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.accentText)
                    Text(task.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    CostBadge(theme: theme, cost: task.cost)
                }

                Text(task.instruction)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Button {
                        Task { await vm.captureCurrent() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("拍摄")
                                .font(.system(size: 12, weight: .semibold))
                            KeycapPill(theme: theme, text: vm.shortcuts.spec(for: .capture).displayString, inverted: true)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await vm.retakeLast() }
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 30, height: 28)
                            .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("重拍上一张 (\(vm.shortcuts.spec(for: .retakeLast).displayString))")

                    Button {
                        vm.skipCurrent()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 10.5))
                            .frame(width: 30, height: 28)
                            .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("跳过 (\(vm.shortcuts.spec(for: .skipNext).displayString))")
                }
            }
        }
        .padding(12)
    }
}

// MARK: - 2. Active Mission Section

private struct MissionFocusSection: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let task = vm.navigator.activeTask {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("#\(task.index)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.accentText)

                    Text(task.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    Spacer()

                    CostBadge(theme: theme, cost: task.cost)
                }

                Text(task.instruction)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !task.caution.isEmpty {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: task.cost == .cancel ? "exclamationmark.triangle.fill" : "info.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(task.cost == .cancel ? theme.amber : theme.textMuted)
                            .padding(.top, 1.5)
                        Text(task.caution)
                            .font(.system(size: 11.5))
                            .foregroundStyle(task.cost == .cancel ? theme.amber : theme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // 1:1 Reference template strip
                if let ref = task.reference, let refImg = vm.loadLocalImage(path: ref.path) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("参考样图 · \(ref.locale)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(theme.textMuted)
                            Spacer()
                            Text("\(task.key)  \(task.boxLabel)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                        }

                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.previewWell)
                            Image(nsImage: refImg)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(maxHeight: 52)
                                .padding(6)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(theme.hairline)
                        )
                    }
                } else {
                    Text("\(task.key)  \(task.boxLabel)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                }

                // Action Row
                HStack(spacing: 8) {
                    Button {
                        Task { await vm.captureCurrent() }
                    } label: {
                        HStack(spacing: 6) {
                            if vm.isCapturing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(task.isCaptured ? "覆盖重拍此项" : "拍摄当前项")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer(minLength: 4)
                            KeycapPill(theme: theme, text: vm.shortcuts.spec(for: .capture).displayString, inverted: true)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isCapturing)

                    Button {
                        vm.movePrevious()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 31)
                            .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("上一项 (\(vm.shortcuts.spec(for: .previousItem).displayString))")

                    Button {
                        vm.skipCurrent()
                    } label: {
                        HStack(spacing: 3) {
                            Text("跳过")
                                .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 9.5))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 31)
                        .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .foregroundStyle(theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("跳过当前项 (\(vm.shortcuts.spec(for: .skipNext).displayString))")
                }
            } else {
                Text("当前筛选下没有模板任务")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            }
        }
        .padding(12)
    }
}

private struct CostBadge: View {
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
        Text(cost.badgeTitle)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

// MARK: - 3. Dual-Layer Instant Review Strip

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

    private var statusMessage: String {
        if let warn = capture.quality.warnings.first {
            return warn.message
        }
        return "清晰静态帧 · \(capture.width)×\(capture.height) · 亮度 \(Int(capture.quality.roiMeanLuma))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: capture.quality.isError || capture.quality.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(statusColor)

                Text("刚拍完 #\(task.index)")
                    .font(.system(size: 12, weight: .semibold))

                Text(task.key)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)

                Spacer()

                Button {
                    Task { await vm.retakeLast() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("重拍")
                            .font(.system(size: 11, weight: .medium))
                        KeycapPill(theme: theme, text: vm.shortcuts.spec(for: .retakeLast).displayString, inverted: false)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Button {
                    vm.openLoupe(for: task.key)
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.previewWell)
                        if let focusImg = vm.loadLocalImage(path: capture.focusPath) {
                            Image(nsImage: focusImg)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .padding(3)
                        }
                        Text("1:1 局部")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 74)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(statusColor.opacity(0.6), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("点击打开 640×360 大图检视 (\(vm.shortcuts.spec(for: .toggleLoupe).displayString))")

                Button {
                    vm.openLoupe(for: task.key)
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.black)
                        if let thumbImg = vm.loadLocalImage(path: capture.thumbPath) {
                            Image(nsImage: thumbImg)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.7), in: Circle())
                            .padding(4)
                    }
                    .frame(width: 128, height: 74)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(theme.hairlineStrong, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("打开 640×360 全屏大图 (\(vm.shortcuts.spec(for: .toggleLoupe).displayString))")
            }

            Text(statusMessage)
                .font(.system(size: 11))
                .foregroundStyle(capture.quality.warnings.isEmpty ? theme.textSecondary : statusColor)
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(theme.surface.opacity(theme.isDark ? 0.65 : 0.78))
    }
}

// MARK: - 4. Grouped To-Do Checklist (Scrollbar-Safe Gutter)

private struct TaskChecklistSection: View {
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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("采集清单")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)

                Spacer()

                Toggle(isOn: Binding(
                    get: { vm.navigator.gapsOnly },
                    set: { val in
                        vm.navigator.gapsOnly = val
                        vm.navigator.ensureValidActiveKey()
                    }
                )) {
                    Text("只看缺口")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }
            .padding(.leading, 12)
            .padding(.trailing, 18)
            .padding(.vertical, 7)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groupedTasks, id: \.0) { groupName, items in
                            let doneCount = items.filter(\.isCaptured).count
                            HStack {
                                Text(groupName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(theme.textMuted)
                                Spacer()
                                Text("\(doneCount)/\(items.count)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.textMuted)
                            }
                            .padding(.leading, 12)
                            .padding(.trailing, 22)
                            .padding(.top, 8)
                            .padding(.bottom, 3)

                            ForEach(items) { task in
                                TaskChecklistRow(
                                    theme: theme,
                                    task: task,
                                    isActive: vm.navigator.activeTask?.key == task.key,
                                    isSkipped: vm.navigator.skippedKeys.contains(task.key),
                                    onSelect: { vm.navigator.select(key: task.key) },
                                    onPreview: { vm.openLoupe(for: task.key) },
                                    onClear: { Task { await vm.clearCapture(key: task.key) } }
                                )
                                .id(task.key)
                            }
                        }
                    }
                    .padding(.bottom, 10)
                }
                .onChange(of: vm.navigator.activeKey) { _, newKey in
                    if let newKey {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(newKey, anchor: .center)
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

    private var statusIcon: (String, Color) {
        if let cap = task.capture {
            if cap.quality.isError { return ("exclamationmark.circle.fill", theme.crimson) }
            if cap.quality.isWarning { return ("exclamationmark.triangle.fill", theme.amber) }
            return ("checkmark.circle.fill", theme.emerald)
        }
        if isActive { return ("largecircle.fill.circle", theme.accentText) }
        if isSkipped { return ("forward.circle", theme.textMuted) }
        return ("circle", theme.textMuted)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: statusIcon.0)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(statusIcon.1)
                .frame(width: 16)

            Text("\(task.index).")
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.textMuted)
                .frame(width: 20, alignment: .trailing)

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
                HStack(spacing: 6) {
                    Button(action: onPreview) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("查看已拍原图")

                    Button(action: onClear) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("清除此项截图")
                }
            } else if !task.audit.issues.isEmpty {
                Text(auditShortBadge(task.audit.issues))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(theme.amber)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(theme.amber.opacity(0.14), in: Capsule())
            }
        }
        .padding(.leading, 12)
        // Reserve 22pt trailing gutter so macOS overlay scrollbars never cover row actions
        .padding(.trailing, 22)
        .padding(.vertical, 5)
        .background(isActive ? theme.accent.opacity(theme.isDark ? 0.17 : 0.12) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private func auditShortBadge(_ issues: [String]) -> String {
        if issues.contains("missing") { return "缺失" }
        if issues.contains("underscore_filename") { return "下划线" }
        if issues.contains("size_mismatch") { return "尺寸偏" }
        return "待修"
    }
}

// MARK: - 5. Bottom Status & Handoff Footer

private struct BottomActionBar: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        VStack(spacing: 6) {
            if let banner = vm.statusBanner {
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

            if !vm.gitBranch.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(theme.textMuted)
                    Text(vm.gitBranch)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                    if vm.gitDirtyCount > 0 {
                        Text("(\(vm.gitDirtyCount) 改动)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(theme.amber)
                    }
                    Spacer()
                }
            }

            HStack(spacing: 6) {
                Button {
                    vm.copySessionPath()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                        Text("复制 Session 路径")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("复制本组无损原图目录给 AI 批量精裁")

                Button {
                    vm.revealSessionInFinder()
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5))
                        .frame(width: 28, height: 26)
                        .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("在访达中打开原图目录")

                Spacer()

                Button {
                    Task { await vm.runVerify() }
                } label: {
                    HStack(spacing: 4) {
                        if vm.isVerifying {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "checkmark.shield")
                                .font(.system(size: 11))
                        }
                        Text("BAAS 校验")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(vm.isVerifying)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

// MARK: - On-Demand 640x360 Loupe Inspector

struct LoupeInspectorView: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var theme: StudioTheme { StudioTheme(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(spacing: 10) {
            if let task = vm.navigator.lastCapturedTask, let cap = task.capture {
                HStack {
                    Spacer().frame(width: 24)
                    Text("#\(task.index) \(task.title)")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(task.key)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                    Button {
                        Task {
                            vm.closeLoupe()
                            await vm.retakeLast()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                            Text("撤回重拍")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)

                    Button {
                        vm.closeLoupe()
                    } label: {
                        Text("关闭 (Esc)")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }

                if let img = vm.loadLocalImage(path: cap.loupePath) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .frame(width: 640, height: 360)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(theme.hairlineStrong)
                        )
                }

                HStack {
                    Text("原始分辨率 \(cap.width)×\(cap.height) · \(cap.channels)通道 BGR · 目标框 \(task.boxLabel)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    if let warn = cap.quality.warnings.first {
                        Text(warn.message)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.amber)
                    } else {
                        Text("质量体检通过")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.emerald)
                    }
                }
            } else {
                Text("暂无可检视的截图")
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 640, height: 360)
            }
        }
        .padding(14)
        .background(theme.canvas)
        .foregroundStyle(theme.textPrimary)
    }
}

// MARK: - Helpers

private struct KeycapPill: View {
    let theme: StudioTheme
    let text: String
    let inverted: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                inverted ? Color.white.opacity(0.22) : theme.canvas.opacity(0.75),
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
            .foregroundStyle(inverted ? .white : theme.textSecondary)
    }
}

private struct IconPillButtonStyle: ButtonStyle {
    let theme: StudioTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 24, height: 22)
            .background(
                configuration.isPressed ? theme.surfaceElevated : theme.surface,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(theme.hairline)
            )
            .foregroundStyle(theme.textSecondary)
    }
}

private struct BackendErrorBanner: View {
    let theme: StudioTheme
    let error: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(theme.crimson)
                Text("本地后端未就绪")
                    .font(.system(size: 13.5, weight: .semibold))
            }
            Text(error)
                .font(.system(size: 12))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("重试启动", action: retry)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
