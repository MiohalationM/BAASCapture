# BAAS Capture

面向 `blue_archive_auto_script`（BAAS）的轻量本地无损模板采集与审计工作台：**共享跨平台 Python 引擎 + stdio MCP Server + macOS 原生 SwiftUI 悬浮采集面板**。

## 核心能力（v0.2）

- **不绑定单一模拟器**：顶部显眼设备选择器，支持自动扫描与手动 `host:port` 连接（USB 真机、MuMu、雷电、BlueStacks、Nox 等），轻量单命令心跳体检 `1280×720` 与 `pointer_location=0`（零 `dumpsys` 轮询负担）。
- **实时联动 BAAS 5 服缺口**：直接 AST 扫描本地 `blue_archive_auto_script` 的 `x_y_range/`，自动列出各服模板缺失、下划线违规与尺寸偏差，点击缺口直达采集。
- **原生深浅色 + 磨砂毛玻璃 + 离焦微透 + 迷你条**：支持跟随系统 / 浅色 / 深色外观，实色或原生 `NSVisualEffectView` 毛玻璃背板，可选鼠标移开自动半透（移回 100% 清晰），支持一键折叠为迷你采集条。
- **不抢焦点的全局快捷键 + 真实相机快门音**：
  - `⌥⇧S`：无损 `adb exec-out screencap -p` 拍摄当前项（macOS 原生 `Screen Capture.aif` 快门音 + 自动打勾推进下一步）
  - `⌥⇧R`：撤回并重拍上一张
  - `⌥⇧N` / `⌥⇧P`：跳过 / 回到上一项
  - `⌥⇧V`：展开 / 收起 `640×360` 高清大图检视（`Esc` 关闭）
  - `⌥⇧H`：隐藏 / 唤出悬浮窗
- **MCP AI 编排闭环（`backend/mcp_server.py`）**：
  - `baas_audit_repo` / `baas_list_tasks`：读取 BAAS 5 服缺口与任务状态
  - `baas_push_capture_plan`：由 AI 读完源码后动态推送定制采集顺序与中文操作指引到悬浮窗
  - `baas_get_session` / `baas_suggest_crop` / `baas_apply_and_verify`：读取无损原图、逐像素轮廓算 1–2px 紧贴框、落盘并跑 BAAS 真实 `core.image.compare_image` 正负样本校验

## 本地构建与测试

```bash
# 运行共享后端与 MCP 单测（使用含 OpenCV 的 Python 环境）
python3 -m unittest discover -s backend/tests -v

# 构建并签名 macOS App Bundle
./macos/scripts/build-app.sh
```

构建产物位于 `dist/BAAS Capture.app`。所有数据仅在本机回环运行，不上传任何数据。
