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
            1. 如我明确允许设备输入，先用 `baas_run_capture_program` 演练点击、等待和截图步骤。演练通过后仍需显式确认，才可执行真实输入。
            2. 调用 `baas_render_contact_sheet` 检查已拍原图质量；若有暗幕或界面有误，调用 `baas_clear_capture` 让我重拍。
            3. 确认无误后，调用 `baas_suggest_crop` 结合视觉把关精确裁切 1–2px 边距，并排查跨界面按钮/前缀误匹配。
            4. 检查 `baas_git_status` 确保处于独立分支后，调用 `baas_apply_and_verify` 写入模板、同步 `x_y_range` 并跑真实 `compare_image` 交叉校验。
            5. 输出对比图、校验得分表与 PR 草稿供我确认。
            """;
    }
}
