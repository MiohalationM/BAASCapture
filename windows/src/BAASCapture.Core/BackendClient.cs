using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace BAASCapture.Core;

public sealed class BackendClientException : Exception
{
    public BackendClientException(string message, Exception? inner = null) : base(message, inner) { }
}

public sealed class BackendClient : IDisposable
{
    private readonly HttpClient _http;
    private readonly bool _ownsHttp;

    public Uri BaseUri { get; }

    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase) }
    };

    public BackendClient(Uri baseUri, HttpClient? httpClient = null)
    {
        BaseUri = baseUri;
        if (httpClient is not null)
        {
            _http = httpClient;
            _ownsHttp = false;
        }
        else
        {
            _http = new HttpClient
            {
                Timeout = TimeSpan.FromSeconds(30)
            };
            _ownsHttp = true;
        }
    }

    public void Dispose()
    {
        if (_ownsHttp)
        {
            _http.Dispose();
        }
    }

    public Uri BuildImageUri(string filePath) =>
        BuildUri("image", new Dictionary<string, string> { ["path"] = filePath });

    public Task<BackendHealthResponse> HealthAsync(CancellationToken ct = default) =>
        GetAsync<BackendHealthResponse>("health", null, ct);

    public Task<BackendConfigResponse> GetConfigAsync(CancellationToken ct = default) =>
        GetAsync<BackendConfigResponse>("config", null, ct);

    public Task<BackendConfigResponse> UpdateConfigAsync(
        string? lastRepo = null,
        string? adbPath = null,
        CancellationToken ct = default)
    {
        var payload = new Dictionary<string, object?>();
        if (lastRepo is not null) payload["lastRepo"] = lastRepo;
        if (adbPath is not null) payload["adbPath"] = adbPath;
        return PostAsync<BackendConfigResponse>("config", payload, ct);
    }

    public Task<HUDStateResponse> HudStateAsync(string repoRoot, CancellationToken ct = default, bool cachedGit = false)
    {
        var query = new Dictionary<string, string> { ["repo"] = repoRoot };
        if (cachedGit) query["git"] = "cached";
        return GetAsync<HUDStateResponse>("hud/state", query, ct);
    }

    public Task<DeviceListResponse> ListDevicesAsync(bool probeLocal = false, CancellationToken ct = default) =>
        GetAsync<DeviceListResponse>(
            "devices",
            probeLocal ? new Dictionary<string, string> { ["probe"] = "1" } : null,
            ct
        );

    public Task<SimpleActionResponse> ConnectDeviceAsync(string address, CancellationToken ct = default) =>
        PostAsync<SimpleActionResponse>("devices/connect", new { address }, ct);

    public Task<DeviceHealth> DeviceHealthAsync(string serial, CancellationToken ct = default) =>
        GetAsync<DeviceHealth>("devices/health", new Dictionary<string, string> { ["serial"] = serial }, ct);

    public Task<SimpleActionResponse> FixPointerLocationAsync(string serial, CancellationToken ct = default) =>
        PostAsync<SimpleActionResponse>("devices/fix-pointer", new { serial }, ct);

    public Task<RepoAuditSummary> RepoAuditAsync(string repoRoot, CancellationToken ct = default) =>
        GetAsync<RepoAuditSummary>("repo/audit", new Dictionary<string, string> { ["repo"] = repoRoot }, ct);

    public Task<ModuleListResponse> ListModulesAsync(string repoRoot, string locale, CancellationToken ct = default) =>
        GetAsync<ModuleListResponse>(
            "repo/modules",
            new Dictionary<string, string> { ["repo"] = repoRoot, ["locale"] = locale },
            ct
        );

    public Task<SessionTasksResponse> SessionTasksAsync(
        string repoRoot,
        string locale,
        string module,
        CancellationToken ct = default) =>
        GetAsync<SessionTasksResponse>(
            "session/tasks",
            new Dictionary<string, string> { ["repo"] = repoRoot, ["locale"] = locale, ["module"] = module },
            ct
        );

    public Task<CaptureActionResponse> CaptureAsync(
        string serial,
        string repoRoot,
        string locale,
        string module,
        string key,
        CancellationToken ct = default) =>
        PostAsync<CaptureActionResponse>(
            "capture",
            new { serial, repo = repoRoot, locale, module, key },
            ct
        );

    public Task<SimpleActionResponse> ClearCaptureAsync(
        string locale,
        string module,
        string key,
        CancellationToken ct = default,
        string? capturedAt = null) =>
        PostAsync<SimpleActionResponse>("capture/clear", new { locale, module, key, capturedAt }, ct);

    public Task<LoupeActionResponse> EnsureLoupeAsync(
        string repoRoot,
        string locale,
        string module,
        string key,
        CancellationToken ct = default) =>
        PostAsync<LoupeActionResponse>(
            "loupe",
            new { repo = repoRoot, locale, module, key },
            ct
        );

    public Task<SimpleActionResponse> ClearPlanAsync(string locale, string module, CancellationToken ct = default) =>
        PostAsync<SimpleActionResponse>("plan/clear", new { locale, module }, ct);

    public Task<CropApplyResponse> ApplyCropAsync(
        string repoRoot,
        string locale,
        string module,
        string key,
        int[] box,
        CancellationToken ct = default,
        string? capturedAt = null) =>
        PostAsync<CropApplyResponse>(
            "crop/apply",
            new { repo = repoRoot, locale, module, key, box, capturedAt },
            ct
        );

    public Task<GitCheckoutResponse> GitCheckoutAsync(
        string repoRoot,
        string branch,
        string? createFrom = null,
        CancellationToken ct = default)
    {
        var payload = new Dictionary<string, object?> { ["repo"] = repoRoot, ["branch"] = branch };
        if (!string.IsNullOrWhiteSpace(createFrom))
        {
            payload["createFrom"] = createFrom;
        }
        return PostAsync<GitCheckoutResponse>("repo/git/checkout", payload, ct);
    }

    public Task<VerifyReport> VerifyModuleAsync(
        string repoRoot,
        string locale,
        string module,
        CancellationToken ct = default) =>
        PostAsync<VerifyReport>("verify", new { repo = repoRoot, locale, module }, ct);

    // MARK: - Battle MCAP Recorder Endpoints

    public Task<BattleStateResponse> BattleStateAsync(string repoRoot, CancellationToken ct = default) =>
        GetAsync<BattleStateResponse>(
            "battle/state",
            new Dictionary<string, string> { ["repo"] = repoRoot ?? "" },
            ct
        );

    public Task<BattleStateResponse> BattleSelectAsync(
        string repoRoot,
        string itemId,
        CancellationToken ct = default) =>
        PostAsync<BattleStateResponse>("battle/select", new { repo = repoRoot ?? "", itemId }, ct);

    public Task<BattleStateResponse> BattleStartAsync(
        string repoRoot,
        string serial,
        string? itemId = null,
        double? fps = null,
        double? duration = null,
        bool? autoSkillCasts = null,
        CancellationToken ct = default)
    {
        var payload = new Dictionary<string, object?>
        {
            ["repo"] = repoRoot ?? "",
            ["serial"] = serial
        };
        if (!string.IsNullOrWhiteSpace(itemId)) payload["itemId"] = itemId;
        if (fps.HasValue) payload["fps"] = fps.Value;
        if (duration.HasValue) payload["duration"] = duration.Value;
        if (autoSkillCasts.HasValue) payload["autoSkillCasts"] = autoSkillCasts.Value;
        return PostAsync<BattleStateResponse>("battle/start", payload, ct);
    }

    public Task<BattleStopResponse> BattleStopAsync(CancellationToken ct = default) =>
        PostAsync<BattleStopResponse>("battle/stop", new Dictionary<string, object?>(), ct);

    public Task<SimpleActionResponse> BattleMarkAsync(CancellationToken ct = default) =>
        PostAsync<SimpleActionResponse>("battle/mark", new Dictionary<string, object?>(), ct);

    public Task<BattleStateResponse> BattleAssembleAsync(
        string repoRoot,
        string serial,
        string? itemId = null,
        CancellationToken ct = default)
    {
        var payload = new Dictionary<string, object?>
        {
            ["repo"] = repoRoot ?? "",
            ["serial"] = serial
        };
        if (!string.IsNullOrWhiteSpace(itemId)) payload["itemId"] = itemId;
        return PostAsync<BattleStateResponse>("battle/assemble", payload, ct);
    }

    public Task<BattleStateResponse> BattleAutoRunStartAsync(
        string repoRoot,
        string serial,
        List<string>? itemIds = null,
        double? fps = null,
        double? duration = null,
        bool? autoSkillCasts = null,
        bool reenterAfterLast = true,
        CancellationToken ct = default)
    {
        var payload = new Dictionary<string, object?>
        {
            ["repo"] = repoRoot ?? "",
            ["serial"] = serial,
            ["reenterAfterLast"] = reenterAfterLast
        };
        if (itemIds is { Count: > 0 }) payload["itemIds"] = itemIds;
        if (fps.HasValue) payload["fps"] = fps.Value;
        if (duration.HasValue) payload["duration"] = duration.Value;
        if (autoSkillCasts.HasValue) payload["autoSkillCasts"] = autoSkillCasts.Value;
        return PostAsync<BattleStateResponse>("battle/autorun/start", payload, ct);
    }

    public Task<BattleStopResponse> BattleAutoRunStopAsync(CancellationToken ct = default) =>
        PostAsync<BattleStopResponse>("battle/autorun/stop", new Dictionary<string, object?>(), ct);

    public Task<BattleStateResponse> BattleDeleteAsync(
        string repoRoot,
        string sampleId,
        string? itemId = null,
        CancellationToken ct = default)
    {
        var payload = new Dictionary<string, object?>
        {
            ["repo"] = repoRoot ?? "",
            ["sampleId"] = sampleId
        };
        if (!string.IsNullOrWhiteSpace(itemId)) payload["itemId"] = itemId;
        return PostAsync<BattleStateResponse>("battle/delete", payload, ct);
    }

    public Task<BattleStateResponse> BattleUpdatePlanAsync(
        string repoRoot,
        string? datasetRoot = null,
        string? server = null,
        string? language = null,
        bool? autoSkillCasts = null,
        Dictionary<string, object?>? upsertItem = null,
        CancellationToken ct = default)
    {
        var payload = new Dictionary<string, object?>
        {
            ["repo"] = repoRoot ?? ""
        };
        if (datasetRoot is not null) payload["datasetRoot"] = datasetRoot;
        if (server is not null) payload["server"] = server;
        if (language is not null) payload["language"] = language;
        if (autoSkillCasts.HasValue) payload["autoSkillCasts"] = autoSkillCasts.Value;
        if (upsertItem is not null) payload["upsertItem"] = upsertItem;
        return PostAsync<BattleStateResponse>("battle/plan", payload, ct);
    }

    private Uri BuildUri(string relativePath, Dictionary<string, string>? query)
    {
        var baseStr = BaseUri.ToString().TrimEnd('/');
        var pathStr = relativePath.TrimStart('/');
        var sb = new StringBuilder($"{baseStr}/{pathStr}");
        if (query is { Count: > 0 })
        {
            sb.Append('?');
            var first = true;
            foreach (var (k, v) in query)
            {
                if (!first) sb.Append('&');
                first = false;
                sb.Append(Uri.EscapeDataString(k));
                sb.Append('=');
                sb.Append(Uri.EscapeDataString(v ?? ""));
            }
        }
        return new Uri(sb.ToString());
    }

    private async Task<T> GetAsync<T>(string path, Dictionary<string, string>? query, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Get, BuildUri(path, query));
        return await SendAsync<T>(req, ct).ConfigureAwait(false);
    }

    private async Task<T> PostAsync<T>(string path, object body, CancellationToken ct)
    {
        var json = JsonSerializer.Serialize(body, JsonOptions);
        using var req = new HttpRequestMessage(HttpMethod.Post, BuildUri(path, null))
        {
            Content = new StringContent(json, Encoding.UTF8, "application/json")
        };
        req.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        return await SendAsync<T>(req, ct).ConfigureAwait(false);
    }

    private async Task<T> SendAsync<T>(HttpRequestMessage req, CancellationToken ct)
    {
        HttpResponseMessage resp;
        string body;
        try
        {
            resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            body = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            throw new BackendClientException($"无法连接本地后端：{ex.Message}", ex);
        }

        if (!resp.IsSuccessStatusCode)
        {
            try
            {
                using var doc = JsonDocument.Parse(body);
                if (doc.RootElement.TryGetProperty("error", out var errProp) && errProp.ValueKind == JsonValueKind.String)
                {
                    var errText = errProp.GetString();
                    if (!string.IsNullOrWhiteSpace(errText))
                    {
                        throw new BackendClientException(errText);
                    }
                }
            }
            catch (BackendClientException)
            {
                throw;
            }
            catch
            {
                // fall through to generic status error
            }
            throw new BackendClientException($"HTTP {(int)resp.StatusCode}");
        }

        try
        {
            var decoded = JsonSerializer.Deserialize<T>(body, JsonOptions);
            if (decoded is null)
            {
                throw new BackendClientException("后端返回空数据");
            }
            return decoded;
        }
        catch (BackendClientException)
        {
            throw;
        }
        catch (Exception ex)
        {
            throw new BackendClientException($"解析返回失败：{ex.Message}", ex);
        }
    }
}
