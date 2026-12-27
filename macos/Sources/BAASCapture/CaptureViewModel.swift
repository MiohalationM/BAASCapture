import AppKit
import Foundation
import Observation
import BAASCaptureCore

@MainActor
@Observable
final class CaptureViewModel {
    // Persistent configuration
    var repoRoot: String
    var recentRepos: [String]
    var pythonPath: String
    var adbPath: String
    var selectedSerial: String
    var selectedLocale: String
    var selectedModule: String
    var shortcuts: ShortcutMap
    var soundEnabled: Bool
    var appearanceMode: AppearanceMode
    var surfaceMaterial: SurfaceMaterial
    var autoDimOnUnfocus: Bool
    var isMiniMode: Bool = false
    var isHUDHovered: Bool = true
    var workspaceMode: AppWorkspaceMode

    // Battle MCAP Recorder state
    var battleState: BattleStateResponse?
    var battleFPSOverride: Double?
    var battleDurationOverride: Double?
    var isStartingBattle = false
    var showAddBattleSheet = false

    // Backend & Device state
    var backendReady = false
    var backendStatusText = "正在启动本地引擎..."
    var backendError: String?
    var backendErrorIsMissingPython = false
    var resolvedPythonPath: String = ""
    var resolvedAdbPath: String = ""
    var devices: [ADBDevice] = []
    var adbAvailable = true
    var deviceHealth: DeviceHealth = .disconnected
    var isScanningDevices = false

    // Repo & Session state
    var auditSummary: RepoAuditSummary?
    var modules: [ModuleSummary] = []
    var navigator = SessionNavigator()
    var sessionDir: String = ""
    var moduleDisplayName: String = ""
    var modulePriority: String = ""
    var planSource: String?
    var gitBranch: String = ""
    var gitBranches: [String] = []
    var gitDirtyCount: Int = 0
    var gitDirtyFiles: [String] = []

    // Capture & UI state
    var isCapturing = false
    var isVerifying = false
    var statusBanner: String?
    var statusBannerIsError = false
    var captureFlashToken: Int = 0
    var captureResult = CaptureResult.saved
    var lastTiming: (capturedAt: String, milliseconds: Int)?
    var taskRevision = 0

    enum CaptureResult { case saved, warning, failed }
    var showLoupe = false
    var showDevicePopover = false
    var showMCPPopover = false
    var showGitPopover = false
    var showAuditSheet = false
    var showSettingsSheet = false
    var verifyReport: VerifyReport?
    var showVerifySheet = false

    // Callbacks wired by FloatingHUDController
    var onToggleLoupeWindow: ((Bool) -> Void)?
    var onToggleHUDVisibility: (() -> Void)?
    var onShortcutsChanged: ((ShortcutMap) -> Void)?
    var onAppearanceChanged: ((AppearanceMode, SurfaceMaterial) -> Void)?
    var onAlphaChanged: ((CGFloat) -> Void)?
    var onMiniModeChanged: ((Bool) -> Void)?

    private let processManager = BackendProcessManager()
    private var client: BackendClient?
    private var healthTimer: Timer?
    private var hudSyncTimer: Timer?
    private var battlePollTimer: Timer?
    private var lastSeenControlSeq: Int?
    private var lastSeenPlansMtime: Double = 0
    private var lastSeenBattlePlanMtime: Double = 0
    private var wasBattleRecording = false
    private var wasBattleAssembling = false
    private var wasBattleAutoRunning = false
    private var lastAutoDeviceProbe = Date.distantPast
    private var scope: [String] { [repoRoot, selectedLocale, selectedModule] }
    private var loadedScope: [String] = []
    private var requestID = 0
    private var isEditingFrame = false
    private var pollingHUD = false

    init() {
        let defaults = UserDefaults.standard
        let savedRepo = defaults.string(forKey: AppBrand.defaultsKey("repoRoot")) ?? ""
        let savedRecents = defaults.stringArray(forKey: AppBrand.defaultsKey("recentRepos")) ?? []
        let discovered = EnvironmentSupport.discoverBAASRepos(saved: savedRepo, recent: savedRecents)
        let initialRepo: String
        if EnvironmentSupport.isValidBAASRepo(at: savedRepo) {
            initialRepo = EnvironmentSupport.normalizePath(savedRepo)
        } else {
            initialRepo = discovered.first ?? ""
        }
        var mergedRecents = savedRecents.filter { EnvironmentSupport.isValidBAASRepo(at: $0) }
        for found in discovered {
            mergedRecents = EnvironmentSupport.updateRecentRepos(mergedRecents, adding: found)
        }
        if !initialRepo.isEmpty {
            mergedRecents = EnvironmentSupport.updateRecentRepos(mergedRecents, adding: initialRepo)
        }
        self.repoRoot = initialRepo
        self.recentRepos = mergedRecents
        self.pythonPath = defaults.string(forKey: AppBrand.defaultsKey("pythonPath")) ?? ""
        self.adbPath = defaults.string(forKey: AppBrand.defaultsKey("adbPath")) ?? ""
        self.selectedSerial = defaults.string(forKey: AppBrand.defaultsKey("selectedSerial")) ?? ""
        self.selectedLocale = defaults.string(forKey: AppBrand.defaultsKey("selectedLocale")) ?? "Global_zh-tw"
        self.selectedModule = defaults.string(forKey: AppBrand.defaultsKey("selectedModule")) ?? "total_assault"
        self.soundEnabled = defaults.object(forKey: AppBrand.defaultsKey("soundEnabled")) as? Bool ?? true
        if let rawApp = defaults.string(forKey: AppBrand.defaultsKey("appearanceMode")),
           let mode = AppearanceMode(rawValue: rawApp) {
            self.appearanceMode = mode
        } else {
            self.appearanceMode = .system
        }
        if let rawMat = defaults.string(forKey: AppBrand.defaultsKey("surfaceMaterial")),
           let mat = SurfaceMaterial(rawValue: rawMat) {
            self.surfaceMaterial = mat
        } else {
            self.surfaceMaterial = .solid
        }
        self.autoDimOnUnfocus = defaults.object(forKey: AppBrand.defaultsKey("autoDimOnUnfocus")) as? Bool ?? false
        if let rawMode = defaults.string(forKey: AppBrand.defaultsKey("workspaceMode")),
           let mode = AppWorkspaceMode(rawValue: rawMode) {
            self.workspaceMode = mode
        } else {
            self.workspaceMode = .template
        }

        if let data = defaults.data(forKey: AppBrand.defaultsKey("shortcuts")),
           let decoded = try? JSONDecoder().decode(ShortcutMap.self, from: data) {
            self.shortcuts = decoded
        } else {
            self.shortcuts = ShortcutMap()
        }
    }

    func savePreferences() {
        let defaults = UserDefaults.standard
        defaults.set(repoRoot, forKey: AppBrand.defaultsKey("repoRoot"))
        defaults.set(recentRepos, forKey: AppBrand.defaultsKey("recentRepos"))
        defaults.set(pythonPath, forKey: AppBrand.defaultsKey("pythonPath"))
        defaults.set(adbPath, forKey: AppBrand.defaultsKey("adbPath"))
        defaults.set(selectedSerial, forKey: AppBrand.defaultsKey("selectedSerial"))
        defaults.set(selectedLocale, forKey: AppBrand.defaultsKey("selectedLocale"))
        defaults.set(selectedModule, forKey: AppBrand.defaultsKey("selectedModule"))
        defaults.set(soundEnabled, forKey: AppBrand.defaultsKey("soundEnabled"))
        defaults.set(appearanceMode.rawValue, forKey: AppBrand.defaultsKey("appearanceMode"))
        defaults.set(surfaceMaterial.rawValue, forKey: AppBrand.defaultsKey("surfaceMaterial"))
        defaults.set(autoDimOnUnfocus, forKey: AppBrand.defaultsKey("autoDimOnUnfocus"))
        defaults.set(workspaceMode.rawValue, forKey: AppBrand.defaultsKey("workspaceMode"))
        if let encoded = try? JSONEncoder().encode(shortcuts) {
            defaults.set(encoded, forKey: AppBrand.defaultsKey("shortcuts"))
        }
    }

    func updateShortcut(_ spec: ShortcutSpec, for action: HotKeyAction) {
        shortcuts.set(spec, for: action)
        savePreferences()
        onShortcutsChanged?(shortcuts)
    }

    func resetShortcuts() {
        shortcuts.resetDefaults()
        savePreferences()
        onShortcutsChanged?(shortcuts)
    }

    func updateAppearance(_ mode: AppearanceMode) {
        appearanceMode = mode
        savePreferences()
        onAppearanceChanged?(appearanceMode, surfaceMaterial)
    }

    func updateSurfaceMaterial(_ material: SurfaceMaterial) {
        surfaceMaterial = material
        savePreferences()
        onAppearanceChanged?(appearanceMode, surfaceMaterial)
    }

    func updateAutoDim(_ enabled: Bool) {
        autoDimOnUnfocus = enabled
        savePreferences()
        updatePanelAlpha()
    }

    func setHUDHovered(_ hovered: Bool) {
        isHUDHovered = hovered
        updatePanelAlpha()
    }

    func updatePanelAlpha() {
        let target: CGFloat = (autoDimOnUnfocus && !isHUDHovered) ? 0.76 : 1.0
        onAlphaChanged?(target)
    }

    func toggleMiniMode() {
        isMiniMode.toggle()
        onMiniModeChanged?(isMiniMode)
    }

    var currentDeviceButtonLabel: String {
        if let dev = devices.first(where: { $0.serial == selectedSerial }) {
            let shortSerial = dev.serial.replacingOccurrences(of: "127.0.0.1:", with: ":")
            return shortSerial
        }
        if !selectedSerial.isEmpty {
            return selectedSerial.replacingOccurrences(of: "127.0.0.1:", with: ":")
        }
        return "未连接"
    }

    var hasValidRepo: Bool {
        EnvironmentSupport.isValidBAASRepo(at: repoRoot)
    }

    var repoShortName: String {
        guard !repoRoot.isEmpty else { return "未选择仓库" }
        return URL(fileURLWithPath: repoRoot).lastPathComponent
    }

    var allDeviceChecksOk: Bool {
        deviceHealth.connected && deviceHealth.resolutionOk && deviceHealth.pointerLocationOff
    }

    private func resolvedMCPPaths() -> (python: String, script: String) {
        let python: String
        if !pythonPath.isEmpty {
            python = EnvironmentSupport.pythonExecutablePath(pythonPath)
        } else if !resolvedPythonPath.isEmpty {
            python = resolvedPythonPath
        } else {
            python = BackendProcessManager.resolvePythonBinary(preferred: nil, repoRoot: repoRoot) ?? "python3"
        }
        let mcpScript = BackendProcessManager.resolveBackendScript()?
            .deletingLastPathComponent()
            .appendingPathComponent("mcp_server.py").path
            ?? "backend/mcp_server.py"
        return (python, mcpScript)
    }

    func copyMCPConfigSnippet() {
        let (python, mcpScript) = resolvedMCPPaths()
        let snippet = EnvironmentSupport.buildPortableMCPJSON(pythonPath: python, mcpScriptPath: mcpScript)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snippet, forType: .string)
        showBanner("已复制通用 MCP JSON（自动跟随当前仓库）", isError: false)
    }

    func copyClaudeMCPCommand() {
        let (python, mcpScript) = resolvedMCPPaths()
        let cmd = EnvironmentSupport.buildClaudeMCPCommand(pythonPath: python, mcpScriptPath: mcpScript)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        showBanner("已复制 Claude Code 注册命令", isError: false)
    }

    func copyPythonSetupCommand() {
        let cmd = EnvironmentSupport.buildPythonSetupCommand()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        showBanner("已复制环境安装命令，执行后点击重试", isError: false)
    }

    func resolveSkillFileURL() -> URL? {
        let fm = FileManager.default
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent("skills/baas-capture/SKILL.md")
            if fm.fileExists(atPath: bundled.path) { return bundled }
        }
        let cwd = fm.currentDirectoryPath
        let candidates = [
            URL(fileURLWithPath: cwd).appendingPathComponent("../skills/baas-capture/SKILL.md").standardized,
            URL(fileURLWithPath: cwd).appendingPathComponent("skills/baas-capture/SKILL.md").standardized,
            URL(fileURLWithPath: "\(NSHomeDirectory())/Projects/BAASCapture/skills/baas-capture/SKILL.md")
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    func copySkillDocument() {
        guard let url = resolveSkillFileURL(),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            showBanner("未找到 SKILL.md", isError: true)
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showBanner("已复制 Skill 文档", isError: false)
    }

    func revealSkillFolder() {
        guard let url = resolveSkillFileURL() else {
            showBanner("未找到 Skill 目录", isError: true)
            return
        }
        NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: url.deletingLastPathComponent().path)
    }

    func copyAgentWorkflowPrompt() {
        let prompt = WorkflowPromptBuilder.buildAgentPrompt(
            repoRoot: repoRoot,
            locale: selectedLocale,
            module: selectedModule,
            capturedCount: navigator.capturedCount,
            totalCount: navigator.totalCount,
            sessionDir: sessionDir,
            gitBranch: gitBranch
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        showBanner("已复制任务提示词", isError: false)
    }

    @discardableResult
    func switchRepo(to rawPath: String) async -> Bool {
        let norm = EnvironmentSupport.normalizePath(rawPath)
        guard EnvironmentSupport.isValidBAASRepo(at: norm) else {
            showBanner("无效仓库：未找到 src/images/*/x_y_range/", isError: true)
            return false
        }
        repoRoot = norm
        recentRepos = EnvironmentSupport.updateRecentRepos(recentRepos, adding: norm)
        savePreferences()

        if !backendReady {
            await start()
            return true
        }
        if let client {
            if let cfg = try? await client.updateConfig(lastRepo: norm) {
                resolvedAdbPath = cfg.resolvedAdbPath
            }
        }
        await reloadRepoAndSession()
        await syncHUDState(applyRemoteControl: false)
        showBanner("已切换仓库 \(repoShortName)", isError: false)
        return true
    }

    func handleDroppedFolderURL(_ url: URL) async {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            showBanner("请拖入 BAAS 仓库文件夹", isError: true)
            return
        }
        _ = await switchRepo(to: url.path)
    }

    func chooseRepoWithOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择 blue_archive_auto_script 仓库目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task { _ = await switchRepo(to: url.path) }
        }
    }

    func choosePythonWithOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择带 OpenCV 的 Python 可执行文件"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            pythonPath = url.path
            savePreferences()
            Task { await start() }
        }
    }

    func chooseADBWithOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择 adb 可执行文件"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            adbPath = url.path
            savePreferences()
            Task { await applyADBPath() }
        }
    }

    func applyADBPath() async {
        savePreferences()
        guard let client else { return }
        do {
            let cfg = try await client.updateConfig(adbPath: adbPath)
            resolvedAdbPath = cfg.resolvedAdbPath
            await refreshDevices(probeLocal: false)
            if devices.isEmpty {
                await refreshDevices(probeLocal: true)
            }
            showBanner("已更新 ADB：\(cfg.resolvedAdbPath)", isError: false)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func clearCurrentPlan() async {
        guard let client else { return }
        do {
            _ = try await client.clearPlan(locale: selectedLocale, module: selectedModule)
            showMCPPopover = false
            await reloadTasks()
            showBanner("已清除 MCP 编排", isError: false)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func reconnectSelectedDevice() async {
        guard !selectedSerial.isEmpty else {
            await refreshDevices(probeLocal: true)
            return
        }
        if selectedSerial.contains(":") {
            let msg = await connectCustomDevice(address: selectedSerial)
            showBanner(msg, isError: !deviceHealth.connected)
        } else {
            await refreshDevices(probeLocal: false)
        }
    }

    func checkoutGitBranch(_ branch: String, createFrom: String? = nil) async -> String? {
        guard let client else { return "后端未就绪" }
        do {
            let res = try await client.gitCheckout(repoRoot: repoRoot, branch: branch, createFrom: createFrom)
            showGitPopover = false
            await syncHUDState(applyRemoteControl: false)
            await reloadRepoAndSession()
            showBanner("已切至 \(res.branch)", isError: false)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func applyCropBox(key: String, capturedAt: String, box: [Int]) async {
        guard let client, loadedScope == scope, !isCapturing, !isEditingFrame,
              navigator.lastCapturedTask?.key == key,
              navigator.lastCapturedTask?.capture?.capturedAt == capturedAt else {
            showBanner("截图已变化或正在处理，请重新检查裁剪框", isError: true)
            return
        }
        let requested = scope
        isEditingFrame = true
        defer { isEditingFrame = false }
        do {
            let res = try await client.applyCrop(
                repoRoot: repoRoot,
                locale: selectedLocale,
                module: selectedModule,
                key: key,
                box: box,
                capturedAt: capturedAt
            )
            guard requested == scope, client === self.client else { return }
            await reloadTasks()
            showBanner("已写入 \(res.result.key) (\(res.result.size[0])×\(res.result.size[1]))", isError: false)
        } catch {
            showBanner("写入失败：\(error.localizedDescription)", isError: true)
        }
    }

    func start() async {
        backendReady = false
        loadedScope = []
        backendError = nil
        backendErrorIsMissingPython = false
        backendStatusText = "正在启动共享引擎..."
        let cachedPython = UserDefaults.standard.string(forKey: AppBrand.defaultsKey("cachedPythonPath"))
        do {
            let started = try await processManager.start(
                repoRoot: repoRoot,
                preferredPython: pythonPath.isEmpty ? nil : pythonPath,
                cachedPython: cachedPython
            )
            let newClient = BackendClient(baseURL: started.url)
            self.client = newClient
            self.resolvedPythonPath = started.pythonPath
            UserDefaults.standard.set(started.pythonPath, forKey: AppBrand.defaultsKey("cachedPythonPath"))
            self.backendReady = true
            self.backendStatusText = "就绪"

            if hasValidRepo {
                // Critical path first: load current module tasks + module list in parallel (~15ms)
                // so the checklist paints immediately without waiting on ADB or 5-server full audit.
                async let tasksLoad: Void = reloadTasks()
                async let modulesLoad: Void = loadModulesOnly()
                _ = await (tasksLoad, modulesLoad)

                // Non-blocking background sync: config, ADB discovery, 5-server audit, and Git state
                Task { await self.syncConfigAndDevices(client: newClient) }
                Task { await self.refreshAuditOnly(client: newClient) }
                Task { await self.syncHUDState(applyRemoteControl: false) }
            } else {
                // Check shared config for a lastRepo saved by another session before showing onboarding
                if let cfg = try? await newClient.updateConfig(lastRepo: nil, adbPath: adbPath) {
                    self.resolvedAdbPath = cfg.resolvedAdbPath
                    if !cfg.lastRepo.isEmpty, EnvironmentSupport.isValidBAASRepo(at: cfg.lastRepo) {
                        self.repoRoot = EnvironmentSupport.normalizePath(cfg.lastRepo)
                        self.recentRepos = EnvironmentSupport.updateRecentRepos(self.recentRepos, adding: self.repoRoot)
                        savePreferences()
                        await reloadRepoAndSession()
                        Task { await self.syncHUDState(applyRemoteControl: false) }
                    } else {
                        self.auditSummary = nil
                        self.modules = []
                        self.navigator = SessionNavigator()
                    }
                }
                Task { await self.syncDevicesOnLaunch() }
            }

            startHealthPolling()
            startHUDSyncPolling()
            Task { await self.refreshBattleState() }
        } catch {
            if let launchErr = error as? BackendLaunchError, case .pythonNotFound = launchErr {
                backendErrorIsMissingPython = true
            }
            backendError = error.localizedDescription
            backendStatusText = "引擎启动失败"
        }
    }

    private func loadModulesOnly() async {
        guard let client else { return }
        if let modResp = try? await client.listModules(repoRoot: repoRoot, locale: selectedLocale) {
            self.modules = modResp.modules
            if !modResp.modules.isEmpty && !modResp.modules.contains(where: { $0.id == selectedModule }) {
                selectedModule = modResp.modules[0].id
                savePreferences()
                await reloadTasks()
            }
        }
    }

    private func refreshAuditOnly(client: BackendClient) async {
        if let audit = try? await client.repoAudit(repoRoot: repoRoot) {
            self.auditSummary = audit
            if !audit.locales.isEmpty && !audit.locales.contains(selectedLocale) {
                selectedLocale = audit.locales[0]
                savePreferences()
                await reloadModulesAndTasks()
            }
        }
    }

    private func syncConfigAndDevices(client: BackendClient) async {
        if let cfg = try? await client.updateConfig(
            lastRepo: hasValidRepo ? repoRoot : nil,
            adbPath: adbPath
        ) {
            self.resolvedAdbPath = cfg.resolvedAdbPath
        }
        await syncDevicesOnLaunch()
    }

    private func syncDevicesOnLaunch() async {
        await refreshDevices(probeLocal: false)
        if devices.isEmpty {
            await refreshDevices(probeLocal: true)
        }
    }

    func shutdown() {
        healthTimer?.invalidate()
        healthTimer = nil
        hudSyncTimer?.invalidate()
        hudSyncTimer = nil
        battlePollTimer?.invalidate()
        battlePollTimer = nil
        processManager.stop()
    }

    private func startHUDSyncPolling() {
        hudSyncTimer?.invalidate()
        // MCP commands stay live. Only Git may be cached on periodic polls.
        hudSyncTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.syncHUDState(applyRemoteControl: true)
            }
        }
    }

    func syncHUDState(applyRemoteControl: Bool) async {
        guard let client else { return }
        if applyRemoteControl {
            guard !pollingHUD, !isCapturing, !isEditingFrame else { return }
            pollingHUD = true
        }
        defer { if applyRemoteControl { pollingHUD = false } }
        let repo = repoRoot
        guard let state = try? await client.hudState(repoRoot: repo, cachedGit: applyRemoteControl),
              repo == repoRoot, self.client === client else { return }

        if applyRemoteControl && (isCapturing || isEditingFrame) { return }
        self.gitBranch = state.git.branch
        self.gitBranches = state.git.branches ?? []
        self.gitDirtyCount = state.git.dirtyCount
        self.gitDirtyFiles = state.git.dirtyFiles

        if lastSeenControlSeq == nil {
            lastSeenControlSeq = state.seq
            lastSeenPlansMtime = state.plansMtime
            lastSeenBattlePlanMtime = state.battlePlanMtime ?? 0
            return
        }

        if applyRemoteControl, let prevSeq = lastSeenControlSeq, state.seq > prevSeq {
            let previousRevision = taskRevision
            var changedRepo = false
            if let remoteModeRaw = state.mode,
               let remoteMode = AppWorkspaceMode(rawValue: remoteModeRaw),
               remoteMode != workspaceMode {
                workspaceMode = remoteMode
                savePreferences()
            }
            if let remoteRepo = state.repo,
               !remoteRepo.isEmpty,
               EnvironmentSupport.isValidBAASRepo(at: remoteRepo) {
                let norm = EnvironmentSupport.normalizePath(remoteRepo)
                if norm != repoRoot {
                    repoRoot = norm
                    recentRepos = EnvironmentSupport.updateRecentRepos(recentRepos, adding: norm)
                    changedRepo = true
                }
            }
            var changedLocaleOrMod = false
            if let loc = state.locale, !loc.isEmpty, loc != selectedLocale {
                selectedLocale = loc
                changedLocaleOrMod = true
            }
            if let mod = state.module, !mod.isEmpty, mod != selectedModule {
                selectedModule = mod
                changedLocaleOrMod = true
            }
            if let gaps = state.gapsOnly {
                navigator.gapsOnly = gaps
            }
            savePreferences()
            if workspaceMode == .battle {
                await refreshBattleState()
            } else if changedRepo {
                await reloadRepoAndSession()
            } else if changedLocaleOrMod {
                await reloadModulesAndTasks()
            } else if hasValidRepo {
                await reloadTasks()
            }
            if workspaceMode == .template {
                guard taskRevision != previousRevision, loadedScope == scope else { return }
            }
            lastSeenControlSeq = state.seq
            lastSeenPlansMtime = state.plansMtime
            lastSeenBattlePlanMtime = state.battlePlanMtime ?? lastSeenBattlePlanMtime
            if let targetKey = state.activeKey, !targetKey.isEmpty {
                navigator.select(key: targetKey)
            }
            if let note = state.note, !note.isEmpty {
                showBanner(note, isError: false)
            }
            return
        }

        if let bm = state.battlePlanMtime, bm != lastSeenBattlePlanMtime {
            lastSeenBattlePlanMtime = bm
            await refreshBattleState()
            if workspaceMode == .battle {
                showBanner("已同步战斗录屏清单", isError: false)
            }
        } else if applyRemoteControl && workspaceMode == .battle && battlePollTimer == nil {
            await refreshBattleState()
        }

        if state.plansMtime != lastSeenPlansMtime && hasValidRepo {
            let previousRevision = taskRevision
            await reloadTasks()
            guard taskRevision != previousRevision else { return }
            lastSeenPlansMtime = state.plansMtime
            showBanner("已同步 MCP 清单", isError: false)
        }
    }

    private func startHealthPolling() {
        healthTimer?.invalidate()
        // Lightweight 15s idle poll (single-shell wm size + pointer_location, zero dumpsys wakeups)
        healthTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Re-probe when a saved emulator was started after BAAS Capture.
                // A connected device keeps the cheap health-only path.
                if self.deviceHealth.connected {
                    await self.refreshDeviceHealth()
                } else if Date().timeIntervalSince(self.lastAutoDeviceProbe) >= 30 {
                    self.lastAutoDeviceProbe = Date()
                    await self.refreshDevices(probeLocal: true)
                }
            }
        }
    }

    func refreshDevices(probeLocal: Bool) async {
        guard let client else { return }
        if probeLocal { lastAutoDeviceProbe = Date() }
        isScanningDevices = true
        defer { isScanningDevices = false }
        do {
            let resp = try await client.listDevices(probeLocal: probeLocal)
            self.adbAvailable = resp.adbAvailable
            self.resolvedAdbPath = resp.adbPath
            self.devices = resp.devices
            if selectedSerial.isEmpty || !resp.devices.contains(where: { $0.serial == selectedSerial }) {
                if let ready = resp.devices.first(where: \.isReady) {
                    selectedSerial = ready.serial
                    savePreferences()
                }
            }
            await refreshDeviceHealth()
            if deviceHealth.connected && !deviceHealth.pointerLocationOff {
                // Pointer coordinates obscure the captured frame. The app already
                // exposes this repair explicitly, so apply it once automatically.
                await fixPointerLocation()
            }
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func connectCustomDevice(address: String) async -> String {
        guard let client else { return "后端未就绪" }
        do {
            let res = try await client.connectDevice(address: address)
            if res.ok {
                selectedSerial = address.trimmingCharacters(in: .whitespacesAndNewlines)
                savePreferences()
                await refreshDevices(probeLocal: false)
            }
            return res.message ?? (res.ok ? "连接成功" : "连接失败")
        } catch {
            return error.localizedDescription
        }
    }

    func selectDevice(_ serial: String) async {
        selectedSerial = serial
        savePreferences()
        await refreshDeviceHealth()
    }

    func refreshDeviceHealth() async {
        guard let client else { return }
        guard !selectedSerial.isEmpty else {
            deviceHealth = .disconnected
            return
        }
        do {
            deviceHealth = try await client.deviceHealth(serial: selectedSerial)
        } catch {
            deviceHealth = .disconnected
        }
    }

    func fixPointerLocation() async {
        guard let client, !selectedSerial.isEmpty else { return }
        do {
            let res = try await client.fixPointerLocation(serial: selectedSerial)
            showBanner(res.ok ? "已关闭 pointer_location 指针显示" : (res.message ?? "关闭失败"), isError: !res.ok)
            await refreshDeviceHealth()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func reloadRepoAndSession() async {
        guard let client else { return }
        do {
            let audit = try await client.repoAudit(repoRoot: repoRoot)
            self.auditSummary = audit
            if !audit.locales.isEmpty && !audit.locales.contains(selectedLocale) {
                selectedLocale = audit.locales[0]
            }
            await reloadModulesAndTasks()
        } catch {
            showBanner("读取 BAAS 仓库失败：\(error.localizedDescription)", isError: true)
        }
    }

    func switchLocale(_ locale: String) async {
        selectedLocale = locale
        savePreferences()
        await reloadModulesAndTasks()
    }

    func switchModule(_ module: String) async {
        selectedModule = module
        savePreferences()
        await reloadTasks()
    }

    func jumpToHotspot(_ hotspot: AuditHotspot) async {
        selectedLocale = hotspot.locale
        selectedModule = hotspot.module
        savePreferences()
        showAuditSheet = false
        await reloadModulesAndTasks()
    }

    private func reloadModulesAndTasks() async {
        guard let client else { return }
        do {
            let modResp = try await client.listModules(repoRoot: repoRoot, locale: selectedLocale)
            self.modules = modResp.modules
            if !modResp.modules.isEmpty && !modResp.modules.contains(where: { $0.id == selectedModule }) {
                selectedModule = modResp.modules[0].id
            }
            await reloadTasks()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func reloadTasks() async {
        guard let client else { return }
        let requested = scope
        requestID += 1
        let revision = requestID
        do {
            let resp = try await client.sessionTasks(
                repoRoot: repoRoot,
                locale: selectedLocale,
                module: selectedModule
            )
            guard requested == scope, self.client === client else { return }
            // A response started before a capture/clear may describe the previous frame.
            guard revision == requestID else { return }
            if loadedScope != requested, showLoupe { closeLoupe() }
            loadedScope = requested
            self.sessionDir = resp.sessionDir
            self.moduleDisplayName = resp.displayName
            self.modulePriority = resp.priority
            self.planSource = resp.planSource
            let keepGapsOnly = navigator.gapsOnly
            self.navigator = SessionNavigator(
                tasks: resp.tasks,
                gapsOnly: keepGapsOnly,
                activeKey: nil,
                lastCapturedKey: resp.lastCapturedKey
            )
            taskRevision += 1
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Hotkey Actions

    func handleHotKey(_ action: HotKeyAction) {
        if workspaceMode == .battle {
            switch action {
            case .capture:
                Task { await toggleBattleRecording() }
            case .retakeLast:
                if battleLive.recording {
                    Task { await markBattleFrame() }
                } else {
                    showBanner("录屏中按此键可标记难例帧；删掉重录请点卡片按钮", isError: false)
                }
            case .skipNext:
                if !battleLive.recording && !battleAutoRun.running {
                    Task { await selectAdjacentBattleItem(delta: 1) }
                }
            case .previousItem:
                if !battleLive.recording && !battleAutoRun.running {
                    Task { await selectAdjacentBattleItem(delta: -1) }
                }
            case .toggleLoupe:
                if !battleLive.recording && !battleAssemble.running && !battleAutoRun.running {
                    Task { await assembleActiveBattleTeam() }
                }
            case .toggleHUD:
                onToggleHUDVisibility?()
            }
            return
        }

        switch action {
        case .capture:
            Task { await captureCurrent() }
        case .retakeLast:
            Task { await retakeLast() }
        case .skipNext:
            skipCurrent()
        case .previousItem:
            movePrevious()
        case .toggleLoupe:
            toggleLoupe()
        case .toggleHUD:
            onToggleHUDVisibility?()
        }
    }

    // MARK: - Battle MCAP Recorder Mode

    var battleLive: BattleLiveStatus {
        battleState?.live ?? .idle
    }

    var battleAssemble: BattleAssembleStatus {
        battleState?.assemble ?? .idle
    }

    var battleAutoRun: BattleAutoRunStatus {
        battleState?.autorun ?? .idle
    }

    var autoFormationReady: Bool {
        battleState?.autoFormationReady ?? false
    }

    var battleAutoSkillCasts: Bool {
        battleState?.autoSkillCasts ?? false
    }

    var battlePendingCount: Int {
        battleState?.items.filter { !$0.recorded }.count ?? 0
    }

    var canAssembleActiveBattle: Bool {
        autoFormationReady
            && !battleLive.recording
            && !battleAssemble.running
            && !battleAutoRun.running
            && !(activeBattleItem?.formation.isEmpty ?? true)
    }

    var canStartBattleAutoRun: Bool {
        (battleState?.recorderPythonReady ?? false)
            && !battleLive.recording
            && !battleAssemble.running
            && !battleAutoRun.running
            && battlePendingCount > 0
    }

    var activeBattleItem: BattleQueueItem? {
        guard let items = battleState?.items, !items.isEmpty else { return nil }
        if let activeId = battleState?.activeItemId,
           let match = items.first(where: { $0.id == activeId }) {
            return match
        }
        return items.first
    }

    var activeBattleIndex: Int? {
        guard let items = battleState?.items, let active = activeBattleItem,
              let idx = items.firstIndex(where: { $0.id == active.id }) else { return nil }
        return idx + 1
    }

    var battleRecordedCount: Int {
        battleState?.items.filter(\.recorded).count ?? 0
    }

    var battleTotalCount: Int {
        battleState?.items.count ?? 0
    }

    var effectiveBattleFPS: Double {
        battleFPSOverride ?? activeBattleItem?.fps ?? 30.0
    }

    var effectiveBattleDuration: Double {
        battleDurationOverride ?? activeBattleItem?.duration ?? 50.0
    }

    var battleDatasetShortName: String {
        guard let root = battleState?.datasetRoot, !root.isEmpty else { return "未设置目录" }
        return URL(fileURLWithPath: root).lastPathComponent
    }

    func switchWorkspaceMode(_ mode: AppWorkspaceMode) {
        guard !battleLive.recording && !battleAutoRun.running else {
            showBanner("请先停止当前录屏或自动连录再切换模式", isError: true)
            return
        }
        workspaceMode = mode
        savePreferences()
        if mode == .battle {
            Task { await refreshBattleState() }
        }
    }

    func refreshBattleState() async {
        guard let client else { return }
        do {
            let st = try await client.battleState(repoRoot: repoRoot)
            let previouslyRecording = wasBattleRecording
            let previouslyAssembling = wasBattleAssembling
            let previouslyAutoRunning = wasBattleAutoRunning
            let nowAssembling = st.assemble?.running ?? false
            let nowAutoRunning = st.autorun?.running ?? false
            self.battleState = st
            self.wasBattleRecording = st.live.recording
            self.wasBattleAssembling = nowAssembling
            self.wasBattleAutoRunning = nowAutoRunning

            if st.live.recording || nowAssembling || nowAutoRunning {
                ensureBattlePollTimer()
            } else {
                stopBattlePollTimer()
            }

            if previouslyRecording && !st.live.recording && !nowAutoRunning {
                if let err = st.live.error, !err.isEmpty {
                    if soundEnabled { SoundFeedback.playWarning() }
                    showBanner("录屏异常：\(err)", isError: true)
                } else if let last = st.lastResult {
                    if soundEnabled { SoundFeedback.playShutter() }
                    captureResult = last.isHealthy ? .saved : .warning
                    captureFlashToken += 1
                    let warnSuffix = last.isHealthy ? "" : "（有掉帧/重复偏高，建议检查）"
                    showBanner(
                        "已保存 \(last.ticks) 帧 · \(String(format: "%.1f", last.actualFps)) fps · 丢 \(last.droppedSlots)\(warnSuffix)",
                        isError: false
                    )
                }
            }

            if previouslyAssembling && !nowAssembling, let asm = st.assemble {
                if let err = asm.error, !err.isEmpty {
                    if soundEnabled { SoundFeedback.playWarning() }
                    showBanner("自动编队失败：\(err)", isError: true)
                } else if let msg = asm.message, !msg.isEmpty {
                    if soundEnabled { SoundFeedback.playStep() }
                    captureResult = .saved
                    captureFlashToken += 1
                    showBanner(msg, isError: false)
                }
            }

            if previouslyAutoRunning && !nowAutoRunning, let ar = st.autorun {
                if let err = ar.error, !err.isEmpty {
                    if soundEnabled { SoundFeedback.playWarning() }
                    showBanner("自动连录中止：\(err)", isError: true)
                } else if let msg = ar.message, !msg.isEmpty {
                    if soundEnabled { SoundFeedback.playShutter() }
                    captureResult = .saved
                    captureFlashToken += 1
                    showBanner(msg, isError: false)
                }
            }
        } catch {
            if workspaceMode == .battle {
                showBanner("读取录屏状态失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func ensureBattlePollTimer() {
        guard battlePollTimer == nil else { return }
        battlePollTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshBattleState()
            }
        }
    }

    private func stopBattlePollTimer() {
        battlePollTimer?.invalidate()
        battlePollTimer = nil
    }

    func toggleBattleRecording() async {
        if battleLive.recording {
            await stopBattleRecording()
        } else {
            await startBattleRecording()
        }
    }

    func startBattleRecording() async {
        guard let client, !isStartingBattle, !battleLive.recording else { return }
        guard !selectedSerial.isEmpty, deviceHealth.connected else {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("未连接 ADB 设备", isError: true)
            showDevicePopover = true
            return
        }
        guard deviceHealth.resolutionOk else {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("分辨率非 1280×720（当前 \(deviceHealth.width)×\(deviceHealth.height)）", isError: true)
            return
        }

        isStartingBattle = true
        defer { isStartingBattle = false }
        if soundEnabled { SoundFeedback.playShutter() }

        do {
            let st = try await client.battleStart(
                repoRoot: repoRoot,
                serial: selectedSerial,
                itemId: activeBattleItem?.id,
                fps: effectiveBattleFPS,
                duration: effectiveBattleDuration,
                autoSkillCasts: battleAutoSkillCasts
            )
            self.battleState = st
            self.wasBattleRecording = st.live.recording
            statusBanner = nil
            statusBannerIsError = false
            ensureBattlePollTimer()
        } catch {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("启动录屏失败：\(error.localizedDescription)", isError: true)
        }
    }

    func stopBattleRecording() async {
        guard let client, battleLive.recording else { return }
        do {
            _ = try await client.battleStop()
            showBanner("正在停止并封装无损 MCAP…", isError: false)
            ensureBattlePollTimer()
        } catch {
            showBanner("停止失败：\(error.localizedDescription)", isError: true)
        }
    }

    func markBattleFrame() async {
        guard let client, battleLive.recording else { return }
        do {
            let res = try await client.battleMark()
            if res.ok {
                if soundEnabled { SoundFeedback.playStep() }
                showBanner("已标记当前帧为难例", isError: false)
            }
        } catch {
            showBanner("标记失败：\(error.localizedDescription)", isError: true)
        }
    }

    func assembleActiveBattleTeam() async {
        guard let client, !battleLive.recording, !battleAssemble.running else { return }
        guard let item = activeBattleItem, !item.formation.isEmpty else {
            showBanner("当前局未填写阵容，无法自动编队", isError: true)
            return
        }
        guard !selectedSerial.isEmpty, deviceHealth.connected else {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("未连接 ADB 设备", isError: true)
            showDevicePopover = true
            return
        }
        guard deviceHealth.resolutionOk else {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("分辨率非 1280×720（当前 \(deviceHealth.width)×\(deviceHealth.height)）", isError: true)
            return
        }
        do {
            let st = try await client.battleAssemble(
                repoRoot: repoRoot,
                serial: selectedSerial,
                itemId: item.id
            )
            self.battleState = st
            self.wasBattleAssembling = st.assemble?.running ?? false
            statusBanner = nil
            statusBannerIsError = false
            ensureBattlePollTimer()
        } catch {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("自动编队失败：\(error.localizedDescription)", isError: true)
        }
    }

    func startBattleAutoRun() async {
        guard let client, canStartBattleAutoRun else { return }
        guard !selectedSerial.isEmpty, deviceHealth.connected else {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("未连接 ADB 设备", isError: true)
            showDevicePopover = true
            return
        }
        guard deviceHealth.resolutionOk else {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("分辨率非 1280×720（当前 \(deviceHealth.width)×\(deviceHealth.height)）", isError: true)
            return
        }
        do {
            let st = try await client.battleAutoRunStart(
                repoRoot: repoRoot,
                serial: selectedSerial,
                fps: battleFPSOverride,
                duration: battleDurationOverride,
                autoSkillCasts: battleAutoSkillCasts
            )
            self.battleState = st
            self.wasBattleAutoRunning = st.autorun?.running ?? false
            statusBanner = nil
            statusBannerIsError = false
            ensureBattlePollTimer()
        } catch {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("启动自动连录失败：\(error.localizedDescription)", isError: true)
        }
    }

    func stopBattleAutoRun() async {
        guard let client, battleAutoRun.running else { return }
        do {
            _ = try await client.battleAutoRunStop()
            showBanner("正在安全中止自动连录…", isError: false)
            ensureBattlePollTimer()
        } catch {
            showBanner("中止失败：\(error.localizedDescription)", isError: true)
        }
    }

    func toggleBattleAutoSkillCasts() async {
        guard let client, !battleLive.recording, !battleAutoRun.running else { return }
        let next = !battleAutoSkillCasts
        do {
            self.battleState = try await client.battleUpdatePlan(repoRoot: repoRoot, autoSkillCasts: next)
            if soundEnabled { SoundFeedback.playStep() }
            showBanner(
                next ? "已开启「技能暗屏」：录中将自动暂关 AUTO 放 2–3 次 EX" : "已关闭「技能暗屏」（保持纯 AUTO）",
                isError: false
            )
        } catch {
            showBanner("切换失败：\(error.localizedDescription)", isError: true)
        }
    }

    func selectBattleItem(_ itemId: String) async {
        guard let client, !battleLive.recording, !battleAutoRun.running else { return }
        battleFPSOverride = nil
        battleDurationOverride = nil
        do {
            self.battleState = try await client.battleSelect(repoRoot: repoRoot, itemId: itemId)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func selectAdjacentBattleItem(delta: Int) async {
        guard let items = battleState?.items, !items.isEmpty else { return }
        let curIdx = items.firstIndex(where: { $0.id == activeBattleItem?.id }) ?? 0
        let nextIdx = (curIdx + delta + items.count) % items.count
        await selectBattleItem(items[nextIdx].id)
        if soundEnabled { SoundFeedback.playStep() }
    }

    func deleteBattleRecording(sampleId: String, itemId: String?) async {
        guard let client, !battleLive.recording, !battleAutoRun.running else { return }
        do {
            self.battleState = try await client.battleDelete(repoRoot: repoRoot, sampleId: sampleId, itemId: itemId)
            if soundEnabled { SoundFeedback.playStep() }
            showBanner("已删除 \(sampleId)，可直接重录", isError: false)
        } catch {
            showBanner("删除失败：\(error.localizedDescription)", isError: true)
        }
    }

    func addCustomBattleItem(
        title: String,
        boss: String,
        formationDisplay: String,
        formationEn: String,
        borrow: String = "",
        fps: Double,
        duration: Double,
        note: String
    ) async {
        guard let client else { return }
        var payload: [String: Any] = [
            "title": title,
            "boss": boss,
            "battleType": "normal",
            "formation": formationEn,
            "formationDisplay": formationDisplay,
            "fps": fps,
            "duration": duration,
            "tags": ["ta_mock", "global_focus", "pure_combat"],
            "note": note
        ]
        let cleanBorrow = borrow.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBorrow.isEmpty {
            payload["borrow"] = cleanBorrow
        }
        do {
            self.battleState = try await client.battleUpdatePlan(repoRoot: repoRoot, upsertItem: payload)
            battleFPSOverride = nil
            battleDurationOverride = nil
            showBanner("已添加 \(title)", isError: false)
        } catch {
            showBanner("添加失败：\(error.localizedDescription)", isError: true)
        }
    }

    func chooseBattleDatasetFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择战斗 MCAP 输出目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                guard let client else { return }
                do {
                    self.battleState = try await client.battleUpdatePlan(repoRoot: repoRoot, datasetRoot: url.path)
                    showBanner("已切换输出目录 \(url.lastPathComponent)", isError: false)
                } catch {
                    showBanner(error.localizedDescription, isError: true)
                }
            }
        }
    }

    func revealBattleDatasetInFinder() {
        guard let root = battleState?.datasetRoot, !root.isEmpty else { return }
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: root)
    }

    func captureCurrent() async {
        guard let client else { return }
        guard !isCapturing, !isEditingFrame else { return }
        guard loadedScope == scope else {
            showBanner("当前清单未就绪，请刷新后再拍", isError: true)
            return
        }
        let requested = scope
        guard let task = navigator.activeTask else {
            showBanner("无待拍项", isError: false)
            return
        }
        guard !selectedSerial.isEmpty, deviceHealth.connected else {
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("未连接 ADB 设备", isError: true)
            showDevicePopover = true
            return
        }

        let started = ContinuousClock.now
        isCapturing = true
        if soundEnabled { SoundFeedback.playShutter() }
        defer { isCapturing = false }

        do {
            let resp = try await client.capture(
                serial: selectedSerial,
                repoRoot: repoRoot,
                locale: selectedLocale,
                module: selectedModule,
                key: task.key
            )
            guard requested == scope, loadedScope == requested, self.client === client else { return }
            let cap = resp.capture
            let elapsed = started.duration(to: .now)
            lastTiming = (cap.capturedAt, Int(elapsed / .milliseconds(1)))
            requestID += 1
            navigator.recordCapture(cap)
            let shouldAutoVerify = navigator.isAllCaptured
            captureResult = cap.quality.isError ? .failed : (cap.quality.isWarning ? .warning : .saved)
            captureFlashToken += 1

            if cap.quality.isError || cap.quality.isWarning {
                if soundEnabled { SoundFeedback.playWarning() }
                if let first = cap.quality.warnings.first {
                    showBanner(first.message, isError: cap.quality.isError)
                }
            } else {
                statusBanner = nil
                statusBannerIsError = false
            }

            if shouldAutoVerify {
                showBanner("已完成全部任务，正在自动校验", isError: false)
                Task { @MainActor [weak self] in
                    await Task.yield()
                    await self?.runVerify()
                }
            }
        } catch {
            guard requested == scope, self.client === client else { return }
            captureResult = .failed
            captureFlashToken += 1
            if soundEnabled { SoundFeedback.playWarning() }
            showBanner("拍摄失败：\(error.localizedDescription)", isError: true)
        }
    }

    func retakeLast() async {
        guard let key = navigator.lastCapturedTask?.key else {
            showBanner("无可撤回项", isError: false)
            return
        }
        await clearCapture(key: key, retaking: true)
    }

    func clearCapture(key: String, retaking: Bool = false) async {
        guard let client, !isCapturing, !isEditingFrame, loadedScope == scope else { return }
        let requested = scope
        guard let capturedAt = navigator.tasks.first(where: { $0.key == key })?.capture?.capturedAt else { return }
        isEditingFrame = true
        defer { isEditingFrame = false }
        do {
            _ = try await client.clearCapture(locale: selectedLocale, module: selectedModule, key: key, capturedAt: capturedAt)
            guard requested == scope, self.client === client else { return }
            requestID += 1
            navigator.clearCapture(key: key)
            if retaking {
                if soundEnabled { SoundFeedback.playStep() }
                showBanner("已撤回 \(key)", isError: false)
            }
        } catch {
            showBanner("撤回失败：\(error.localizedDescription)", isError: true)
        }
    }

    func skipCurrent() {
        navigator.skipCurrent()
        if soundEnabled { SoundFeedback.playStep() }
    }

    func movePrevious() {
        navigator.movePrevious()
        if soundEnabled { SoundFeedback.playStep() }
    }

    func toggleLoupe() {
        if showLoupe {
            closeLoupe()
        } else {
            openLoupe(for: nil)
        }
    }

    func openLoupe(for key: String? = nil) {
        if let key, let match = navigator.tasks.first(where: { $0.key == key && $0.isCaptured }) {
            navigator.lastCapturedKey = match.key
        }
        guard navigator.lastCapturedTask != nil else { return }
        showLoupe = true
        onToggleLoupeWindow?(true)
    }

    func closeLoupe() {
        showLoupe = false
        onToggleLoupeWindow?(false)
    }

    func runVerify() async {
        guard let client, !isVerifying else { return }
        isVerifying = true
        defer { isVerifying = false }
        do {
            verifyReport = try await client.verifyModule(
                repoRoot: repoRoot,
                locale: selectedLocale,
                module: selectedModule
            )
            showVerifySheet = true
        } catch {
            showBanner("校验失败：\(error.localizedDescription)", isError: true)
        }
    }

    func copySessionPath() {
        guard !sessionDir.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(sessionDir, forType: .string)
        showBanner("已复制目录", isError: false)
    }

    func revealSessionInFinder() {
        guard !sessionDir.isEmpty else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: sessionDir)
    }

    func copyDiagnosticSummary() {
        let raw = """
        App: \(AppBrand.displayName) \(AppBrand.versionDisplay) (\(AppBrand.bundleIdentifier))
        BackendReady: \(backendReady)
        Repo: \(repoRoot)
        Locale/Module: \(selectedLocale) / \(selectedModule)
        DeviceConnected: \(deviceHealth.connected) (\(deviceHealth.width)x\(deviceHealth.height), ptrOff=\(deviceHealth.pointerLocationOff))
        Progress: \(navigator.capturedCount)/\(navigator.totalCount)
        """
        let redacted = DiagnosticRedactor.redact(raw)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(redacted, forType: .string)
        showBanner("已复制诊断信息", isError: false)
    }

    func showBanner(_ message: String, isError: Bool) {
        statusBanner = message
        statusBannerIsError = isError
    }
}
