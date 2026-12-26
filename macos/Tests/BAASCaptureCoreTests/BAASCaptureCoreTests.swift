import Foundation
import XCTest
@testable import BAASCaptureCore

final class BAASCaptureCoreTests: XCTestCase {
    private func sampleTask(_ index: Int, _ key: String, hasGap: Bool = true) -> CaptureTaskItem {
        CaptureTaskItem(
            index: index,
            key: key,
            order: index,
            group: "A",
            cost: .free,
            title: key,
            instruction: "go to \(key)",
            caution: "",
            box: [10, 10, 110, 40],
            audit: TemplateAuditInfo(
                exists: !hasGap,
                path: "/tmp/\(key).png",
                actualPath: nil,
                expectedSize: [100, 30],
                actualSize: [0, 0],
                channels: 0,
                issues: hasGap ? ["missing"] : []
            ),
            reference: nil,
            capture: nil
        )
    }

    private func sampleCapture(_ key: String) -> CaptureRecord {
        CaptureRecord(
            key: key,
            capturedAt: "2026-12-18T00:00:00Z",
            rawPath: "/tmp/raw/\(key).png",
            focusPath: "/tmp/preview/\(key)_focus.png",
            thumbPath: "/tmp/preview/\(key)_thumb.png",
            loupePath: "/tmp/preview/\(key)_loupe.png",
            width: 1280,
            height: 720,
            channels: 3,
            quality: QualityReport(
                status: "ok",
                roiMeanLuma: 180.0,
                roiContrast: 42.0,
                duplicateScore: 0.1,
                warnings: []
            )
        )
    }

    private func failedCapture(_ key: String) -> CaptureRecord {
        CaptureRecord(
            key: key,
            capturedAt: "2026-12-18T00:00:00Z",
            rawPath: "/tmp/raw/\(key).png",
            focusPath: "/tmp/preview/\(key)_focus.png",
            thumbPath: "/tmp/preview/\(key)_thumb.png",
            loupePath: "/tmp/preview/\(key)_loupe.png",
            width: 1280,
            height: 720,
            channels: 3,
            quality: QualityReport(
                status: "error",
                roiMeanLuma: 0,
                roiContrast: 0,
                duplicateScore: 0,
                warnings: []
            )
        )
    }

    func testNavigatorAutoAdvanceSkipAndRetake() {
        var nav = SessionNavigator(tasks: [
            sampleTask(1, "menu"),
            sampleTask(2, "info"),
            sampleTask(3, "room")
        ])
        XCTAssertEqual(nav.activeKey, "menu")
        XCTAssertEqual(nav.capturedCount, 0)

        // Capturing #1 auto-advances to #2 while pinning #1 in review strip
        nav.recordCapture(sampleCapture("menu"))
        XCTAssertEqual(nav.activeKey, "info")
        XCTAssertEqual(nav.lastCapturedKey, "menu")
        XCTAssertEqual(nav.capturedCount, 1)

        // Skipping #2 moves to #3
        nav.skipCurrent()
        XCTAssertEqual(nav.activeKey, "room")
        XCTAssertTrue(nav.skippedKeys.contains("info"))

        // Capturing #3 wraps back to skipped uncaptured #2
        nav.recordCapture(sampleCapture("room"))
        XCTAssertEqual(nav.activeKey, "info")
        XCTAssertEqual(nav.capturedCount, 2)

        // Retake last clears #3 and focuses #3 immediately
        let retaking = nav.prepareRetakeLast()
        XCTAssertEqual(retaking, "room")
        XCTAssertEqual(nav.activeKey, "room")
        XCTAssertEqual(nav.capturedCount, 1)
    }

    func testRepeatedRetakeKeepsOtherFramesAndRevealsNonGap() {
        var nav = SessionNavigator(tasks: [sampleTask(1, "a", hasGap: false), sampleTask(2, "b")])
        nav.recordCapture(sampleCapture("b"))
        nav.recordCapture(sampleCapture("a"))
        nav.gapsOnly = true
        XCTAssertEqual(nav.prepareRetakeLast(), "a")
        XCTAssertNil(nav.prepareRetakeLast())
        XCTAssertEqual(nav.activeTask?.key, "a")
        XCTAssertTrue(nav.tasks[1].isCaptured)
    }

    func testDelayedCapturePreservesNewSelection() {
        var nav = SessionNavigator(tasks: [sampleTask(1, "a"), sampleTask(2, "b"), sampleTask(3, "c")])
        nav.select(key: "c")
        nav.recordCapture(sampleCapture("a"))
        XCTAssertEqual(nav.activeKey, "c")
        XCTAssertEqual(nav.lastCapturedTask?.key, "a")
        XCTAssertEqual(nav.capturedCount, 1)
    }

    func testQualityErrorKeepsTaskFocusedForRetake() {
        var nav = SessionNavigator(tasks: [sampleTask(1, "a"), sampleTask(2, "b")])
        nav.recordCapture(failedCapture("a"))
        XCTAssertEqual(nav.activeKey, "a")
        XCTAssertEqual(nav.lastCapturedKey, "a")
        XCTAssertEqual(nav.capturedCount, 1)
        XCTAssertFalse(nav.isAllCaptured)
    }

    func testShortcutDefaultsAndConflictDetection() {
        let map = ShortcutMap()
        XCTAssertEqual(map.spec(for: .capture).displayString, "⌥⇧S")
        XCTAssertEqual(map.spec(for: .retakeLast).displayString, "⌥⇧R")
        XCTAssertEqual(map.spec(for: .skipNext).displayString, "⌥⇧N")
        XCTAssertEqual(map.spec(for: .previousItem).displayString, "⌥⇧P")
        XCTAssertEqual(map.spec(for: .toggleLoupe).displayString, "⌥⇧V")
        XCTAssertEqual(map.spec(for: .toggleHUD).displayString, "⌥⇧H")

        let conflict = map.conflict(for: map.spec(for: .retakeLast), excluding: .capture)
        XCTAssertEqual(conflict, .retakeLast)
        XCTAssertNil(map.conflict(for: map.spec(for: .capture), excluding: .capture))

        XCTAssertNil(map.conflictBannerMessage(for: []))
        XCTAssertEqual(
            map.conflictBannerMessage(for: [.capture, .toggleHUD]),
            "部分热键被占用：拍摄(⌥⇧S)、显隐(⌥⇧H)"
        )
    }

    func testDiagnosticRedactorStripsUserPathsAndTokens() {
        let raw = "repo=/Users/example/Projects/BAASCapture token=abc123 Bearer xyz.456"
        let clean = DiagnosticRedactor.redact(raw)
        XCTAssertFalse(clean.contains("/Users/example"))
        XCTAssertFalse(clean.contains("abc123"))
        XCTAssertFalse(clean.contains("xyz.456"))
        XCTAssertTrue(clean.contains("/Users/<redacted>"))
    }

    func testCanonicalBundleIdentifier() {
        XCTAssertEqual(AppBrand.bundleIdentifier, "io.github.miohalationm.baascapture")
    }

    func testAppearanceAndSurfaceEnums() {
        XCTAssertEqual(AppearanceMode.allCases.map(\.rawValue), ["system", "light", "dark"])
        XCTAssertEqual(SurfaceMaterial.allCases.map(\.rawValue), ["solid", "vibrancy"])
        XCTAssertNil(CostTier.free.badgeTitle)
        XCTAssertEqual(CostTier.cancel.badgeTitle, "拍完点取消")
        XCTAssertEqual(CostTier.daily.badgeTitle, "需消耗票券")
    }

    func testModuleGapSummaryNeverShowsZeroMissing() {
        let mismatchOnly = ModuleSummary(
            id: "create", displayName: "create", priority: "", prefix: "create",
            imageRelPath: "create", total: 17, missing: 0, mismatched: 17, underscore: 0, gapCount: 17
        )
        XCTAssertEqual(mismatchOnly.gapSummary, "偏 17")

        let underscoreOnly = ModuleSummary(
            id: "total_assault", displayName: "total_assault", priority: "P0", prefix: "total_assault",
            imageRelPath: "total_assault", total: 13, missing: 0, mismatched: 0, underscore: 1, gapCount: 1
        )
        XCTAssertEqual(underscoreOnly.gapSummary, "命名 1")

        let clean = ModuleSummary(
            id: "shop", displayName: "shop", priority: "", prefix: "shop",
            imageRelPath: "shop", total: 10, missing: 0, mismatched: 0, underscore: 0, gapCount: 0
        )
        XCTAssertEqual(clean.gapSummary, "")
    }

    func testWorkflowPromptIncludesTargetAndMCPTools() {
        let prompt = WorkflowPromptBuilder.buildAgentPrompt(
            repoRoot: "/tmp/work/blue_archive_auto_script",
            locale: "Global_ko-kr",
            module: "total_assault",
            capturedCount: 8,
            totalCount: 13,
            sessionDir: "/tmp/sessions/Global_ko-kr__total_assault",
            gitBranch: "feat/global-total-assault-templates"
        )
        XCTAssertTrue(prompt.contains("Global_ko-kr"))
        XCTAssertTrue(prompt.contains("/tmp/work/blue_archive_auto_script"))
        XCTAssertTrue(prompt.contains("baas_render_contact_sheet"))
        XCTAssertTrue(prompt.contains("baas_apply_and_verify"))
        XCTAssertTrue(prompt.contains("8/13"))
    }

    func testPortableMCPConfigHasNoHardcodedRepoAndIsValidJSON() throws {
        let jsonStr = EnvironmentSupport.buildPortableMCPJSON(
            pythonPath: "/opt/venv/bin/python",
            mcpScriptPath: "/Applications/BAAS Capture.app/Contents/Resources/backend/mcp_server.py"
        )
        XCTAssertFalse(jsonStr.contains("--repo"))
        let data = try XCTUnwrap(jsonStr.data(using: .utf8))
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let servers = try XCTUnwrap(parsed["mcpServers"] as? [String: Any])
        let entry = try XCTUnwrap(servers["baas-capture"] as? [String: Any])
        XCTAssertEqual(entry["command"] as? String, "/opt/venv/bin/python")
        XCTAssertEqual(entry["args"] as? [String], ["/Applications/BAAS Capture.app/Contents/Resources/backend/mcp_server.py"])

        let cli = EnvironmentSupport.buildClaudeMCPCommand(
            pythonPath: "/opt/venv/bin/python",
            mcpScriptPath: "/Applications/BAAS Capture.app/Contents/Resources/backend/mcp_server.py"
        )
        XCTAssertTrue(cli.contains("claude mcp add baas-capture --"))
        XCTAssertFalse(cli.contains("--repo"))

        let pyCmd = EnvironmentSupport.buildPythonSetupCommand()
        XCTAssertTrue(pyCmd.contains("opencv-python-headless"))
        XCTAssertTrue(pyCmd.contains("BAASCapture/.venv"))
    }

    func testPythonPathPreservesVirtualEnvironmentSymlink() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bin = root.appendingPathComponent(".venv/bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let interpreter = bin.appendingPathComponent("python")
        try fm.createSymbolicLink(atPath: interpreter.path, withDestinationPath: "/usr/bin/true")
        let userPath = root.path + "/.venv/../.venv/bin/python"
        XCTAssertEqual(EnvironmentSupport.pythonExecutablePath(userPath), interpreter.path)
    }

    func testRecentReposDedupAndValidRepoDiscovery() throws {
        let updated = EnvironmentSupport.updateRecentRepos(
            ["/tmp/b", "/tmp/a", "/tmp/c"],
            adding: "/tmp/a",
            limit: 3
        )
        XCTAssertEqual(updated, ["/tmp/a", "/tmp/b", "/tmp/c"])

        let capped = EnvironmentSupport.updateRecentRepos(
            ["/tmp/1", "/tmp/2", "/tmp/3"],
            adding: "/tmp/4",
            limit: 3
        )
        XCTAssertEqual(capped, ["/tmp/4", "/tmp/1", "/tmp/2"])

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fakeRepo = tmpRoot.appendingPathComponent("Projects/demo/blue_archive_auto_script")
        let xyDir = fakeRepo.appendingPathComponent("src/images/Global_zh-tw/x_y_range")
        try FileManager.default.createDirectory(at: xyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        XCTAssertTrue(EnvironmentSupport.isValidBAASRepo(at: fakeRepo.path))
        XCTAssertFalse(EnvironmentSupport.isValidBAASRepo(at: tmpRoot.path))

        let discovered = EnvironmentSupport.discoverBAASRepos(
            saved: nil,
            recent: [],
            envRepo: nil,
            homeDir: tmpRoot.path
        )
        XCTAssertEqual(discovered, [fakeRepo.standardizedFileURL.path])
    }

    func testBattleStateResponseDecodesCleanly() throws {
        let json = """
        {
          "datasetRoot": "/tmp/baas_global_capture",
          "server": "Global",
          "language": "zh-tw",
          "recorderPythonReady": true,
          "recorderPythonPath": "/tmp/venv/bin/python",
          "autoFormationReady": true,
          "autoFormationRepo": "/tmp/core-auto-formation",
          "activeItemId": "d1",
          "planUpdatedAt": "2026-12-27T00:00:00Z",
          "live": {
            "recording": false,
            "stopping": false,
            "itemId": null,
            "sampleId": null,
            "elapsedSec": 0.0,
            "durationSec": 50.0,
            "targetFps": 30.0,
            "actualFps": 0.0,
            "ticks": 0,
            "uniquePng": 0,
            "duplicateRate": 0.0,
            "droppedSlots": 0,
            "sizeMb": 0.0,
            "latP50Ms": 0.0,
            "markedCount": 0,
            "error": null
          },
          "assemble": {
            "running": true,
            "itemId": "d1",
            "stage": "正在勾选阵容…",
            "message": null,
            "error": null,
            "updatedAt": "2026-12-27T00:00:00Z"
          },
          "autorun": {
            "running": true,
            "stopping": false,
            "itemId": "d1",
            "itemTitle": "D1 · 油桶蟹 EX",
            "currentIndex": 1,
            "totalCount": 5,
            "completedCount": 0,
            "stage": "正在无损录制 30 FPS / 50s…",
            "message": null,
            "error": null,
            "updatedAt": "2026-12-27T00:00:00Z"
          },
          "lastResult": null,
          "items": [
            {
              "id": "d1",
              "title": "D1 · 油桶蟹 EX",
              "boss": "Drumbarka_Extreme_Mock",
              "battleType": "normal",
              "formation": ["Aris (Armed)", "Otogi"],
              "formationDisplay": "临战爱丽丝 · 御伽",
              "fps": 30.0,
              "duration": 50.0,
              "slotCount": 3,
              "maxCost": 10.0,
              "tags": ["ta_mock"],
              "note": "开 AUTO 后按 ⌥⇧S",
              "sampleId": "20261227_global_mumu_d1_30fps",
              "recorded": false,
              "result": null
            }
          ]
        }
        """
        let state = try JSONDecoder().decode(BattleStateResponse.self, from: Data(json.utf8))
        XCTAssertEqual(state.items.count, 1)
        XCTAssertEqual(state.items[0].id, "d1")
        XCTAssertEqual(state.activeItemId, "d1")
        XCTAssertTrue(state.recorderPythonReady)
        XCTAssertEqual(state.autoFormationReady, true)
        XCTAssertEqual(state.assemble?.running, true)
        XCTAssertEqual(state.assemble?.stage, "正在勾选阵容…")
        XCTAssertEqual(state.autorun?.running, true)
        XCTAssertEqual(state.autorun?.currentIndex, 1)
        XCTAssertEqual(state.autorun?.totalCount, 5)
    }
}
