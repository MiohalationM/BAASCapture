using System.Text.Json.Serialization;

namespace BAASCapture.Core;

public sealed record BackendHealthResponse(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("service")] string Service,
    [property: JsonPropertyName("version")] string Version,
    [property: JsonPropertyName("defaultRepo")] string DefaultRepo,
    [property: JsonPropertyName("sessionsRoot")] string SessionsRoot
);

public sealed record ADBDevice(
    [property: JsonPropertyName("serial")] string Serial,
    [property: JsonPropertyName("state")] string State,
    [property: JsonPropertyName("model")] string Model,
    [property: JsonPropertyName("transport")] string Transport,
    [property: JsonPropertyName("label")] string Label
)
{
    [JsonIgnore]
    public bool IsReady => string.Equals(State, "device", StringComparison.OrdinalIgnoreCase);
}

public sealed record DeviceListResponse(
    [property: JsonPropertyName("adbPath")] string AdbPath,
    [property: JsonPropertyName("adbAvailable")] bool AdbAvailable,
    [property: JsonPropertyName("devices")] List<ADBDevice> Devices,
    [property: JsonPropertyName("probed")] List<string> Probed,
    [property: JsonPropertyName("error")] string? Error
);

public sealed record SimpleActionResponse(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("message")] string? Message
);

public sealed record DeviceHealth(
    [property: JsonPropertyName("connected")] bool Connected,
    [property: JsonPropertyName("serial")] string Serial,
    [property: JsonPropertyName("resolutionOk")] bool ResolutionOk,
    [property: JsonPropertyName("width")] int Width,
    [property: JsonPropertyName("height")] int Height,
    [property: JsonPropertyName("wmSizeRaw")] string WmSizeRaw,
    [property: JsonPropertyName("pointerLocationOff")] bool PointerLocationOff,
    [property: JsonPropertyName("pointerLocationRaw")] string PointerLocationRaw,
    [property: JsonPropertyName("focus")] string Focus,
    [property: JsonPropertyName("error")] string? Error
)
{
    public static readonly DeviceHealth Disconnected = new(
        Connected: false,
        Serial: "",
        ResolutionOk: false,
        Width: 0,
        Height: 0,
        WmSizeRaw: "",
        PointerLocationOff: false,
        PointerLocationRaw: "",
        Focus: "",
        Error: "未连接设备"
    );
}

public sealed record LocaleAuditCounts(
    [property: JsonPropertyName("modules")] int Modules,
    [property: JsonPropertyName("missing")] int Missing,
    [property: JsonPropertyName("mismatched")] int Mismatched,
    [property: JsonPropertyName("underscore")] int Underscore
);

public sealed record AuditHotspot(
    [property: JsonPropertyName("locale")] string Locale,
    [property: JsonPropertyName("module")] string Module,
    [property: JsonPropertyName("displayName")] string DisplayName,
    [property: JsonPropertyName("priority")] string Priority,
    [property: JsonPropertyName("missing")] int Missing,
    [property: JsonPropertyName("mismatched")] int Mismatched,
    [property: JsonPropertyName("underscore")] int Underscore,
    [property: JsonPropertyName("total")] int Total
)
{
    [JsonIgnore]
    public string Id => $"{Locale}/{Module}";

    [JsonIgnore]
    public int GapCount => Missing + Mismatched + Underscore;
}

public sealed record RepoAuditSummary(
    [property: JsonPropertyName("repoRoot")] string RepoRoot,
    [property: JsonPropertyName("valid")] bool Valid,
    [property: JsonPropertyName("locales")] List<string> Locales,
    [property: JsonPropertyName("perLocale")] Dictionary<string, LocaleAuditCounts> PerLocale,
    [property: JsonPropertyName("hotspots")] List<AuditHotspot> Hotspots
);

public sealed record ModuleSummary(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("displayName")] string DisplayName,
    [property: JsonPropertyName("priority")] string Priority,
    [property: JsonPropertyName("prefix")] string Prefix,
    [property: JsonPropertyName("imageRelPath")] string ImageRelPath,
    [property: JsonPropertyName("total")] int Total,
    [property: JsonPropertyName("missing")] int Missing,
    [property: JsonPropertyName("mismatched")] int Mismatched,
    [property: JsonPropertyName("underscore")] int Underscore,
    [property: JsonPropertyName("gapCount")] int GapCount
)
{
    [JsonIgnore]
    public string GapSummary
    {
        get
        {
            var parts = new List<string>(3);
            if (Missing > 0) parts.Add($"缺 {Missing}");
            if (Mismatched > 0) parts.Add($"偏 {Mismatched}");
            if (Underscore > 0) parts.Add($"命名 {Underscore}");
            return string.Join(" · ", parts);
        }
    }
}

public sealed record ModuleListResponse(
    [property: JsonPropertyName("repoRoot")] string RepoRoot,
    [property: JsonPropertyName("locale")] string Locale,
    [property: JsonPropertyName("modules")] List<ModuleSummary> Modules
);

public sealed record TemplateAuditInfo(
    [property: JsonPropertyName("exists")] bool Exists,
    [property: JsonPropertyName("path")] string Path,
    [property: JsonPropertyName("actualPath")] string? ActualPath,
    [property: JsonPropertyName("expectedSize")] List<int> ExpectedSize,
    [property: JsonPropertyName("actualSize")] List<int> ActualSize,
    [property: JsonPropertyName("channels")] int Channels,
    [property: JsonPropertyName("issues")] List<string> Issues
)
{
    [JsonIgnore]
    public bool HasGap => Issues is { Count: > 0 };
}

public sealed record ReferenceTemplateInfo(
    [property: JsonPropertyName("locale")] string Locale,
    [property: JsonPropertyName("path")] string Path,
    [property: JsonPropertyName("box")] List<int> Box
);

public sealed record QualityWarning(
    [property: JsonPropertyName("code")] string Code,
    [property: JsonPropertyName("severity")] string Severity,
    [property: JsonPropertyName("message")] string Message
);

public sealed record QualityReport(
    [property: JsonPropertyName("status")] string Status,
    [property: JsonPropertyName("roiMeanLuma")] double RoiMeanLuma,
    [property: JsonPropertyName("roiContrast")] double? RoiContrast,
    [property: JsonPropertyName("duplicateScore")] double DuplicateScore,
    [property: JsonPropertyName("warnings")] List<QualityWarning> Warnings
)
{
    [JsonIgnore]
    public bool IsWarning => string.Equals(Status, "warning", StringComparison.OrdinalIgnoreCase);

    [JsonIgnore]
    public bool IsError => string.Equals(Status, "error", StringComparison.OrdinalIgnoreCase);
}

public sealed record CaptureRecord(
    [property: JsonPropertyName("key")] string Key,
    [property: JsonPropertyName("capturedAt")] string CapturedAt,
    [property: JsonPropertyName("rawPath")] string RawPath,
    [property: JsonPropertyName("focusPath")] string FocusPath,
    [property: JsonPropertyName("thumbPath")] string ThumbPath,
    [property: JsonPropertyName("loupePath")] string LoupePath,
    [property: JsonPropertyName("width")] int Width,
    [property: JsonPropertyName("height")] int Height,
    [property: JsonPropertyName("channels")] int Channels,
    [property: JsonPropertyName("quality")] QualityReport Quality
);

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum CostTier
{
    [JsonPropertyName("free")]
    Free,
    [JsonPropertyName("cancel")]
    Cancel,
    [JsonPropertyName("daily")]
    Daily
}

public static class CostTierExtensions
{
    public static string? BadgeTitle(this CostTier cost) => cost switch
    {
        CostTier.Free => null,
        CostTier.Cancel => "拍完点取消",
        CostTier.Daily => "需消耗票券",
        _ => null
    };
}

public sealed class CaptureTaskItem
{
    [JsonPropertyName("index")]
    public int Index { get; set; }

    [JsonPropertyName("key")]
    public string Key { get; set; } = "";

    [JsonPropertyName("order")]
    public int Order { get; set; }

    [JsonPropertyName("group")]
    public string Group { get; set; } = "";

    [JsonPropertyName("cost")]
    public CostTier Cost { get; set; } = CostTier.Free;

    [JsonPropertyName("title")]
    public string Title { get; set; } = "";

    [JsonPropertyName("instruction")]
    public string Instruction { get; set; } = "";

    [JsonPropertyName("caution")]
    public string Caution { get; set; } = "";

    [JsonPropertyName("box")]
    public List<int> Box { get; set; } = new();

    [JsonPropertyName("audit")]
    public TemplateAuditInfo Audit { get; set; } = new(false, "", null, new(), new(), 0, new());

    [JsonPropertyName("reference")]
    public ReferenceTemplateInfo? Reference { get; set; }

    [JsonPropertyName("capture")]
    public CaptureRecord? Capture { get; set; }

    [JsonIgnore]
    public bool IsCaptured => Capture is not null;

    [JsonIgnore]
    public string BoxLabel => Box is { Count: 4 }
        ? $"({Box[0]}, {Box[1]}, {Box[2]}, {Box[3]})"
        : "";
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum AppearanceMode
{
    System,
    Light,
    Dark
}

public static class AppearanceModeExtensions
{
    public static string Title(this AppearanceMode mode) => mode switch
    {
        AppearanceMode.System => "跟随系统",
        AppearanceMode.Light => "浅色",
        AppearanceMode.Dark => "深色",
        _ => "跟随系统"
    };
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum SurfaceMaterial
{
    Solid,
    Mica,
    Acrylic
}

public static class SurfaceMaterialExtensions
{
    public static string Title(this SurfaceMaterial mat) => mat switch
    {
        SurfaceMaterial.Solid => "实色",
        SurfaceMaterial.Mica => "云母",
        SurfaceMaterial.Acrylic => "亚克力",
        _ => "云母"
    };
}

public sealed record SessionTasksResponse(
    [property: JsonPropertyName("locale")] string Locale,
    [property: JsonPropertyName("module")] string Module,
    [property: JsonPropertyName("displayName")] string DisplayName,
    [property: JsonPropertyName("priority")] string Priority,
    [property: JsonPropertyName("prefix")] string Prefix,
    [property: JsonPropertyName("imageRelPath")] string ImageRelPath,
    [property: JsonPropertyName("xyRangeFile")] string XyRangeFile,
    [property: JsonPropertyName("templateDir")] string TemplateDir,
    [property: JsonPropertyName("sessionDir")] string SessionDir,
    [property: JsonPropertyName("lastCapturedKey")] string? LastCapturedKey,
    [property: JsonPropertyName("planSource")] string? PlanSource,
    [property: JsonPropertyName("planUpdatedAt")] string? PlanUpdatedAt,
    [property: JsonPropertyName("tasks")] List<CaptureTaskItem> Tasks
);

public sealed record CaptureActionResponse(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("capture")] CaptureRecord Capture
);

public sealed record LoupeActionResponse(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("loupePath")] string LoupePath
);

public sealed record VerifyRow(
    [property: JsonPropertyName("key")] string Key,
    [property: JsonPropertyName("box")] List<int> Box,
    [property: JsonPropertyName("exists")] bool Exists,
    [property: JsonPropertyName("dimOk")] bool DimOk,
    [property: JsonPropertyName("loaded")] bool Loaded,
    [property: JsonPropertyName("posScore")] double? PosScore,
    [property: JsonPropertyName("posMatch")] bool? PosMatch,
    [property: JsonPropertyName("maxNegKey")] string? MaxNegKey,
    [property: JsonPropertyName("maxNegScore")] double? MaxNegScore,
    [property: JsonPropertyName("negFalsePositives")] List<string> NegFalsePositives,
    [property: JsonPropertyName("ok")] bool Ok
);

public sealed record GitStatusInfo(
    [property: JsonPropertyName("isGit")] bool IsGit,
    [property: JsonPropertyName("branch")] string Branch,
    [property: JsonPropertyName("branches")] List<string>? Branches,
    [property: JsonPropertyName("dirtyCount")] int DirtyCount,
    [property: JsonPropertyName("dirtyFiles")] List<string> DirtyFiles
);

public sealed record GitCheckoutResponse(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("branch")] string Branch,
    [property: JsonPropertyName("output")] string? Output
);

public sealed record CropApplyResult(
    [property: JsonPropertyName("key")] string Key,
    [property: JsonPropertyName("templatePath")] string TemplatePath,
    [property: JsonPropertyName("box")] List<int> Box,
    [property: JsonPropertyName("size")] List<int> Size
);

public sealed record CropApplyResponse(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("result")] CropApplyResult Result
);

public sealed record BackendConfigResponse(
    [property: JsonPropertyName("lastRepo")] string LastRepo,
    [property: JsonPropertyName("recentRepos")] List<string> RecentRepos,
    [property: JsonPropertyName("adbPath")] string AdbPath,
    [property: JsonPropertyName("resolvedAdbPath")] string ResolvedAdbPath
);

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum AppWorkspaceMode
{
    Template,
    Battle
}

public static class AppWorkspaceModeExtensions
{
    public static string Title(this AppWorkspaceMode mode) => mode switch
    {
        AppWorkspaceMode.Template => "模板",
        AppWorkspaceMode.Battle => "录屏",
        _ => "模板"
    };
}

public sealed record HUDStateResponse(
    [property: JsonPropertyName("seq")] int Seq,
    [property: JsonPropertyName("repo")] string? Repo,
    [property: JsonPropertyName("locale")] string? Locale,
    [property: JsonPropertyName("module")] string? Module,
    [property: JsonPropertyName("gapsOnly")] bool? GapsOnly,
    [property: JsonPropertyName("activeKey")] string? ActiveKey,
    [property: JsonPropertyName("mode")] string? Mode,
    [property: JsonPropertyName("note")] string? Note,
    [property: JsonPropertyName("updatedAt")] string? UpdatedAt,
    [property: JsonPropertyName("plansMtime")] double PlansMtime,
    [property: JsonPropertyName("battlePlanMtime")] double? BattlePlanMtime,
    [property: JsonPropertyName("git")] GitStatusInfo Git
);

public sealed record BattleLiveStatus(
    [property: JsonPropertyName("recording")] bool Recording,
    [property: JsonPropertyName("stopping")] bool Stopping,
    [property: JsonPropertyName("itemId")] string? ItemId,
    [property: JsonPropertyName("sampleId")] string? SampleId,
    [property: JsonPropertyName("elapsedSec")] double ElapsedSec,
    [property: JsonPropertyName("durationSec")] double DurationSec,
    [property: JsonPropertyName("targetFps")] double TargetFps,
    [property: JsonPropertyName("actualFps")] double ActualFps,
    [property: JsonPropertyName("ticks")] int Ticks,
    [property: JsonPropertyName("uniquePng")] int UniquePng,
    [property: JsonPropertyName("duplicateRate")] double DuplicateRate,
    [property: JsonPropertyName("droppedSlots")] int DroppedSlots,
    [property: JsonPropertyName("sizeMb")] double SizeMb,
    [property: JsonPropertyName("latP50Ms")] double LatP50Ms,
    [property: JsonPropertyName("markedCount")] int MarkedCount,
    [property: JsonPropertyName("error")] string? Error,
    [property: JsonPropertyName("skillCastsDone")] int? SkillCastsDone = null
)
{
    public static readonly BattleLiveStatus Idle = new(
        Recording: false,
        Stopping: false,
        ItemId: null,
        SampleId: null,
        ElapsedSec: 0,
        DurationSec: 50,
        TargetFps: 30,
        ActualFps: 0,
        Ticks: 0,
        UniquePng: 0,
        DuplicateRate: 0,
        DroppedSlots: 0,
        SizeMb: 0,
        LatP50Ms: 0,
        MarkedCount: 0,
        Error: null,
        SkillCastsDone: 0
    );
}

public sealed record BattleRecordingResult(
    [property: JsonPropertyName("sampleId")] string SampleId,
    [property: JsonPropertyName("itemId")] string? ItemId,
    [property: JsonPropertyName("mcapPath")] string McapPath,
    [property: JsonPropertyName("sampleDir")] string SampleDir,
    [property: JsonPropertyName("elapsedSec")] double ElapsedSec,
    [property: JsonPropertyName("ticks")] int Ticks,
    [property: JsonPropertyName("uniquePng")] int UniquePng,
    [property: JsonPropertyName("duplicateCount")] int DuplicateCount,
    [property: JsonPropertyName("duplicateRate")] double DuplicateRate,
    [property: JsonPropertyName("actualFps")] double ActualFps,
    [property: JsonPropertyName("targetFps")] double TargetFps,
    [property: JsonPropertyName("droppedSlots")] int DroppedSlots,
    [property: JsonPropertyName("sizeMb")] double SizeMb,
    [property: JsonPropertyName("latP50Ms")] double LatP50Ms,
    [property: JsonPropertyName("latP95Ms")] double LatP95Ms,
    [property: JsonPropertyName("jitterP95Ms")] double JitterP95Ms,
    [property: JsonPropertyName("markedCount")] int MarkedCount,
    [property: JsonPropertyName("firstPreviewPath")] string FirstPreviewPath,
    [property: JsonPropertyName("lastPreviewPath")] string LastPreviewPath,
    [property: JsonPropertyName("recordedAt")] string RecordedAt
)
{
    [JsonIgnore]
    public bool IsHealthy =>
        ActualFps >= Math.Max(1.0, TargetFps * 0.90)
        && DroppedSlots <= Math.Max(5, (int)(Math.Max(1, Ticks + DroppedSlots) * 0.02))
        && DuplicateRate < 0.25;
}

public sealed record BattleAssembleStatus(
    [property: JsonPropertyName("running")] bool Running,
    [property: JsonPropertyName("itemId")] string? ItemId,
    [property: JsonPropertyName("stage")] string Stage,
    [property: JsonPropertyName("message")] string? Message,
    [property: JsonPropertyName("error")] string? Error,
    [property: JsonPropertyName("updatedAt")] string? UpdatedAt
)
{
    public static readonly BattleAssembleStatus Idle = new(
        Running: false,
        ItemId: null,
        Stage: "",
        Message: null,
        Error: null,
        UpdatedAt: null
    );
}

public sealed record BattleAutoRunStatus(
    [property: JsonPropertyName("running")] bool Running,
    [property: JsonPropertyName("stopping")] bool Stopping,
    [property: JsonPropertyName("itemId")] string? ItemId,
    [property: JsonPropertyName("itemTitle")] string ItemTitle,
    [property: JsonPropertyName("currentIndex")] int CurrentIndex,
    [property: JsonPropertyName("totalCount")] int TotalCount,
    [property: JsonPropertyName("completedCount")] int CompletedCount,
    [property: JsonPropertyName("stage")] string Stage,
    [property: JsonPropertyName("message")] string? Message,
    [property: JsonPropertyName("error")] string? Error,
    [property: JsonPropertyName("updatedAt")] string? UpdatedAt
)
{
    public static readonly BattleAutoRunStatus Idle = new(
        Running: false,
        Stopping: false,
        ItemId: null,
        ItemTitle: "",
        CurrentIndex: 0,
        TotalCount: 0,
        CompletedCount: 0,
        Stage: "",
        Message: null,
        Error: null,
        UpdatedAt: null
    );
}

public sealed record BattleQueueItem(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("title")] string Title,
    [property: JsonPropertyName("boss")] string Boss,
    [property: JsonPropertyName("battleType")] string BattleType,
    [property: JsonPropertyName("formation")] List<string> Formation,
    [property: JsonPropertyName("formationDisplay")] string FormationDisplay,
    [property: JsonPropertyName("fps")] double Fps,
    [property: JsonPropertyName("duration")] double Duration,
    [property: JsonPropertyName("slotCount")] int SlotCount,
    [property: JsonPropertyName("maxCost")] double MaxCost,
    [property: JsonPropertyName("tags")] List<string> Tags,
    [property: JsonPropertyName("note")] string Note,
    [property: JsonPropertyName("borrow")] string? Borrow,
    [property: JsonPropertyName("sampleId")] string SampleId,
    [property: JsonPropertyName("recorded")] bool Recorded,
    [property: JsonPropertyName("result")] BattleRecordingResult? Result
);

public sealed record BattleStateResponse(
    [property: JsonPropertyName("datasetRoot")] string DatasetRoot,
    [property: JsonPropertyName("server")] string Server,
    [property: JsonPropertyName("language")] string Language,
    [property: JsonPropertyName("recorderPythonReady")] bool RecorderPythonReady,
    [property: JsonPropertyName("recorderPythonPath")] string RecorderPythonPath,
    [property: JsonPropertyName("autoFormationReady")] bool? AutoFormationReady,
    [property: JsonPropertyName("autoFormationRepo")] string? AutoFormationRepo,
    [property: JsonPropertyName("activeItemId")] string? ActiveItemId,
    [property: JsonPropertyName("planUpdatedAt")] string? PlanUpdatedAt,
    [property: JsonPropertyName("live")] BattleLiveStatus Live,
    [property: JsonPropertyName("assemble")] BattleAssembleStatus? Assemble,
    [property: JsonPropertyName("autorun")] BattleAutoRunStatus? Autorun,
    [property: JsonPropertyName("lastResult")] BattleRecordingResult? LastResult,
    [property: JsonPropertyName("items")] List<BattleQueueItem> Items,
    [property: JsonPropertyName("autoSkillCasts")] bool? AutoSkillCasts = null
);

public sealed record BattleStopResponse(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("stopping")] bool Stopping
);

public sealed record VerifyReport(
    [property: JsonPropertyName("passed")] bool Passed,
    [property: JsonPropertyName("errorCount")] int ErrorCount,
    [property: JsonPropertyName("errors")] List<string> Errors,
    [property: JsonPropertyName("rows")] List<VerifyRow> Rows,
    [property: JsonPropertyName("markdownReport")] string MarkdownReport
);
