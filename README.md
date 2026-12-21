<div align="center">

<img src="docs/screenshots/app-icon.png" alt="BAAS Capture Icon" width="88" height="88" />

# BAAS Capture

**面向 `blue_archive_auto_script`（BAAS）贡献者的本地无损模板采集、5 服审计与 AI 协同工具**

[![macOS](https://img.shields.io/badge/macOS-14%2B%20SwiftUI-111827?style=flat-square&logo=apple&logoColor=white)](macos/)
[![Windows](https://img.shields.io/badge/Windows%2011-.NET%208%20Mica-0B6FE0?style=flat-square&logo=windows&logoColor=white)](windows/)
[![Backend](https://img.shields.io/badge/Backend-Python%20%2B%20OpenCV-3776AB?style=flat-square&logo=python&logoColor=white)](backend/)
[![MCP](https://img.shields.io/badge/MCP-12%20Tools%20%2B%20Skill-138A4B?style=flat-square)](skills/baas-capture/SKILL.md)

[核心能力](#核心能力) · [人机协同工作流](#人机协同工作流) · [快速开始](#快速开始) · [快捷键](#全局快捷键) · [仓库结构](#仓库结构) · [本地构建](#本地构建与测试)

<br />

<a href="docs/screenshots/hero-dark.png">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
    <img src="docs/screenshots/hero-light.png" alt="BAAS Capture 主悬浮窗、大图检视器与 5 服模板审计界面" width="100%" />
  </picture>
</a>

<sub>主悬浮采集窗（非抢焦点） · <code>640×360</code> 无损大图检视器（实时坐标与 RGB 吸色） · 5 服模板缺口审计</sub>

</div>

---

## 核心能力

| 模块 | 说明 |
| --- | --- |
| **原生薄壳 · 零抢焦点** | macOS 原生 SwiftUI `NSPanel` + Carbon 全局热键（免辅助功能权限）；Windows 11 原生 .NET 8 WPF + DWM Mica / Acrylic + `WS_EX_NOACTIVATE` + Win32 `RegisterHotKey`。点击与热键不抢模拟器焦点。 |
| **极速冷启动 · 零残留** | 懒加载 OpenCV + 后台预热 + 26 字节 PNG `IHDR` 快速读头，首屏渲染 `~70ms`；内置 `--parent-pid` 看门狗 / Windows Job Object，壳层退出时后端自动清理。 |
| **真正无损 `1280×720` BGR** | 优先走未压缩 `adb exec-out screencap` 原始帧缓冲（异常自动回退 `screencap -p`），无损 PNG 落盘后显示拍摄耗时；自动校验分辨率、`pointer_location=0`、暗幕遮罩与重复帧。 |
| **采集流程自动收敛** | 启动后自动探测恢复的 ADB 设备，发现指针坐标层会自动关闭；拍摄成功后自动前进，质检错误停留在当前项等待重拍，全部完成后自动启动模块校验。 |
| **5 服实时 AST 审计** | 直接解析本地 `src/images/*/x_y_range/*.py`（零代码执行），标出 `CN` / `JP` / `Global_en-us` / `Global_zh-tw` / `Global_ko-kr` 缺失、尺寸偏差与下划线命名违规，点击直达拍摄。 |
| **大图检视 · 吸色与离线裁剪** | 展开 `640×360` 检视窗即支持 `1280×720` 十字准星与原始像素 `RGB` 吸色（单击复制坐标，`⌥/Alt+单击` 复制 RGB），内置拖拽微调裁剪框可直接落盘并原子同步 `x_y_range/*.py`。 |
| **零硬编码 · 跨环境自动发现** | 拖拽任意 `blue_archive_auto_script` 仓库或 Git worktree 即可切换；自动探测仓库 `.venv` / Conda / pyenv / Homebrew Python 与跨平台 `adb`（PATH / Android SDK / MuMu / 雷电 / 蓝叠 / 夜神）。 |
| **仓库级扩展引导** | 在任意 BAAS 仓库根目录放置可选 `.baas-capture-guides.json`，即可为新活动/模块覆盖默认拍摄说明，无需修改本应用。 |

---

## 人机协同工作流

人负责在模拟器里安全点界面（避免 AI 误点消耗总力战票券或青辉石），AI 负责缺口审计、编排拍摄顺序、精确裁切、调用真实 BAAS `core.image.compare_image` 交叉验证与整理 PR：

```mermaid
flowchart LR
    H["开发者（模拟器 + 悬浮窗）"] -->|"全局热键无损拍图"| E["共享 Python 引擎<br/>ADB 帧缓冲 · PNG IHDR 审计 · compare_image"]
    E -->|"实时预览 / 质检 / 缩略图"| H
    A["AI 编程助手<br/>Claude Code · Cursor · Codex · Antigravity"] -->|"stdio MCP (12 Tools) + SKILL.md"| E
    E -->|"接触表 · 1-2px 紧裁建议 · 校验报告"| A
    E -->|"写入无损 BGR PNG + 同步 x_y_range"| R["blue_archive_auto_script 仓库"]
```

---

## 快速开始

<div align="center">

<a href="docs/screenshots/setup-dark.png">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/setup-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/setup-light.png" />
    <img src="docs/screenshots/setup-light.png" alt="BAAS Capture 首次引导与设置、热键及便携 MCP 配置界面" width="100%" />
  </picture>
</a>

<sub>双卡片首次引导（拖拽切换仓库 / worktree） · 原生外观与全局热键 · 免 <code>--repo</code> 通用 MCP 与 Skill 配置</sub>

</div>

<br />

### 1. 启动并绑定仓库
- **macOS**：构建或打开 `BAAS Capture.app`（支持 macOS 14+）。
- **Windows 11**：构建或打开 `BAASCapture.exe`（支持 Windows 11 原生 Mica / Acrylic）。
- 首次启动会自动探测常见目录下的 `blue_archive_auto_script`；若未命中，**直接将仓库或 worktree 文件夹拖入悬浮窗**即可切换。
- 若本机尚未安装带 OpenCV 的 Python，错误页提供一键**「复制建环境命令」**与手动选择解释器入口。

### 2. 连接模拟器 / 真机
- 启动模拟器（MuMu / 雷电 / 蓝叠 / 夜神或任意 USB / TCP ADB 设备），点击顶栏设备下拉框即可自动探测或手动输入 `host:port` 连接。
- 画面请按 `blue_archive_auto_script/AGENTS.md` 保持 `1280×720` 横屏、兼容渲染模式、关闭 `pointer_location`（设备弹窗支持一键关闭）。

### 3. 连续拍摄与反馈

快门固定在当前任务标题下方。按下后边框变蓝，收到保存和质检结果后，绿色表示通过，橙色表示需要复查，红色表示失败或质检错误。开启系统“减少动态效果”后，仍可查看按钮文字和质检提示。

回看区的毫秒数从应用开始拍摄计到收到保存结果，包含 ADB 取帧和传输、原图与预览写入、质检及本地请求往返。预览随后在后台解码。迷你模式只保留任务、快门和简短反馈，适合连续操作。详见[性能审核与测试范围](docs/capture-performance.md)。

### 4. 可选：接入 AI 编程工具（MCP + Agent Skill）
- 打开悬浮窗右上角 **设置**：
  - 点击 **复制 MCP JSON** 或 **Claude CLI**，粘贴到你的 AI 客户端配置中。配置**不绑定 `--repo`**，一次接入即可在多个 fork / worktree 间复用（工具调用时可显式传 `repo`，省略时自动跟随 HUD 当前打开的仓库）。
  - 点击 **复制 Skill** 或 **Skill 目录**，将内置的 [skills/baas-capture/SKILL.md](skills/baas-capture/SKILL.md) 安装到你的 Agent 环境。
- 拍完一组图后，点底栏 **提示词** 复制附带当前仓库、分支与原图目录的指令发给 AI，即可自动完成审图、紧裁、真实 `compare_image` 校验与 PR 草稿整理。
- 需要自动采集时，可通过 MCP 的 `baas_prepare_capture_script` 获取脚本 brief 和暂存目录，再由目标仓库脚本导航并调用 `baas_import_capture_frames` 导入复核。详见[脚本采集与 PTC 方向](docs/automation-ptc.md)。

<details>
<summary><b>展开查看便携 MCP 配置示例与 12 个工具清单</b></summary>

```json
{
  "mcpServers": {
    "baas-capture": {
      "command": "/path/to/python",
      "args": ["/path/to/BAASCapture/backend/mcp_server.py"]
    }
  }
}
```

| 阶段 | MCP 工具 | 作用 |
| --- | --- | --- |
| 审计与分支 | `baas_audit_repo` / `baas_list_tasks` | 扫描 5 服模板缺口、读取模块坐标与参考图 |
| | `baas_git_status` / `baas_git_checkout` | 检查工作区干净状态并安全切换/新建特性分支 |
| 编排与遥控 | `baas_push_capture_plan` / `baas_clear_plan` | 推送自定义采集顺序、分组与中文说明到实时 HUD |
| | `baas_switch_hud` | 同步切换 HUD 仓库/worktree、区服、模块或筛选态 |
| 审图与重拍 | `baas_get_session` / `baas_render_contact_sheet` | 读取会话原图与质检结果，拼出单张审图接触表 |
| | `baas_clear_capture` | 清除不合格帧并自动将 HUD 聚焦到该项待重拍 |
| 裁切与校验 | `baas_suggest_crop` / `baas_apply_and_verify` | 计算 1–2px 紧边界框、写入 3 通道 BGR PNG、同步 `x_y_range` 并跑真实 `compare_image` 交叉校验 |

</details>

---

## 全局快捷键

所有热键均可在设置页自定义并自动检测系统占用冲突：

| 动作 | macOS | Windows |
| --- | --- | --- |
| 拍摄当前项并自动推进下一步 | `⌥⇧S` | `Alt+Shift+S` |
| 撤回并重拍上一张 | `⌥⇧R` | `Alt+Shift+R` |
| 跳过 / 回到上一项 | `⌥⇧N` / `⌥⇧P` | `Alt+Shift+N` / `Alt+Shift+P` |
| 展开 / 收起 `640×360` 大图检视 | `⌥⇧V` | `Alt+Shift+V` |
| 隐藏 / 唤出悬浮窗 | `⌥⇧H` | `Alt+Shift+H` |

---

## 仓库结构

```text
BAASCapture/
├── backend/                     # 跨平台共享 Python 本地引擎 + stdio MCP Server（macOS / Windows / Linux）
│   ├── server.py                # 零外部框架依赖 ThreadingHTTPServer（接口文档见 backend/README.md）
│   ├── mcp_server.py            # 零依赖 JSON-RPC 2.0 stdio MCP Server（12 工具）
│   ├── adb_manager.py           # 跨平台 ADB 自动发现 + 原始帧缓冲极速无损截屏
│   ├── baas_scanner.py          # AST 安全扫描 + PNG IHDR 快速读头 + x_y_range 原子更新
│   ├── image_ops.py             # 质检、紧裁建议、审图接触表与真实 BAAS compare_image 校验
│   └── tests/                   # 跨平台共享后端与 MCP 单元测试
├── macos/                       # macOS 14+ 原生 SwiftPM 工程（BAASCaptureCore + BAASCapture + Tests）
├── windows/                     # Windows 11 原生 .NET 8 WPF + Mica/Acrylic 工程（Core + App + Tests）
├── skills/baas-capture/         # 随包分发的便携 Agent Skill 规范（SKILL.md）
└── docs/                        # 界面展示图与 Windows 原生壳架构文档
```

---

## 本地构建与测试

### 共享后端单元测试（macOS / Windows / Linux）

```bash
# 可选设置 BAAS_TEST_REPO=/path/to/blue_archive_auto_script 以一并运行实仓 compare_image 校验测试
python3 -m unittest discover -s backend/tests -v
```

### macOS 原生应用（SwiftPM）

```bash
# 运行 Swift 单元测试、构建 Release、打包后端与 Skill 并 ad-hoc 签名
# 产物：dist/BAAS Capture.app
./macos/scripts/build-app.sh
```

### Windows 11 原生应用（.NET 8 WPF）

```powershell
# 运行后端与 .NET 单元测试并打包便携版（架构说明见 docs/windows-native-shell.md）
# 产物：dist\BAAS Capture\BAASCapture.exe
.\windows\scripts\build-app.ps1
```
