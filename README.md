# BAAS Capture

面向 `blue_archive_auto_script`（BAAS）的本地无损模板采集与审计工具：**共享跨平台 Python 引擎 + stdio MCP Server + macOS 原生 SwiftUI 悬浮面板**。

## 核心能力（v0.4）

- **低延迟无损采集**：优先走未压缩 `adb exec-out screencap` 原始帧缓冲（自动回退 `screencap -p`），结合快速无损 PNG Level 1 与按需大图渲染，大幅缩短单次抓拍耗时；支持任意 ADB 设备（USB 真机与各类模拟器）。
- **实时联动 BAAS 5 服审计**：AST 扫描本地 `x_y_range/`，准确统计缺失、尺寸偏差与下划线命名违规，点击缺口项直接切入采集。
- **原生深浅色 + 磨砂毛玻璃 + 迷你条**：支持跟随系统 / 浅色 / 深色外观、实色与 `NSVisualEffectView` 毛玻璃材质、失焦自动淡化与一键折叠迷你条。
- **不抢焦点的全局快捷键与机械快门音**：
  - `⌥⇧S`：拍摄当前项并推进下一步
  - `⌥⇧R`：撤回并重拍上一张
  - `⌥⇧N` / `⌥⇧P`：跳过 / 上一项
  - `⌥⇧V`：展开 / 收起 `640×360` 大图检视
  - `⌥⇧H`：显隐悬浮窗
- **MCP 双向编排（`backend/mcp_server.py`）**：提供 `baas_audit_repo`、`baas_list_tasks`、`baas_push_capture_plan`、`baas_switch_hud`、`baas_get_session`、`baas_suggest_crop`、`baas_apply_and_verify`、`baas_git_status`、`baas_git_checkout`。

## 本地构建与测试

```bash
# 运行共享后端与 MCP 单测
python3 -m unittest discover -s backend/tests -v

# 构建并签名 macOS App Bundle
./macos/scripts/build-app.sh
```

构建产物位于 `dist/BAAS Capture.app`。
