namespace BAASCapture.Core;

/// <summary>
/// Builds concise, ready-to-paste agent prompts binding the current BAAS Capture context to MCP tools.
/// </summary>
public static class WorkflowPromptBuilder
{
    public static string BuildAgentPrompt(
        string locale,
        string module,
        int capturedCount,
        int totalCount,
        string sessionDir,
        string gitBranch,
        string repoRoot = "")
    {
        var repoLine = string.IsNullOrWhiteSpace(repoRoot) ? "" : $"\n- BAAS 仓库：`{repoRoot}`";
        var branchLine = string.IsNullOrWhiteSpace(gitBranch) ? "" : $"\n- 当前 Git 分支：`{gitBranch}`";
        return $"""
            请使用 `baas-capture` MCP（遵循 `baas-capture` Skill 规范）协助处理 BAAS 图像模板任务：
            - 目标：`{locale}` / `{module}`（已采集 {capturedCount}/{totalCount}）{repoLine}
            - 无损原图目录：`{sessionDir}`{branchLine}

            步骤：
            1. 调用 `baas_prepare_capture_script` 获取待采集任务和 staging 目录，在目标 BAAS 仓库编写脚本，复用 `to_main_page()` 与 `co_detect()` 完成导航和到位校验。
            2. 脚本只把无损 1280×720 BGR PNG 写入 staging，不直接修改 `src/images` 或 `x_y_range`，完成后调用 `baas_import_capture_frames`。
            3. 调用 `baas_render_contact_sheet` 检查已拍原图质量；若有暗幕或界面有误，调用 `baas_clear_capture` 让我重拍。
            4. 确认无误后，调用 `baas_suggest_crop` 结合视觉把关精确裁切 1–2px 边距，并排查跨界面按钮/前缀误匹配。
            5. 检查 `baas_git_status` 确保处于独立分支后，调用 `baas_apply_and_verify` 写入模板、同步 `x_y_range` 并跑真实 `compare_image` 交叉校验。
            6. 输出对比图、校验得分表与 PR 草稿供我确认。
            """;
    }
}
