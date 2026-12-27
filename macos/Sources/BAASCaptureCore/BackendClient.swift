import Foundation

public enum BackendClientError: Error, LocalizedError {
    case invalidURL
    case serverError(String)
    case transportError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的本地服务地址"
        case .serverError(let msg): return msg
        case .transportError(let msg): return "无法连接本地后端：\(msg)"
        }
    }
}

private struct ErrorEnvelope: Decodable {
    let error: String?
}

public actor BackendClient {
    public let baseURL: URL
    private let session: URLSession
    private let decoder = JSONDecoder()

    public init(baseURL: URL) {
        self.baseURL = baseURL
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: config)
    }

    public nonisolated func imageURL(for filePath: String) -> URL? {
        var comps = URLComponents(url: baseURL.appendingPathComponent("image"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "path", value: filePath)]
        return comps?.url
    }

    public func health() async throws -> BackendHealthResponse {
        try await get("health")
    }

    public func getConfig() async throws -> BackendConfigResponse {
        try await get("config")
    }

    public func updateConfig(lastRepo: String? = nil, adbPath: String? = nil) async throws -> BackendConfigResponse {
        var payload: [String: Any] = [:]
        if let lastRepo { payload["lastRepo"] = lastRepo }
        if let adbPath { payload["adbPath"] = adbPath }
        return try await post("config", body: payload)
    }

    public func hudState(repoRoot: String, cachedGit: Bool = false) async throws -> HUDStateResponse {
        var query = ["repo": repoRoot]
        if cachedGit { query["git"] = "cached" }
        return try await get("hud/state", query: query)
    }

    public func listDevices(probeLocal: Bool = false) async throws -> DeviceListResponse {
        try await get("devices", query: probeLocal ? ["probe": "1"] : [:])
    }

    public func connectDevice(address: String) async throws -> SimpleActionResponse {
        try await post("devices/connect", body: ["address": address])
    }

    public func deviceHealth(serial: String) async throws -> DeviceHealth {
        try await get("devices/health", query: ["serial": serial])
    }

    public func fixPointerLocation(serial: String) async throws -> SimpleActionResponse {
        try await post("devices/fix-pointer", body: ["serial": serial])
    }

    public func repoAudit(repoRoot: String) async throws -> RepoAuditSummary {
        try await get("repo/audit", query: ["repo": repoRoot])
    }

    public func listModules(repoRoot: String, locale: String) async throws -> ModuleListResponse {
        try await get("repo/modules", query: ["repo": repoRoot, "locale": locale])
    }

    public func sessionTasks(repoRoot: String, locale: String, module: String) async throws -> SessionTasksResponse {
        try await get("session/tasks", query: ["repo": repoRoot, "locale": locale, "module": module])
    }

    public func capture(
        serial: String,
        repoRoot: String,
        locale: String,
        module: String,
        key: String
    ) async throws -> CaptureActionResponse {
        try await post(
            "capture",
            body: [
                "serial": serial,
                "repo": repoRoot,
                "locale": locale,
                "module": module,
                "key": key
            ]
        )
    }

    public func clearCapture(locale: String, module: String, key: String, capturedAt: String? = nil) async throws -> SimpleActionResponse {
        var body = ["locale": locale, "module": module, "key": key]
        body["capturedAt"] = capturedAt
        return try await post("capture/clear", body: body)
    }

    public func ensureLoupe(repoRoot: String, locale: String, module: String, key: String) async throws -> LoupeActionResponse {
        try await post(
            "loupe",
            body: [
                "repo": repoRoot,
                "locale": locale,
                "module": module,
                "key": key
            ]
        )
    }

    public func clearPlan(locale: String, module: String) async throws -> SimpleActionResponse {
        try await post("plan/clear", body: ["locale": locale, "module": module])
    }

    public func applyCrop(
        repoRoot: String,
        locale: String,
        module: String,
        key: String,
        box: [Int],
        capturedAt: String? = nil
    ) async throws -> CropApplyResponse {
        var body: [String: Any] = ["repo": repoRoot, "locale": locale, "module": module, "key": key, "box": box]
        if let capturedAt { body["capturedAt"] = capturedAt }
        return try await post("crop/apply", body: body)
    }

    public func gitCheckout(repoRoot: String, branch: String, createFrom: String? = nil) async throws -> GitCheckoutResponse {
        var payload: [String: Any] = ["repo": repoRoot, "branch": branch]
        if let createFrom, !createFrom.isEmpty {
            payload["createFrom"] = createFrom
        }
        return try await post("repo/git/checkout", body: payload)
    }

    public func verifyModule(repoRoot: String, locale: String, module: String) async throws -> VerifyReport {
        try await post(
            "verify",
            body: [
                "repo": repoRoot,
                "locale": locale,
                "module": module
            ]
        )
    }

    public func battleState(repoRoot: String) async throws -> BattleStateResponse {
        try await get("battle/state", query: ["repo": repoRoot])
    }

    public func battleSelect(repoRoot: String, itemId: String) async throws -> BattleStateResponse {
        try await post("battle/select", body: ["repo": repoRoot, "itemId": itemId])
    }

    public func battleStart(
        repoRoot: String,
        serial: String,
        itemId: String?,
        fps: Double?,
        duration: Double?,
        autoSkillCasts: Bool? = nil
    ) async throws -> BattleStateResponse {
        var body: [String: Any] = ["repo": repoRoot, "serial": serial]
        if let itemId, !itemId.isEmpty { body["itemId"] = itemId }
        if let fps { body["fps"] = fps }
        if let duration { body["duration"] = duration }
        if let autoSkillCasts { body["autoSkillCasts"] = autoSkillCasts }
        return try await post("battle/start", body: body)
    }

    public func battleStop() async throws -> BattleStopResponse {
        try await post("battle/stop", body: [:])
    }

    public func battleMark() async throws -> SimpleActionResponse {
        try await post("battle/mark", body: [:])
    }

    public func battleAssemble(repoRoot: String, serial: String, itemId: String?) async throws -> BattleStateResponse {
        var body: [String: Any] = ["repo": repoRoot, "serial": serial]
        if let itemId, !itemId.isEmpty { body["itemId"] = itemId }
        return try await post("battle/assemble", body: body)
    }

    public func battleAutoRunStart(
        repoRoot: String,
        serial: String,
        itemIds: [String]? = nil,
        fps: Double? = nil,
        duration: Double? = nil,
        autoSkillCasts: Bool? = nil
    ) async throws -> BattleStateResponse {
        var body: [String: Any] = ["repo": repoRoot, "serial": serial]
        if let itemIds, !itemIds.isEmpty { body["itemIds"] = itemIds }
        if let fps { body["fps"] = fps }
        if let duration, duration > 0 { body["duration"] = duration }
        if let autoSkillCasts { body["autoSkillCasts"] = autoSkillCasts }
        return try await post("battle/autorun/start", body: body)
    }

    public func battleAutoRunStop() async throws -> BattleStopResponse {
        try await post("battle/autorun/stop", body: [:])
    }

    public func battleDelete(repoRoot: String, sampleId: String, itemId: String?) async throws -> BattleStateResponse {
        var body: [String: Any] = ["repo": repoRoot, "sampleId": sampleId]
        if let itemId, !itemId.isEmpty { body["itemId"] = itemId }
        return try await post("battle/delete", body: body)
    }

    public func battleUpdatePlan(
        repoRoot: String,
        datasetRoot: String? = nil,
        server: String? = nil,
        language: String? = nil,
        autoSkillCasts: Bool? = nil,
        upsertItem: [String: Any]? = nil
    ) async throws -> BattleStateResponse {
        var body: [String: Any] = ["repo": repoRoot]
        if let datasetRoot { body["datasetRoot"] = datasetRoot }
        if let server { body["server"] = server }
        if let language { body["language"] = language }
        if let autoSkillCasts { body["autoSkillCasts"] = autoSkillCasts }
        if let upsertItem { body["upsertItem"] = upsertItem }
        return try await post("battle/plan", body: body)
    }

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty {
            comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { throw BackendClientError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        return try await execute(req)
    }

    private func post<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        let url = baseURL.appendingPathComponent(path)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await execute(req)
    }

    private func execute<T: Decodable>(_ req: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw BackendClientError.transportError(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let env = try? decoder.decode(ErrorEnvelope.self, from: data), let err = env.error {
                throw BackendClientError.serverError(err)
            }
            throw BackendClientError.serverError("HTTP \(http.statusCode)")
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw BackendClientError.serverError("解析返回失败：\(error.localizedDescription)")
        }
    }
}
