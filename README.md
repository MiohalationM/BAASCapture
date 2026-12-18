# BAAS Capture

面向 `blue_archive_auto_script`（BAAS）贡献者的本地无损模板采集与审计工具：**共享跨平台 Python 引擎 + 12 工具 stdio MCP Server + 内置便携 Agent Skill + macOS 原生 SwiftUI / Windows 11 原生云母（Mica/Acrylic）悬浮面板**。

## 核心能力（v0.6）

- **零硬编码、开箱即用**：
  - 自动探测本机 `blue_archive_auto_script` 仓库，支持**直接将仓库或 worktree 文件夹拖入悬浮窗切换**，并在设置页提供最近仓库快速切换。
  - 自动发现带 `cv2` + `numpy` 的 Python（优先顺序：设置指定 → `BAAS_CAPTURE_PYTHON` → BAAS 仓库自带 `.venv` → 独立应用 venv → BAAS Runtime / Conda / pyenv / Homebrew）；若缺少依赖，面板提供一键复制建环境命令与选择 Python 入口。
  - 自动发现跨平台 `adb`（设置指定 → `BAAS_CAPTURE_ADB` → `PATH` → `ANDROID_HOME` → 仓库内置 → Homebrew / MuMu / LDPlayer / BlueStacks / Nox），并支持自定义 ADB 路径。
  - 支持可选仓库级 `.baas-capture-guides.json`（位于 BAAS 仓库根目录），可为新活动/模块提供默认采集引导而无需修改本应用。
- **低延迟无损采集**：优先走未压缩 `adb exec-out screencap` 原始帧缓冲（异常自动回退 `screencap -p`），结合无损 PNG Level 1 与按需大图渲染；支持任意 ADB 设备与断线一键重连。
- **实时联动 BAAS 5 服审计**：AST 扫描本地 `x_y_range/`，准确列出各服模板缺失、尺寸偏差与命名违规，点击直达采集。
- **大图检视器（Loupe）开发者工具**：
  - 实时 `1280×720` 十字准星与原始像素 `RGB(r, g, b)` 吸色（单击复制坐标，`⌥+单击` 复制 RGB）
  - 内置可切换拖拽/微调裁剪框，支持离线直接写入模板并同步 `x_y_range/*.py`
- **便携 MCP 与 Agent Skill 闭环**：
  - 设置页生成**不绑定 `--repo` 的通用 MCP JSON 与 Claude CLI 注册命令**：一次配置即可在任意 BAAS fork / worktree 间复用（AI 可显式传 `repo`，省略时自动跟随 HUD 当前打开的仓库）。
  - `skills/baas-capture/SKILL.md` 随 App 打包，可一键复制或打开目录自行安装到你的 AI 工具。
  - `backend/mcp_server.py` 暴露完整 12 工具闭环：`baas_audit_repo`、`baas_list_tasks`、`baas_push_capture_plan`、`baas_clear_plan`、`baas_switch_hud`、`baas_get_session`、`baas_render_contact_sheet`、`baas_clear_capture`、`baas_suggest_crop`、`baas_apply_and_verify`、`baas_git_status`、`baas_git_checkout`。

## 快速开始

1. **安装或本地构建** `BAAS Capture.app`（见下方构建命令）。
2. **绑定 BAAS 仓库**：首次启动若未自动发现，直接将你的 `blue_archive_auto_script` 文件夹拖入悬浮窗即可。
3. **可选：接入 AI 编程工具**：
   - 打开悬浮窗右上角 **设置** → 点击 **复制 MCP JSON**（或 **Claude CLI**）粘贴到你的 AI 客户端配置中。
   - 点击 **复制 Skill** 或 **Skill 目录**，按你的客户端习惯安装 `baas-capture/SKILL.md`。
   - 需要 AI 辅助编排、裁切与校验时，点击底栏 **提示词** 复制带当前上下文的指令发给 AI 即可。

## 全局快捷键

- `⌥⇧S` / `Alt+Shift+S`：拍摄当前项并自动推进下一步
- `⌥⇧R` / `Alt+Shift+R`：撤回并重拍上一张
- `⌥⇧N` / `⌥⇧P`（Windows：`Alt+Shift+N` / `Alt+Shift+P`）：跳过 / 上一项
- `⌥⇧V` / `Alt+Shift+V`：展开 / 收起 `640×360` 大图检视
- `⌥⇧H` / `Alt+Shift+H`：显隐悬浮窗

## 目录结构

- `backend/` — 跨平台共享 Python 本地引擎与 stdio MCP Server（macOS / Windows / Linux 通用）
- `macos/` — macOS 原生 SwiftPM 工程（`BAASCaptureCore` + `BAASCapture` + `BAASCaptureCoreTests`）
- `windows/` — Windows 11 原生 .NET 8 WPF + DWM Mica/Acrylic 工程（`BAASCapture.Core` + `BAASCapture` + `BAASCapture.Core.Tests`）
- `skills/baas-capture/` — 便携式 Agent Skill 规范文档
- `docs/windows-native-shell.md` — Windows 11 原生云母（Mica/Acrylic）薄壳架构文档

## 本地构建与测试

```bash
# 运行共享后端与 MCP 单测（可选设置 BAAS_TEST_REPO=/path/to/blue_archive_auto_script 跑实仓验证）
python3 -m unittest discover -s backend/tests -v

# macOS：构建并签名 App Bundle（产物位于 dist/BAAS Capture.app）
./macos/scripts/build-app.sh
```

```powershell
# Windows 11：运行后端与 .NET 单测并打包便携版（产物位于 dist\BAAS Capture\BAASCapture.exe）
.\windows\scripts\build-app.ps1
```
