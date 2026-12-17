# BAAS Capture

面向 `blue_archive_auto_script`（BAAS）的本地无损模板采集与审计工具：**共享跨平台 Python 引擎 + 12 工具 stdio MCP Server + 内置便携 Agent Skill + macOS 原生 SwiftUI 悬浮面板**。

## 核心能力（v0.5）

- **低延迟无损采集**：优先走未压缩 `adb exec-out screencap` 原始帧缓冲（异常自动回退 `screencap -p`），结合无损 PNG Level 1 与按需大图渲染；支持任意 ADB 设备与断线一键重连。
- **实时联动 BAAS 5 服审计**：AST 扫描本地 `x_y_range/`，准确列出各服模板缺失、尺寸偏差与命名违规，点击直达采集。
- **大图检视器（Loupe）开发者工具**：
  - 实时 `1280×720` 十字准星与原始像素 `RGB(r, g, b)` 吸色（单击复制坐标，`⌥+单击` 复制 RGB）
  - 内置可切换拖拽/微调裁剪框，支持离线直接写入模板并同步 `x_y_range/*.py`
- **原生外观与防误操作**：支持跟随系统 / 浅色 / 深色外观、实色与 `NSVisualEffectView` 毛玻璃、失焦自动淡化、迷你折叠条与 `2pt` 进度细线；底栏 Git 分支弹窗支持安全切分支与新建分支；顶栏 `MCP` 徽标支持一键清除临时编排。
- **内置便携 Agent Skill + MCP 闭环**：
  - `skills/baas-capture/SKILL.md` 随 App 打包，设置页支持一键复制 Skill 文档、复制带当前上下文的任务提示词、复制 MCP 配置 JSON 或打开 Skill 目录自行安装。
  - `backend/mcp_server.py` 暴露完整 12 工具闭环：`baas_audit_repo`、`baas_list_tasks`、`baas_push_capture_plan`、`baas_clear_plan`、`baas_switch_hud`、`baas_get_session`、`baas_render_contact_sheet`、`baas_clear_capture`、`baas_suggest_crop`、`baas_apply_and_verify`、`baas_git_status`、`baas_git_checkout`。

## 全局快捷键

- `⌥⇧S`：拍摄当前项并自动推进下一步
- `⌥⇧R`：撤回并重拍上一张
- `⌥⇧N` / `⌥⇧P`：跳过 / 上一项
- `⌥⇧V`：展开 / 收起 `640×360` 大图检视
- `⌥⇧H`：显隐悬浮窗

## 目录结构

- `backend/` — 跨平台共享 Python 本地引擎与 stdio MCP Server（macOS / Windows / Linux 通用）
- `macos/` — macOS 原生 SwiftPM 工程（`BAASCaptureCore` + `BAASCapture` + `BAASCaptureCoreTests`）
- `skills/baas-capture/` — 便携式 Agent Skill 规范文档
- `docs/windows-native-shell.md` — Windows 11 原生云母（Mica）薄壳架构规划

## 本地构建与测试

```bash
# 运行共享后端与 MCP 单测
python3 -m unittest discover -s backend/tests -v

# 构建并签名 macOS App Bundle
./macos/scripts/build-app.sh
```

构建产物位于 `dist/BAAS Capture.app`。
