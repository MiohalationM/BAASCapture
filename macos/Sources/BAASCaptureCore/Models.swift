import Foundation

public struct BackendHealthResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let service: String
    public let version: String
    public let defaultRepo: String
    public let sessionsRoot: String
}

public struct ADBDevice: Codable, Sendable, Equatable, Identifiable, Hashable {
    public let serial: String
    public let state: String
    public let model: String
    public let transport: String
    public let label: String

    public var id: String { serial }
    public var isReady: Bool { state == "device" }
}

public struct DeviceListResponse: Codable, Sendable, Equatable {
    public let adbPath: String
    public let adbAvailable: Bool
    public let devices: [ADBDevice]
    public let probed: [String]
    public let error: String?
}

public struct SimpleActionResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let message: String?
}

public struct DeviceHealth: Codable, Sendable, Equatable {
    public let connected: Bool
    public let serial: String
    public let resolutionOk: Bool
    public let width: Int
    public let height: Int
    public let wmSizeRaw: String
    public let pointerLocationOff: Bool
    public let pointerLocationRaw: String
    public let focus: String
    public let error: String?

    public static let disconnected = DeviceHealth(
        connected: false,
        serial: "",
        resolutionOk: false,
        width: 0,
        height: 0,
        wmSizeRaw: "",
        pointerLocationOff: false,
        pointerLocationRaw: "",
        focus: "",
        error: "未连接设备"
    )
}

public struct LocaleAuditCounts: Codable, Sendable, Equatable {
    public let modules: Int
    public let missing: Int
    public let mismatched: Int
    public let underscore: Int
}

public struct AuditHotspot: Codable, Sendable, Equatable, Identifiable {
    public let locale: String
    public let module: String
    public let displayName: String
    public let priority: String
    public let missing: Int
    public let mismatched: Int
    public let underscore: Int
    public let total: Int

    public var id: String { "\(locale)/\(module)" }
    public var gapCount: Int { missing + mismatched + underscore }
}

public struct RepoAuditSummary: Codable, Sendable, Equatable {
    public let repoRoot: String
    public let valid: Bool
    public let locales: [String]
    public let perLocale: [String: LocaleAuditCounts]
    public let hotspots: [AuditHotspot]
}

public struct ModuleSummary: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let priority: String
    public let prefix: String
    public let imageRelPath: String
    public let total: Int
    public let missing: Int
    public let mismatched: Int
    public let underscore: Int
    public let gapCount: Int

    public init(
        id: String,
        displayName: String,
        priority: String,
        prefix: String,
        imageRelPath: String,
        total: Int,
        missing: Int,
        mismatched: Int,
        underscore: Int,
        gapCount: Int
    ) {
        self.id = id
        self.displayName = displayName
        self.priority = priority
        self.prefix = prefix
        self.imageRelPath = imageRelPath
        self.total = total
        self.missing = missing
        self.mismatched = mismatched
        self.underscore = underscore
        self.gapCount = gapCount
    }

    public var gapSummary: String {
        var parts: [String] = []
        if missing > 0 { parts.append("缺 \(missing)") }
        if mismatched > 0 { parts.append("偏 \(mismatched)") }
        if underscore > 0 { parts.append("命名 \(underscore)") }
        return parts.joined(separator: " · ")
    }
}

public struct ModuleListResponse: Codable, Sendable, Equatable {
    public let repoRoot: String
    public let locale: String
    public let modules: [ModuleSummary]
}

public struct TemplateAuditInfo: Codable, Sendable, Equatable {
    public let exists: Bool
    public let path: String
    public let actualPath: String?
    public let expectedSize: [Int]
    public let actualSize: [Int]
    public let channels: Int
    public let issues: [String]

    public var hasGap: Bool { !issues.isEmpty }
}

public struct ReferenceTemplateInfo: Codable, Sendable, Equatable {
    public let locale: String
    public let path: String
    public let box: [Int]
}

public struct QualityWarning: Codable, Sendable, Equatable, Identifiable {
    public let code: String
    public let severity: String
    public let message: String

    public var id: String { code }
}

public struct QualityReport: Codable, Sendable, Equatable {
    public let status: String
    public let roiMeanLuma: Double
    public let roiContrast: Double?
    public let duplicateScore: Double
    public let warnings: [QualityWarning]

    public var isWarning: Bool { status == "warning" }
    public var isError: Bool { status == "error" }
}

public struct CaptureRecord: Codable, Sendable, Equatable {
    public let key: String
    public let capturedAt: String
    public let rawPath: String
    public let focusPath: String
    public let thumbPath: String
    public let loupePath: String
    public let width: Int
    public let height: Int
    public let channels: Int
    public let quality: QualityReport
}

public enum CostTier: String, Codable, Sendable, Equatable {
    case free
    case cancel
    case daily

    /// Only show a warning pill when capturing carries game-resource risk;
    /// normal no-cost screens stay clean without a redundant badge.
    public var badgeTitle: String? {
        switch self {
        case .free: return nil
        case .cancel: return "拍完点取消"
        case .daily: return "需消耗票券"
        }
    }
}

public struct CaptureTaskItem: Codable, Sendable, Equatable, Identifiable {
    public let index: Int
    public let key: String
    public let order: Int
    public let group: String
    public let cost: CostTier
    public let title: String
    public let instruction: String
    public let caution: String
    public let box: [Int]
    public let audit: TemplateAuditInfo
    public let reference: ReferenceTemplateInfo?
    public var capture: CaptureRecord?

    public var id: String { key }
    public var isCaptured: Bool { capture != nil }

    public var boxLabel: String {
        guard box.count == 4 else { return "" }
        return "(\(box[0]), \(box[1]), \(box[2]), \(box[3]))"
    }

    public init(
        index: Int,
        key: String,
        order: Int,
        group: String,
        cost: CostTier,
        title: String,
        instruction: String,
        caution: String,
        box: [Int],
        audit: TemplateAuditInfo,
        reference: ReferenceTemplateInfo?,
        capture: CaptureRecord?
    ) {
        self.index = index
        self.key = key
        self.order = order
        self.group = group
        self.cost = cost
        self.title = title
        self.instruction = instruction
        self.caution = caution
        self.box = box
        self.audit = audit
        self.reference = reference
        self.capture = capture
    }
}

public enum AppearanceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

public enum SurfaceMaterial: String, CaseIterable, Codable, Sendable, Identifiable {
    case solid
    case vibrancy

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .solid: return "实色"
        case .vibrancy: return "毛玻璃"
        }
    }
}

public struct SessionTasksResponse: Codable, Sendable, Equatable {
    public let locale: String
    public let module: String
    public let displayName: String
    public let priority: String
    public let prefix: String
    public let imageRelPath: String
    public let xyRangeFile: String
    public let templateDir: String
    public let sessionDir: String
    public let lastCapturedKey: String?
    public let planSource: String?
    public let planUpdatedAt: String?
    public let tasks: [CaptureTaskItem]
}

public struct CaptureActionResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let capture: CaptureRecord
}

public struct LoupeActionResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let loupePath: String
}

public struct VerifyRow: Codable, Sendable, Equatable, Identifiable {
    public let key: String
    public let box: [Int]
    public let exists: Bool
    public let dimOk: Bool
    public let loaded: Bool
    public let posScore: Double?
    public let posMatch: Bool?
    public let maxNegKey: String?
    public let maxNegScore: Double?
    public let negFalsePositives: [String]
    public let ok: Bool

    public var id: String { key }
}

public struct GitStatusInfo: Codable, Sendable, Equatable {
    public let isGit: Bool
    public let branch: String
    public let branches: [String]?
    public let dirtyCount: Int
    public let dirtyFiles: [String]
}

public struct GitCheckoutResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let branch: String
    public let output: String?
}

public struct CropApplyResult: Codable, Sendable, Equatable {
    public let key: String
    public let templatePath: String
    public let box: [Int]
    public let size: [Int]
}

public struct CropApplyResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let result: CropApplyResult
}

public struct BackendConfigResponse: Codable, Sendable, Equatable {
    public let lastRepo: String
    public let recentRepos: [String]
    public let adbPath: String
    public let resolvedAdbPath: String
}

public enum AppWorkspaceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case template
    case battle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .template: return "模板"
        case .battle: return "录屏"
        }
    }
}

public struct HUDStateResponse: Codable, Sendable, Equatable {
    public let seq: Int
    public let repo: String?
    public let locale: String?
    public let module: String?
    public let gapsOnly: Bool?
    public let activeKey: String?
    public let mode: String?
    public let note: String?
    public let updatedAt: String?
    public let plansMtime: Double
    public let battlePlanMtime: Double?
    public let git: GitStatusInfo
}

public struct BattleLiveStatus: Codable, Sendable, Equatable {
    public let recording: Bool
    public let stopping: Bool
    public let itemId: String?
    public let sampleId: String?
    public let elapsedSec: Double
    public let durationSec: Double
    public let targetFps: Double
    public let actualFps: Double
    public let ticks: Int
    public let uniquePng: Int
    public let duplicateRate: Double
    public let droppedSlots: Int
    public let sizeMb: Double
    public let latP50Ms: Double
    public let markedCount: Int
    public let skillCastsDone: Int?
    public let error: String?

    public static let idle = BattleLiveStatus(
        recording: false,
        stopping: false,
        itemId: nil,
        sampleId: nil,
        elapsedSec: 0,
        durationSec: 50,
        targetFps: 30,
        actualFps: 0,
        ticks: 0,
        uniquePng: 0,
        duplicateRate: 0,
        droppedSlots: 0,
        sizeMb: 0,
        latP50Ms: 0,
        markedCount: 0,
        skillCastsDone: 0,
        error: nil
    )
}

public struct BattleRecordingResult: Codable, Sendable, Equatable {
    public let sampleId: String
    public let itemId: String?
    public let mcapPath: String
    public let sampleDir: String
    public let elapsedSec: Double
    public let ticks: Int
    public let uniquePng: Int
    public let duplicateCount: Int
    public let duplicateRate: Double
    public let actualFps: Double
    public let targetFps: Double
    public let droppedSlots: Int
    public let sizeMb: Double
    public let latP50Ms: Double
    public let latP95Ms: Double
    public let jitterP95Ms: Double
    public let markedCount: Int
    public let firstPreviewPath: String
    public let lastPreviewPath: String
    public let recordedAt: String

    public var isHealthy: Bool {
        let totalSlots = max(1, ticks + droppedSlots)
        let maxAllowedDrops = max(5, Int(Double(totalSlots) * 0.02))
        return actualFps >= max(1.0, targetFps * 0.90) && droppedSlots <= maxAllowedDrops && duplicateRate < 0.25
    }
}

public struct BattleAssembleStatus: Codable, Sendable, Equatable {
    public let running: Bool
    public let itemId: String?
    public let stage: String
    public let message: String?
    public let error: String?
    public let updatedAt: String?

    public static let idle = BattleAssembleStatus(
        running: false,
        itemId: nil,
        stage: "",
        message: nil,
        error: nil,
        updatedAt: nil
    )
}

public struct BattleAutoRunStatus: Codable, Sendable, Equatable {
    public let running: Bool
    public let stopping: Bool
    public let itemId: String?
    public let itemTitle: String
    public let currentIndex: Int
    public let totalCount: Int
    public let completedCount: Int
    public let stage: String
    public let message: String?
    public let error: String?
    public let updatedAt: String?

    public static let idle = BattleAutoRunStatus(
        running: false,
        stopping: false,
        itemId: nil,
        itemTitle: "",
        currentIndex: 0,
        totalCount: 0,
        completedCount: 0,
        stage: "",
        message: nil,
        error: nil,
        updatedAt: nil
    )
}

public struct BattleQueueItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let boss: String
    public let battleType: String
    public let formation: [String]
    public let formationDisplay: String
    public let fps: Double
    public let duration: Double
    public let slotCount: Int
    public let maxCost: Double
    public let tags: [String]
    public let note: String
    public let borrow: String?
    public let sampleId: String
    public let recorded: Bool
    public let result: BattleRecordingResult?
}

public struct BattleStateResponse: Codable, Sendable, Equatable {
    public let datasetRoot: String
    public let server: String
    public let language: String
    public let autoSkillCasts: Bool?
    public let recorderPythonReady: Bool
    public let recorderPythonPath: String
    public let autoFormationReady: Bool?
    public let autoFormationRepo: String?
    public let activeItemId: String?
    public let planUpdatedAt: String?
    public let live: BattleLiveStatus
    public let assemble: BattleAssembleStatus?
    public let autorun: BattleAutoRunStatus?
    public let lastResult: BattleRecordingResult?
    public let items: [BattleQueueItem]
}

public struct BattleStopResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let stopping: Bool
}

public struct VerifyReport: Codable, Sendable, Equatable {
    public let passed: Bool
    public let errorCount: Int
    public let errors: [String]
    public let rows: [VerifyRow]
    public let markdownReport: String
}
