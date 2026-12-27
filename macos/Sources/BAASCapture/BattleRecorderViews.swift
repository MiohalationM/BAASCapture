import AppKit
import SwiftUI
import BAASCaptureCore

// MARK: - Battle Mini Strip (Collapsed Floating Mode)

struct BattleMiniStrip: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let live = vm.battleLive
            HStack(spacing: 6) {
                if let idx = vm.activeBattleIndex {
                    Text("#\(idx)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(live.recording ? theme.crimson : theme.accentText)
                }
                Text(vm.activeBattleItem?.title ?? "快速战斗录屏")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(Int(vm.effectiveBattleFPS)) FPS")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.accentText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }

            if live.recording {
                HStack(spacing: 8) {
                    Circle().fill(theme.crimson).frame(width: 6.5, height: 6.5)
                    Text(battleTimeString(elapsed: live.elapsedSec, duration: live.durationSec))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                    Text("\(String(format: "%.1f", live.actualFps)) fps")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(fpsTint(actual: live.actualFps, target: live.targetFps, theme: theme))
                    Text("丢 \(live.droppedSlots)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(live.droppedSlots > 5 ? theme.amber : theme.textMuted)
                    Spacer()
                    Text("\(String(format: "%.0f", live.sizeMb)) MB")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                }
                .frame(height: 29, alignment: .leading)
            } else if vm.battleAutoRun.running {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("连录 \(vm.battleAutoRun.currentIndex)/\(vm.battleAutoRun.totalCount) · \(vm.battleAutoRun.stage.isEmpty ? "执行中…" : vm.battleAutoRun.stage)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.accentText)
                        .lineLimit(2)
                }
                .frame(height: 29, alignment: .leading)
            } else if vm.battleAssemble.running {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(vm.battleAssemble.stage.isEmpty ? "正在自动编队…" : vm.battleAssemble.stage)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.accentText)
                        .lineLimit(2)
                }
                .frame(height: 29, alignment: .leading)
            } else {
                let msg = vm.statusBannerIsError
                    ? (vm.statusBanner ?? "")
                    : (vm.activeBattleItem?.formationDisplay.isEmpty == false
                        ? (vm.activeBattleItem?.formationDisplay ?? "")
                        : "进入纯战斗画面后按快捷键开始无损录制")
                Text(msg)
                    .font(.system(size: 11.5))
                    .foregroundStyle(vm.statusBannerIsError ? theme.crimson : theme.textSecondary)
                    .lineLimit(2)
                    .frame(height: 29, alignment: .topLeading)
            }

            HStack(spacing: 6) {
                if vm.battleAutoRun.running {
                    Button {
                        Task { await vm.stopBattleAutoRun() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.circle.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(vm.battleAutoRun.stopping ? "正在中止连录…" : "中止自动连录")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 29)
                        .background(theme.crimson, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.battleAutoRun.stopping)
                } else {
                    BattleRecordButton(vm: vm, theme: theme, compact: true)
                    if live.recording {
                        CompactControlButton(
                            theme: theme,
                            symbol: "star.fill",
                            help: "标记难例帧 \(vm.shortcuts.spec(for: .retakeLast).displayString)"
                        ) {
                            Task { await vm.markBattleFrame() }
                        }
                    } else {
                        CompactControlButton(
                            theme: theme,
                            symbol: "person.3.sequence.fill",
                            help: "一键自动编队 \(vm.shortcuts.spec(for: .toggleLoupe).displayString)"
                        ) {
                            Task { await vm.assembleActiveBattleTeam() }
                        }
                        .disabled(!vm.canAssembleActiveBattle)
                        .opacity(vm.canAssembleActiveBattle ? 1.0 : 0.45)

                        CompactControlButton(theme: theme, symbol: "chevron.left", help: "上一局") {
                            Task { await vm.selectAdjacentBattleItem(delta: -1) }
                        }
                        CompactControlButton(theme: theme, symbol: "chevron.right", help: "下一局") {
                            Task { await vm.selectAdjacentBattleItem(delta: 1) }
                        }
                    }
                }
            }
        }
        .padding(12)
    }
}

// MARK: - Primary Record / Stop Button

struct BattleRecordButton: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme
    let compact: Bool

    var body: some View {
        let live = vm.battleLive
        let recording = live.recording
        let busy = vm.isStartingBattle || live.stopping

        Button {
            Task { await vm.toggleBattleRecording() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: recording ? "stop.fill" : "record.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 15)
                Text(
                    live.stopping ? "封装 MCAP…"
                        : (vm.isStartingBattle ? "启动抓帧…"
                            : (recording ? "停止并保存" : (vm.activeBattleItem?.recorded == true ? "重新录制" : "开始录制")))
                )
                Spacer(minLength: 4)
                KeycapPill(theme: theme, text: vm.shortcuts.spec(for: .capture).displayString, inverted: true)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 29 : 32)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(recording ? theme.crimson : theme.accent)
                    .brightness(busy ? -0.10 : 0)
            )
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(busy || vm.battleAssemble.running || vm.battleAutoRun.running)
    }
}

// MARK: - Active Battle Mission Section

struct BattleMissionSection: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        let live = vm.battleLive
        let item = vm.activeBattleItem

        VStack(alignment: .leading, spacing: 9) {
            if let state = vm.battleState, !state.recorderPythonReady {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.amber)
                    Text("未检测到带 protobuf 的录制 Python（请确认 BAAS_Cpp/.venv 已就绪）")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .background(theme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let idx = vm.activeBattleIndex {
                    Text("#\(idx)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(live.recording ? theme.crimson : theme.accentText)
                }
                Text(item?.title ?? "自由战斗录制")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                if let boss = item?.boss, !boss.isEmpty {
                    Text(boss)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
            }

            // Primary Start/Stop + Queue Step or Hard-Frame Mark
            HStack(spacing: 6) {
                BattleRecordButton(vm: vm, theme: theme, compact: false)

                if live.recording {
                    Button {
                        Task { await vm.markBattleFrame() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.amber)
                            Text(live.markedCount > 0 ? "难例 \(live.markedCount)" : "标难例")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 32)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.hairlineStrong))
                    }
                    .buttonStyle(.plain)
                    .help("在当前帧写入难例标记 \(vm.shortcuts.spec(for: .retakeLast).displayString)")
                } else {
                    CompactControlButton(
                        theme: theme,
                        symbol: "chevron.left",
                        help: "上一局 \(vm.shortcuts.spec(for: .previousItem).displayString)"
                    ) {
                        Task { await vm.selectAdjacentBattleItem(delta: -1) }
                    }
                    CompactControlButton(
                        theme: theme,
                        symbol: "chevron.right",
                        help: "下一局 \(vm.shortcuts.spec(for: .skipNext).displayString)"
                    ) {
                        Task { await vm.selectAdjacentBattleItem(delta: 1) }
                    }
                }
            }

            // Quick FPS & Duration Overrides (Row A)
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ForEach([30.0, 10.0], id: \.self) { fpsVal in
                        let selected = Int(vm.effectiveBattleFPS.rounded()) == Int(fpsVal)
                        Button {
                            vm.battleFPSOverride = fpsVal
                        } label: {
                            Text("\(Int(fpsVal)) FPS")
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium, design: .monospaced))
                                .foregroundStyle(selected ? .white : theme.textSecondary)
                                .padding(.horizontal, 7)
                                .frame(height: 22)
                                .background(
                                    selected ? theme.accent : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(live.recording || vm.battleAutoRun.running)
                    }
                }
                .padding(2)
                .background(theme.surfaceControl, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                HStack(spacing: 2) {
                    ForEach([(50.0, "50s"), (60.0, "60s"), (90.0, "90s"), (0.0, "手动")], id: \.0) { durVal, label in
                        let selected = Int(vm.effectiveBattleDuration.rounded()) == Int(durVal)
                        Button {
                            vm.battleDurationOverride = durVal
                        } label: {
                            Text(label)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : theme.textSecondary)
                                .padding(.horizontal, 6.5)
                                .frame(height: 22)
                                .background(
                                    selected ? theme.accent : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(live.recording || vm.battleAutoRun.running)
                    }
                }
                .padding(2)
                .background(theme.surfaceControl, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                Spacer(minLength: 0)
            }

            // Skill Aiming Dark-Screen Toggle + Unattended Auto-Run Queue (Row B)
            HStack(spacing: 6) {
                Button {
                    Task { await vm.toggleBattleAutoSkillCasts() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: vm.battleAutoSkillCasts ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(vm.battleAutoSkillCasts ? "技能暗屏: 开" : "技能暗屏: 关")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(vm.battleAutoSkillCasts ? theme.emerald : theme.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        (vm.battleAutoSkillCasts ? theme.emerald : theme.textMuted).opacity(vm.battleAutoSkillCasts ? 0.14 : 0.10),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder((vm.battleAutoSkillCasts ? theme.emerald : theme.hairlineStrong).opacity(vm.battleAutoSkillCasts ? 0.35 : 0.8))
                    )
                }
                .buttonStyle(.plain)
                .disabled(live.recording || vm.battleAutoRun.running)
                .help("录屏中途自动暂关 AUTO 2–3 次，提起 EX 技能卡保持 ~1.8s 录制真实暗屏瞄准帧并施放，随后恢复 AUTO（自动标难例）")

                Spacer()

                if vm.battleAutoRun.running {
                    Button {
                        Task { await vm.stopBattleAutoRun() }
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(vm.battleAutoRun.stopping ? "中止中" : "中止连录")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(theme.crimson, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.battleAutoRun.stopping)
                    .help("安全中止无人值守自动连录队列")
                } else {
                    Button {
                        Task { await vm.startBattleAutoRun() }
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "play.square.stack.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(vm.battlePendingCount > 0 ? "自动连录(\(vm.battlePendingCount))" : "自动连录")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(vm.canStartBattleAutoRun ? theme.accentText : theme.textMuted)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(
                            (vm.canStartBattleAutoRun ? theme.accent : theme.textMuted).opacity(0.13),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder((vm.canStartBattleAutoRun ? theme.accent : theme.textMuted).opacity(0.28))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.canStartBattleAutoRun)
                    .help("在「模擬總力戰 編輯」或含「再次進入」大厅，全自动执行：编队 → 出击 → 跳动画 → 开AUTO → 录屏 → 前往大厅重置 → 下一局")
                }
            }

            if vm.battleAutoRun.running {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("自动连录 \(vm.battleAutoRun.currentIndex)/\(vm.battleAutoRun.totalCount)")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(theme.accentText)
                            if !vm.battleAutoRun.itemTitle.isEmpty {
                                Text(vm.battleAutoRun.itemTitle)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.textPrimary)
                                    .lineLimit(1)
                            }
                        }
                        Text(vm.battleAutoRun.stage.isEmpty ? "正在执行无人值守队列…" : vm.battleAutoRun.stage)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(theme.accent.opacity(theme.isDark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.accent.opacity(0.35)))
            }

            // Live Telemetry Strip while recording, Assemble progress while running, OR Formation & Hint card while idle
            if live.recording {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(theme.crimson)
                            .frame(width: 7, height: 7)
                        let castsDone = live.skillCastsDone ?? 0
                        Text(
                            live.stopping
                                ? "正在封装无损 MCAP…"
                                : (castsDone > 0 ? "正在无损录制 · 技能 \(castsDone)" : "正在无损录制 1280×720")
                        )
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.crimson)
                        Spacer()
                        Text(battleTimeString(elapsed: live.elapsedSec, duration: live.durationSec))
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                    }

                    if live.durationSec > 0 {
                        let frac = min(1.0, max(0.0, live.elapsedSec / live.durationSec))
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(theme.surfaceControl)
                                Capsule().fill(theme.crimson)
                                    .frame(width: max(4, geo.size.width * frac))
                            }
                        }
                        .frame(height: 5)
                    }

                    HStack(spacing: 10) {
                        TelemetryStat(
                            label: "实测帧率",
                            value: "\(String(format: "%.1f", live.actualFps))",
                            tint: fpsTint(actual: live.actualFps, target: live.targetFps, theme: theme),
                            theme: theme
                        )
                        TelemetryStat(
                            label: "重复帧",
                            value: "\(String(format: "%.1f%%", live.duplicateRate * 100))",
                            tint: live.duplicateRate > 0.15 ? theme.amber : theme.textPrimary,
                            theme: theme
                        )
                        TelemetryStat(
                            label: "丢拍",
                            value: "\(live.droppedSlots)",
                            tint: live.droppedSlots > 5 ? theme.amber : theme.emerald,
                            theme: theme
                        )
                        TelemetryStat(
                            label: "体积",
                            value: "\(String(format: "%.0fM", live.sizeMb))",
                            tint: theme.textPrimary,
                            theme: theme
                        )
                    }
                }
                .padding(9)
                .background(theme.crimson.opacity(theme.isDark ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.crimson.opacity(0.35)))
            } else if vm.battleAutoRun.running {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("连录 \(vm.battleAutoRun.currentIndex)/\(vm.battleAutoRun.totalCount) · \(vm.battleAutoRun.stage.isEmpty ? "执行中…" : vm.battleAutoRun.stage)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.accentText)
                        .lineLimit(2)
                }
                .frame(height: 29, alignment: .leading)
            } else if vm.battleAssemble.running {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动编队执行中")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.accentText)
                        Text(vm.battleAssemble.stage.isEmpty ? "正在扫描并勾选目标阵容…" : vm.battleAssemble.stage)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(9)
                .background(theme.accent.opacity(theme.isDark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.accent.opacity(0.35)))
            } else if let item {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .leading, spacing: 4) {
                            if !item.formationDisplay.isEmpty {
                                Text(item.formationDisplay)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(theme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !item.note.isEmpty {
                                Text(item.note)
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 4)
                        if vm.autoFormationReady && !item.formation.isEmpty {
                            Button {
                                Task { await vm.assembleActiveBattleTeam() }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "person.3.sequence.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("一键编队")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(theme.accentText)
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(theme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.accent.opacity(0.28)))
                            }
                            .buttonStyle(.plain)
                            .help("在游戏「編輯」或「快速編輯」界面调用 BAAS 自动编队（快捷键 \(vm.shortcuts.spec(for: .toggleLoupe).displayString)）")
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.previewWell, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.hairline))
            }
        }
        .padding(12)
    }
}

private struct TelemetryStat: View {
    let label: String
    let value: String
    let tint: Color
    let theme: StudioTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(theme.textMuted)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Last Recorded QC Strip (First & Last Frame Thumbnails)

struct BattleReviewStrip: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme
    let result: BattleRecordingResult

    private var statusColor: Color {
        result.isHealthy ? theme.emerald : theme.amber
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: result.isHealthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusColor)

                Text(result.sampleId)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button {
                    Task { await vm.deleteBattleRecording(sampleId: result.sampleId, itemId: result.itemId) }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "trash")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("删掉重录")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(theme.crimson)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(theme.crimson.opacity(0.11), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(vm.battleLive.recording || vm.battleAutoRun.running)
            }

            if !result.firstPreviewPath.isEmpty || !result.lastPreviewPath.isEmpty {
                HStack(spacing: 7) {
                    PreviewThumbCard(path: result.firstPreviewPath, badge: "首帧", theme: theme, borderColor: statusColor.opacity(0.5))
                    PreviewThumbCard(path: result.lastPreviewPath, badge: "尾帧", theme: theme, borderColor: statusColor.opacity(0.5))
                }
            }

            HStack(spacing: 6) {
                Text("\(result.ticks) 帧 · \(String(format: "%.1f", result.actualFps)) fps · 重复 \(String(format: "%.1f%%", result.duplicateRate * 100)) · 丢 \(result.droppedSlots)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(result.isHealthy ? theme.textSecondary : theme.amber)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(String(format: "%.0f", result.sizeMb)) MB")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(vm.surfaceMaterial == .vibrancy ? Color.clear : theme.chromeBar.opacity(0.72))
    }
}

private struct PreviewThumbCard: View {
    let path: String
    let badge: String
    let theme: StudioTheme
    let borderColor: Color

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(theme.previewWell)
            if !path.isEmpty {
                FramePreview(path: path)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            Text(badge)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(4)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 72)
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(borderColor, lineWidth: 1))
    }
}

// MARK: - Battle Queue Checklist

struct BattleQueueSection: View {
    @Bindable var vm: CaptureViewModel
    let theme: StudioTheme

    var body: some View {
        let items = vm.battleState?.items ?? []
        let activeID = vm.activeBattleItem?.id
        let liveID = vm.battleLive.recording ? vm.battleLive.itemId : nil

        VStack(spacing: 0) {
            HStack {
                Text("录屏清单")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                Spacer()
                Button {
                    vm.showAddBattleSheet = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("自定义局")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(theme.accentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(vm.battleLive.recording || vm.battleAutoRun.running)
            }
            .padding(.leading, 12)
            .padding(.trailing, 18)
            .padding(.vertical, 6)

            if items.isEmpty {
                VStack(spacing: 6) {
                    Text("暂无预设战斗清单")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                    Text("可直接点上方「开始录制」快速开录，或点右上角「+ 自定义局」添加")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            BattleQueueRow(
                                theme: theme,
                                index: idx + 1,
                                item: item,
                                isActive: activeID == item.id,
                                isRecording: liveID == item.id,
                                onSelect: {
                                    guard !vm.battleLive.recording, !vm.battleAutoRun.running else { return }
                                    Task { await vm.selectBattleItem(item.id) }
                                },
                                onDelete: {
                                    guard !vm.battleLive.recording, !vm.battleAutoRun.running else { return }
                                    Task { await vm.deleteBattleRecording(sampleId: item.sampleId, itemId: item.id) }
                                }
                            )
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }
}

private struct BattleQueueRow: View {
    let theme: StudioTheme
    let index: Int
    let item: BattleQueueItem
    let isActive: Bool
    let isRecording: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    @State private var isHovered = false

    private var icon: (String, Color) {
        if isRecording { return ("record.circle.fill", theme.crimson) }
        if let res = item.result {
            return res.isHealthy ? ("checkmark.circle.fill", theme.emerald) : ("exclamationmark.triangle.fill", theme.amber)
        }
        if isActive { return ("largecircle.fill.circle", theme.accentText) }
        return ("circle", theme.textMuted.opacity(0.75))
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon.0)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(icon.1)
                .frame(width: 15)

            Text("\(index).")
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.textMuted)
                .frame(width: 20, alignment: .trailing)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(item.recorded ? theme.textSecondary : theme.textPrimary)
                    .lineLimit(1)
                Text(item.formationDisplay.isEmpty ? item.boss : item.formationDisplay)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let res = item.result {
                Text("\(String(format: "%.0f", res.actualFps))f · \(String(format: "%.0fM", res.sizeMb))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(res.isHealthy ? theme.emerald : theme.amber)
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .opacity(isHovered || isActive ? 1.0 : 0.4)
                .help("删除该局录像以便重录")
            } else {
                Text("\(Int(item.fps))f/\(item.duration > 0 ? "\(Int(item.duration))s" : "手")")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(theme.surfaceControl, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .padding(.vertical, 5)
        .background(
            isRecording
                ? theme.crimson.opacity(theme.isDark ? 0.18 : 0.10)
                : (isActive ? theme.accent.opacity(theme.isDark ? 0.16 : 0.11) : (isHovered ? theme.surfaceHover : Color.clear)),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .padding(.leading, 6)
        .padding(.trailing, 16)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
    }
}

// MARK: - Battle Footer

struct BattleFooterBar: View {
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
                Button {
                    vm.chooseBattleDatasetFolder()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "externaldrive")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(vm.battleDatasetShortName)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(theme.surfaceHover.opacity(0.6), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("切换 MCAP 输出目录：\(vm.battleState?.datasetRoot ?? "")")
                .disabled(vm.battleLive.recording)

                Spacer(minLength: 4)

                FooterActionButton(theme: theme, symbol: "folder", title: "打开目录") {
                    vm.revealBattleDatasetInFinder()
                }
                .help("在 Finder 中打开已录制的 MCAP 数据集目录")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(vm.surfaceMaterial == .vibrancy ? Color.clear : theme.chromeBar)
    }
}

// MARK: - Add Custom Battle Item Sheet

struct AddBattleItemSheet: View {
    @Bindable var vm: CaptureViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var boss = "Drumbarka_Extreme_Mock"
    @State private var formationDisplay = ""
    @State private var formationEn = ""
    @State private var borrow = ""
    @State private var fps: Double = 30
    @State private var duration: Double = 50
    @State private var note = "进纯战斗画面开 AUTO 后按 ⌥⇧S 开录"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新增自定义录屏局")
                .font(.system(size: 15, weight: .semibold))

            Form {
                TextField("标题（如 D6 · 黑影 EX）", text: $title)
                TextField("Boss 标识", text: $boss)
                TextField("阵容备注（简中）", text: $formationDisplay)
                TextField("SchaleDB 英文阵容（逗号分隔）", text: $formationEn)
                TextField("助战角色（可选，如 Haruka (Dress)）", text: $borrow)
                Picker("帧率", selection: $fps) {
                    Text("30 FPS（重点局）").tag(30.0)
                    Text("10 FPS（大批量补卡）").tag(10.0)
                }
                Picker("时长", selection: $duration) {
                    Text("50 秒自动停").tag(50.0)
                    Text("60 秒自动停").tag(60.0)
                    Text("90 秒自动停").tag(90.0)
                    Text("手动停止").tag(0.0)
                }
                TextField("操作提示", text: $note)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("添加并选中") {
                    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        await vm.addCustomBattleItem(
                            title: cleanTitle.isEmpty ? boss : cleanTitle,
                            boss: boss,
                            formationDisplay: formationDisplay,
                            formationEn: formationEn,
                            borrow: borrow,
                            fps: fps,
                            duration: duration,
                            note: note
                        )
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 420)
    }
}

// MARK: - Helpers

private func battleTimeString(elapsed: Double, duration: Double) -> String {
    if duration > 0 {
        return String(format: "%.1fs / %.0fs", elapsed, duration)
    }
    return String(format: "%.1fs", elapsed)
}

private func fpsTint(actual: Double, target: Double, theme: StudioTheme) -> Color {
    if actual <= 0 { return theme.textMuted }
    if actual >= target * 0.92 { return theme.emerald }
    if actual >= target * 0.75 { return theme.amber }
    return theme.crimson
}
