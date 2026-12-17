import AppKit
import SwiftUI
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
        isDark ? Color(red: 0.47, green: 0.51, blue: 0.59) : Color(red: 0.46, green: 0.50, blue: 0.56)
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

                    BottomFooterBar(vm: vm, theme: theme)
                }
            }
            .ignoresSafeArea(.container, edges: .top)

            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.emerald, lineWidth: 2)
                .opacity(flashOpacity)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(theme.textPrimary)
        .onHover { vm.setHUDHovered($0) }
        .onChange(of: vm.captureFlashToken) { _, _ in
            flashOpacity = 0.85
            withAnimation(.easeOut(duration: 0.28)) {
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

// MARK: - 1. Unified Compact Chrome (2 Clean Rows)

private struct TopChromeBar: View {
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

                if vm.planSource != nil {
                    Text("MCP")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.accentText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }

                Spacer()

                Text("\(vm.navigator.capturedCount)/\(vm.navigator.totalCount)")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(vm.navigator.isAllCaptured ? theme.emerald : theme.textSecondary)

                ToolbarIconButton(
                    theme: theme,
                    symbol: vm.isMiniMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                    help: vm.isMiniMode ? "展开面板" : "迷你条"
                ) {
                    vm.toggleMiniMode()
                }

                ToolbarIconButton(theme: theme, symbol: "checklist", help: "模板审计") {
                    vm.showAuditSheet = true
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

                if !vm.isMiniMode {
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

                Text(task.instruction)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Button {
                        Task { await vm.captureCurrent() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("拍摄")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            KeycapPill(theme: theme, text: vm.shortcuts.spec(for: .capture).displayString, inverted: true)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 29)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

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

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.instruction)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !task.caution.isEmpty {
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
                    if let ref = task.reference, let refImg = vm.loadLocalImage(path: ref.path) {
                        ZStack(alignment: .topTrailing) {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(theme.previewWell)
                            Image(nsImage: refImg)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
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
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                        Spacer()
                        Text(task.boxLabel)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                    }
                }

                // Shutter & Step Controls
                HStack(spacing: 6) {
                    Button {
                        Task { await vm.captureCurrent() }
                    } label: {
                        HStack(spacing: 6) {
                            if vm.isCapturing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            Text(task.isCaptured ? "重拍" : "拍摄")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer(minLength: 4)
                            KeycapPill(theme: theme, text: vm.shortcuts.spec(for: .capture).displayString, inverted: true)
                        }
                        .padding(.horizontal, 11)
                        .frame(maxWidth: .infinity)
                        .frame(height: 31)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isCapturing)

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
        Text(cost.badgeTitle)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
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
                Circle()
                    .fill(statusColor)
                    .frame(width: 6.5, height: 6.5)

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
                        if let focusImg = vm.loadLocalImage(path: capture.focusPath) {
                            Image(nsImage: focusImg)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .shadow(color: Color.black.opacity(theme.isDark ? 0.35 : 0.14), radius: 2, y: 1)
                                .padding(4)
                        }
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
                        if let thumbImg = vm.loadLocalImage(path: capture.thumbPath) {
                            Image(nsImage: thumbImg)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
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

            Text(telemetryText)
                .font(.system(size: 10.5, design: capture.quality.warnings.isEmpty ? .monospaced : .default))
                .foregroundStyle(capture.quality.warnings.isEmpty ? theme.textMuted : statusColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(vm.surfaceMaterial == .vibrancy ? Color.clear : theme.chromeBar.opacity(0.72))
    }
}

// MARK: - 4. Developer Checklist (Locale-Keyed, Scrollbar-Safe, Hover Actions)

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
                                    isActive: vm.navigator.activeTask?.key == task.key,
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
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo("\(scopeID)/\(newKey)", anchor: .center)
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

            HStack(spacing: 6) {
                if !vm.gitBranch.isEmpty {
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
                }

                Spacer(minLength: 4)

                FooterActionButton(theme: theme, symbol: "doc.on.doc", title: "目录") {
                    vm.copySessionPath()
                }

                FooterActionButton(theme: theme, symbol: "folder", title: nil) {
                    vm.revealSessionInFinder()
                }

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

// MARK: - On-Demand 640x360 Loupe Inspector

struct LoupeInspectorView: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.colorScheme) private var colorScheme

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
                        .padding(.horizontal, 9)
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

                if let img = vm.loadLocalImage(path: cap.loupePath) ?? vm.loadLocalImage(path: cap.rawPath) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .frame(width: 640, height: 360)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(theme.hairlineStrong)
                        )
                }

                HStack {
                    Text("\(cap.width)×\(cap.height) BGR · \(task.boxLabel)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    if let warn = cap.quality.warnings.first {
                        Text(warn.message)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.amber)
                    } else {
                        Text("正常 · Y=\(Int(cap.quality.roiMeanLuma))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.emerald)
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

private struct CompactControlButton: View {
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

private struct FooterActionButton: View {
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

private struct KeycapPill: View {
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

private struct BackendErrorBanner: View {
    let theme: StudioTheme
    let error: String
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
            Button("重试", action: retry)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
