using System.Text.Json;
using BAASCapture.Core;
using Xunit;

namespace BAASCapture.Core.Tests;

public sealed class CoreTests
{
    private static CaptureTaskItem SampleTask(int index, string key, bool hasGap = true) => new()
    {
        Index = index,
        Key = key,
        Order = index,
        Group = "A",
        Cost = CostTier.Free,
        Title = key,
        Instruction = $"go to {key}",
        Caution = "",
        Box = new List<int> { 10, 10, 110, 40 },
        Audit = new TemplateAuditInfo(
            Exists: !hasGap,
            Path: $@"C:\tmp\{key}.png",
            ActualPath: null,
            ExpectedSize: new List<int> { 100, 30 },
            ActualSize: new List<int> { 0, 0 },
            Channels: 0,
            Issues: hasGap ? new List<string> { "missing" } : new List<string>()
        ),
        Reference = null,
        Capture = null
    };

    private static CaptureRecord SampleCapture(string key) => new(
        Key: key,
        CapturedAt: "2026-12-18T00:00:00Z",
        RawPath: $@"C:\tmp\raw\{key}.png",
        FocusPath: $@"C:\tmp\preview\{key}_focus.png",
        ThumbPath: $@"C:\tmp\preview\{key}_thumb.png",
        LoupePath: $@"C:\tmp\preview\{key}_loupe.png",
        Width: 1280,
        Height: 720,
        Channels: 3,
        Quality: new QualityReport(
            Status: "ok",
            RoiMeanLuma: 180.0,
            RoiContrast: 42.0,
            DuplicateScore: 0.1,
            Warnings: new List<QualityWarning>()
        )
    );

    private static CaptureRecord FailedCapture(string key) => new(
        Key: key,
        CapturedAt: "2026-12-18T00:00:00Z",
        RawPath: $@"C:\tmp\raw\{key}.png",
        FocusPath: $@"C:\tmp\preview\{key}_focus.png",
        ThumbPath: $@"C:\tmp\preview\{key}_thumb.png",
        LoupePath: $@"C:\tmp\preview\{key}_loupe.png",
        Width: 1280,
        Height: 720,
        Channels: 3,
        Quality: new QualityReport(
            Status: "error",
            RoiMeanLuma: 0,
            RoiContrast: 0,
            DuplicateScore: 0,
            Warnings: new List<QualityWarning>()
        )
    );

    [Fact]
    public void NavigatorAutoAdvanceSkipAndRetake()
    {
        var nav = new SessionNavigator(new[]
        {
            SampleTask(1, "menu"),
            SampleTask(2, "info"),
            SampleTask(3, "room")
        });

        Assert.Equal("menu", nav.ActiveKey);
        Assert.Equal(0, nav.CapturedCount);

        // Capturing #1 auto-advances to #2 while pinning #1 in review strip
        nav.RecordCapture(SampleCapture("menu"));
        Assert.Equal("info", nav.ActiveKey);
        Assert.Equal("menu", nav.LastCapturedKey);
        Assert.Equal(1, nav.CapturedCount);

        // Skipping #2 moves to #3
        nav.SkipCurrent();
        Assert.Equal("room", nav.ActiveKey);
        Assert.Contains("info", nav.SkippedKeys);

        // Capturing #3 wraps back to skipped uncaptured #2
        nav.RecordCapture(SampleCapture("room"));
        Assert.Equal("info", nav.ActiveKey);
        Assert.Equal(2, nav.CapturedCount);

        // Retake last clears #3 and focuses #3 immediately
        var retaking = nav.PrepareRetakeLast();
        Assert.Equal("room", retaking);
        Assert.Equal("room", nav.ActiveKey);
        Assert.Equal(1, nav.CapturedCount);
    }

    [Fact]
    public void RepeatedRetakeKeepsOtherFramesAndRevealsNonGap()
    {
        var nav = new SessionNavigator(new[] { SampleTask(1, "a", hasGap: false), SampleTask(2, "b") });
        nav.RecordCapture(SampleCapture("b"));
        nav.RecordCapture(SampleCapture("a"));
        nav.GapsOnly = true;
        Assert.Equal("a", nav.PrepareRetakeLast());
        Assert.Null(nav.PrepareRetakeLast());
        Assert.Equal("a", nav.ActiveTask?.Key);
        Assert.True(nav.Tasks[1].IsCaptured);
    }

    [Fact]
    public void DelayedCapturePreservesNewSelection()
    {
        var nav = new SessionNavigator(new[] { SampleTask(1, "a"), SampleTask(2, "b"), SampleTask(3, "c") });
        nav.Select("c");
        nav.RecordCapture(SampleCapture("a"));
        Assert.Equal("c", nav.ActiveKey);
        Assert.Equal("a", nav.LastCapturedTask?.Key);
        Assert.Equal(1, nav.CapturedCount);
    }

    [Fact]
    public void QualityErrorKeepsTaskFocusedForRetake()
    {
        var nav = new SessionNavigator(new[] { SampleTask(1, "a"), SampleTask(2, "b") });
        nav.RecordCapture(FailedCapture("a"));
        Assert.Equal("a", nav.ActiveKey);
        Assert.Equal("a", nav.LastCapturedKey);
        Assert.Equal(1, nav.CapturedCount);
        Assert.False(nav.IsAllCaptured);
    }

    [Fact]
    public void ShortcutDefaultsAndConflictDetection()
    {
        var map = new ShortcutMap();
        Assert.Equal("Alt+Shift+S", map.SpecFor(HotKeyAction.Capture).DisplayString);
        Assert.Equal("Alt+Shift+R", map.SpecFor(HotKeyAction.RetakeLast).DisplayString);
        Assert.Equal("Alt+Shift+N", map.SpecFor(HotKeyAction.SkipNext).DisplayString);
        Assert.Equal("Alt+Shift+P", map.SpecFor(HotKeyAction.PreviousItem).DisplayString);
        Assert.Equal("Alt+Shift+V", map.SpecFor(HotKeyAction.ToggleLoupe).DisplayString);
        Assert.Equal("Alt+Shift+H", map.SpecFor(HotKeyAction.ToggleHud).DisplayString);

        var conflict = map.FindConflict(map.SpecFor(HotKeyAction.RetakeLast), HotKeyAction.Capture);
        Assert.Equal(HotKeyAction.RetakeLast, conflict);
        Assert.Null(map.FindConflict(map.SpecFor(HotKeyAction.Capture), HotKeyAction.Capture));
    }

    [Fact]
    public void DiagnosticRedactorStripsWindowsAndMacUserPathsAndTokens()
    {
        var raw = @"repo=C:\Users\alice\Projects\BAASCapture mac=/Users/bob/repo token=abc123 Bearer xyz.456";
        var clean = DiagnosticRedactor.Redact(raw);

        Assert.DoesNotContain(@"C:\Users\alice", clean);
        Assert.DoesNotContain("/Users/bob", clean);
        Assert.DoesNotContain("abc123", clean);
        Assert.DoesNotContain("xyz.456", clean);
        Assert.Contains(@"C:\Users\<redacted>", clean);
        Assert.Contains("/Users/<redacted>", clean);
    }

    [Fact]
    public void CanonicalBrandAndEnums()
    {
        Assert.Equal("io.github.miohalationm.baascapture", AppBrand.BundleIdentifier);
        Assert.Null(CostTier.Free.BadgeTitle());
        Assert.Equal("拍完点取消", CostTier.Cancel.BadgeTitle());
        Assert.Equal("需消耗票券", CostTier.Daily.BadgeTitle());
        Assert.Equal("云母", SurfaceMaterial.Mica.Title());
        Assert.Equal("亚克力", SurfaceMaterial.Acrylic.Title());
        Assert.Equal("实色", SurfaceMaterial.Solid.Title());
        Assert.Equal("模板", AppWorkspaceMode.Template.Title());
        Assert.Equal("录屏", AppWorkspaceMode.Battle.Title());
    }

    [Fact]
    public void BattleStateAndHudResponseDeserializeCleanly()
    {
        var hudJson = """
        {
          "seq": 3,
          "repo": "C:\\repo",
          "locale": "Global_zh-tw",
          "module": "total_assault",
          "gapsOnly": false,
          "activeKey": null,
          "mode": "battle",
          "note": "切到录屏",
          "updatedAt": "2026-12-27T00:00:00Z",
          "plansMtime": 12.5,
          "battlePlanMtime": 99.1,
          "git": { "isGit": true, "branch": "main", "branches": ["main"], "dirtyCount": 0, "dirtyFiles": [] }
        }
        """;
        var hud = JsonSerializer.Deserialize<HUDStateResponse>(hudJson, BackendClient.JsonOptions);
        Assert.NotNull(hud);
        Assert.Equal("battle", hud!.Mode);
        Assert.Equal(99.1, hud.BattlePlanMtime);

        var battleJson = """
        {
          "datasetRoot": "D:\\baas_global_capture",
          "server": "Global",
          "language": "zh-tw",
          "autoSkillCasts": true,
          "recorderPythonReady": true,
          "recorderPythonPath": "C:\\Python312\\python.exe",
          "autoFormationReady": true,
          "autoFormationRepo": "D:\\blue_archive_auto_script",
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
            "skillCastsDone": 2,
            "error": null
          },
          "assemble": {
            "running": false,
            "itemId": "d1",
            "stage": "",
            "message": "自动编队完成",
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
            "stage": "自动编队中",
            "message": null,
            "error": null,
            "updatedAt": "2026-12-27T00:00:00Z"
          },
          "lastResult": {
            "sampleId": "s1",
            "mcapPath": "D:\\baas_global_capture\\samples\\s1\\s1_0.mcap",
            "sampleDir": "D:\\baas_global_capture\\samples\\s1",
            "elapsedSec": 50.0,
            "ticks": 1500,
            "uniquePng": 1495,
            "duplicateCount": 5,
            "duplicateRate": 0.003,
            "actualFps": 30.0,
            "targetFps": 30.0,
            "droppedSlots": 0,
            "sizeMb": 1750.5,
            "latP50Ms": 10.2,
            "latP95Ms": 14.1,
            "jitterP95Ms": 1.2,
            "markedCount": 0,
            "firstPreviewPath": "",
            "lastPreviewPath": "",
            "recordedAt": "2026-12-27T00:00:00Z"
          },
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
              "note": "",
              "borrow": null,
              "sampleId": "s1",
              "recorded": true,
              "result": null
            }
          ]
        }
        """;
        var state = JsonSerializer.Deserialize<BattleStateResponse>(battleJson, BackendClient.JsonOptions);
        Assert.NotNull(state);
        Assert.True(state!.RecorderPythonReady);
        Assert.True(state.AutoSkillCasts == true);
        Assert.Equal(2, state.Live.SkillCastsDone);
        Assert.True(state.AutoFormationReady == true);
        Assert.True(state.Autorun?.Running == true);
        Assert.NotNull(state.LastResult);
        Assert.True(state.LastResult!.IsHealthy);
        Assert.Null(state.LastResult.ItemId);
        Assert.Single(state.Items);
        Assert.Equal("d1", state.Items[0].Id);
    }

    [Fact]
    public void CostTierDeserializesBackendLowercaseStrings()
    {
        var json = """
        {
          "index": 1,
          "key": "use-ticket-notice",
          "order": 8,
          "group": "菜单与模拟战",
          "cost": "cancel",
          "title": "消耗票券提示",
          "instruction": "触发确认框",
          "caution": "拍完点取消",
          "box": [10, 20, 110, 50],
          "audit": { "exists": false, "path": "a.png", "actualPath": null, "expectedSize": [100, 30], "actualSize": [0, 0], "channels": 0, "issues": ["missing"] },
          "reference": null,
          "capture": null
        }
        """;
        var item = JsonSerializer.Deserialize<CaptureTaskItem>(json, BackendClient.JsonOptions);
        Assert.NotNull(item);
        Assert.Equal(CostTier.Cancel, item!.Cost);
        Assert.Equal("(10, 20, 110, 50)", item.BoxLabel);
    }

    [Fact]
    public void ModuleGapSummaryNeverShowsZeroMissing()
    {
        var mismatchOnly = new ModuleSummary("create", "create", "", "create", "create", 17, 0, 17, 0, 17);
        Assert.Equal("偏 17", mismatchOnly.GapSummary);

        var underscoreOnly = new ModuleSummary("total_assault", "total_assault", "P0", "total_assault", "total_assault", 13, 0, 0, 1, 1);
        Assert.Equal("命名 1", underscoreOnly.GapSummary);

        var clean = new ModuleSummary("shop", "shop", "", "shop", "shop", 10, 0, 0, 0, 0);
        Assert.Equal("", clean.GapSummary);
    }

    [Fact]
    public void WorkflowPromptIncludesTargetAndMcpTools()
    {
        var prompt = WorkflowPromptBuilder.BuildAgentPrompt(
            locale: "Global_ko-kr",
            module: "total_assault",
            capturedCount: 8,
            totalCount: 13,
            sessionDir: @"C:\Users\dev\AppData\Local\BAASCapture\sessions\Global_ko-kr__total_assault",
            gitBranch: "feat/global-total-assault-templates",
            repoRoot: @"D:\work\blue_archive_auto_script"
        );
        Assert.Contains("Global_ko-kr", prompt);
        Assert.Contains(@"D:\work\blue_archive_auto_script", prompt);
        Assert.Contains("baas_render_contact_sheet", prompt);
        Assert.Contains("baas_apply_and_verify", prompt);
        Assert.Contains("8/13", prompt);
    }

    [Fact]
    public void PortableMcpConfigEscapesWindowsPathsAndHasNoHardcodedRepo()
    {
        var py = @"C:\Users\dev\AppData\Local\BAASCapture\.venv\Scripts\python.exe";
        var script = @"D:\Tools\BAAS Capture\backend\mcp_server.py";

        var jsonStr = EnvironmentSupport.BuildPortableMCPJSON(py, script);
        Assert.DoesNotContain("--repo", jsonStr);

        using var doc = JsonDocument.Parse(jsonStr);
        var entry = doc.RootElement.GetProperty("mcpServers").GetProperty("baas-capture");
        Assert.Equal(py, entry.GetProperty("command").GetString());
        Assert.Equal(script, entry.GetProperty("args")[0].GetString());

        var cli = EnvironmentSupport.BuildClaudeMCPCommand(py, script);
        Assert.Contains("claude mcp add baas-capture --", cli);
        Assert.DoesNotContain("--repo", cli);

        var pyCmd = EnvironmentSupport.BuildPythonSetupCommand();
        Assert.Contains("opencv-python-headless", pyCmd);
        Assert.Contains("BAASCapture", pyCmd);
    }

    [Fact]
    public void RecentReposDedupAndValidRepoDiscovery()
    {
        var tmpRoot = Path.Combine(Path.GetTempPath(), "baas_win_test_" + Guid.NewGuid().ToString("N"));
        try
        {
            var fakeRepo = Path.Combine(tmpRoot, "Projects", "demo", "blue_archive_auto_script");
            var xyDir = Path.Combine(fakeRepo, "src", "images", "Global_zh-tw", "x_y_range");
            Directory.CreateDirectory(xyDir);

            Assert.True(EnvironmentSupport.IsValidBAASRepo(fakeRepo));
            Assert.False(EnvironmentSupport.IsValidBAASRepo(tmpRoot));

            var discovered = EnvironmentSupport.DiscoverBAASRepos(
                saved: null,
                recent: Array.Empty<string>(),
                envRepo: null,
                homeDir: tmpRoot,
                includeDriveRoots: false
            );
            Assert.Single(discovered);
            Assert.Equal(EnvironmentSupport.NormalizePath(fakeRepo), discovered[0]);

            // Keep Windows' drive-letter and folder case test. Other hosts use native absolute paths.
            var root = OperatingSystem.IsWindows() ? @"C:\tmp" : tmpRoot;
            string Entry(string name) => Path.Combine(root, name);
            var adding = OperatingSystem.IsWindows() ? @"c:\tmp\A" : Entry("a");
            var updated = EnvironmentSupport.UpdateRecentRepos(
                new[] { Entry("b"), Entry("a"), Entry("c") }, adding, limit: 3
            );
            Assert.Equal(3, updated.Count);
            Assert.Equal(adding, updated[0], ignoreCase: OperatingSystem.IsWindows());
            Assert.Equal(Entry("b"), updated[1]);
            Assert.Equal(Entry("c"), updated[2]);

            var capped = EnvironmentSupport.UpdateRecentRepos(
                new[] { Entry("1"), Entry("2"), Entry("3") }, Entry("4"), limit: 3
            );
            Assert.Equal(new[] { Entry("4"), Entry("1"), Entry("2") }, capped);
        }
        finally
        {
            if (Directory.Exists(tmpRoot))
            {
                Directory.Delete(tmpRoot, recursive: true);
            }
        }
    }
}
