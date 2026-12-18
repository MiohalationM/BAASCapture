<div align="center">

<img src="docs/screenshots/app-icon.png" width="84" height="84" alt="BAAS Capture Logo" />

# BAAS Capture

**人管操作，AI 管像素。**

面向 `blue_archive_auto_script`（BAAS）贡献者的本地无损模板采集、5 服审计与 AI 协同套件。

<sub>非抢焦点原生悬浮窗 · `1280×720` 原始帧无损直采 · 5 服 AST 实时审计 · 免 `--repo` 便携 MCP &amp; Skill</sub>

<p>
  <a href="macos/"><img src="https://img.shields.io/badge/macOS-14%2B%20SwiftUI-111827?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ SwiftUI" /></a>
  <a href="windows/"><img src="https://img.shields.io/badge/Windows%2011-.NET%208%20Mica-0B6FE0?style=flat-square&logo=windows&logoColor=white" alt="Windows 11 .NET 8 Mica" /></a>
  <a href="backend/"><img src="https://img.shields.io/badge/Engine-Python%20%2B%20OpenCV-3776AB?style=flat-square&logo=python&logoColor=white" alt="Python + OpenCV" /></a>
  <a href="skills/baas-capture/SKILL.md"><img src="https://img.shields.io/badge/MCP-12%20Tools%20%2B%20Skill-138A4B?style=flat-square" alt="MCP 12 Tools + Skill" /></a>
</p>

<p>
  <a href="#核心能力">核心能力</a> ·
  <a href="#界面与工作流">界面与工作流</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#平台支持与快捷键">平台支持</a> ·
  <a href="#本地构建与测试">本地构建</a> ·
  <a href="#文档与说明">文档与说明</a>
</p>

<br />

<a href="docs/screenshots/hero-dark.png">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
    <img src="docs/screenshots/hero-light.png" alt="BAAS Capture 主悬浮采集窗、640x360 无损大图检视器与 5 服模板审计" width="100%" />
  </picture>
</a>

<sub>主悬浮采集窗（非抢焦点） · <code>640×360</code> 无损大图检视器（实时坐标 / RGB 吸色） · 5 服模板缺口审计（随 GitHub 浅/深色自动切换）</sub>

</div>

---

## 核心能力

> 录屏截图容易压画质失真，全自动脚本又怕误点消耗总力战票券或青辉石——BAAS Capture 让开发者零负担手动切界面，把缺口审计、紧裁切与真实 `compare_image` 校验交给本地引擎与 AI。

围绕 `blue_archive_auto_script/AGENTS.md` 的图像模板规范设计，所有原生采集会话保存在系统应用数据目录，**零污染 BAAS Git 工作区**；双端薄壳共享同一套零外部框架依赖的 Python 引擎与 MCP 服务。

<table>
  <tr>
    <td width="50%" valign="top">
      <h4>原生薄壳 · 零抢焦点与极速启动</h4>
      <p>macOS 原生 <b>SwiftUI <code>NSPanel</code></b> + Carbon 全局热键（免辅助功能权限）；Windows 11 原生 <b>.NET 8 WPF</b> + DWM Mica / Acrylic + <code>WS_EX_NOACTIVATE</code>。懒加载 OpenCV + PNG <code>IHDR</code> 26 字节读头，首屏渲染约 <b>70 ms</b>，退出自动回收后端进程。</p>
    </td>
    <td width="50%" valign="top">
      <h4>无损 1280×720 原始帧直采</h4>
      <p>优先走未压缩 <code>adb exec-out screencap</code> 原始帧缓冲（异常自动回退 <code>screencap -p</code>），PNG Level 1 瞬时落盘。实时检查分辨率、<code>pointer_location=0</code>、暗幕遮罩与重复帧，支持任意 USB / TCP ADB 设备。</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h4>5 服 AST 审计与离线吸色裁剪</h4>
      <p>零代码执行 AST 扫描 <code>CN</code> / <code>JP</code> / <code>Global_en-us</code> / <code>Global_zh-tw</code> / <code>Global_ko-kr</code> 缺口、尺寸偏差与下划线命名违规。<code>640×360</code> 大图检视器支持实时 <code>1280×720</code> 坐标与 <code>RGB</code> 吸色，可离线拖拽微调裁剪框并原子同步 <code>x_y_range/*.py</code>。</p>
    </td>
    <td width="50%" valign="top">
      <h4>免 <code>--repo</code> 便携 MCP + Agent Skill</h4>
      <p>内置零依赖 stdio MCP Server（12 工具）与随包分发的 <code>SKILL.md</code>，<b>不绑定固定仓库路径</b>，自动跟随当前工作区或 HUD 打开的 fork / worktree；自动探测仓库自带 <code>.venv</code> 与各模拟器 <code>adb</code>，拖入文件夹即切换。</p>
    </td>
  </tr>
</table>

---

## 界面与工作流

首次启动支持直接**将任意 `blue_archive_auto_script` 仓库或 Git worktree 文件夹拖入悬浮窗**绑定；设置页集中提供外观材质、全局热键（自动检测系统占用冲突）、Python / ADB 自动发现状态以及一键复制通用 MCP JSON / Claude CLI / Skill 文档。

<div align="center">

<a href="docs/screenshots/setup-dark.png">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/setup-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/setup-light.png" />
    <img src="docs/screenshots/setup-light.png" alt="BAAS Capture 双卡片首次引导与设置、热键及便携 MCP 配置" width="100%" />
  </picture>
</a>

<sub>左：双卡片首次引导（拖拽切换仓库与最近历史） · 右：浅/深色外观、全局热键录制、便携 MCP/Skill 与环境自动探测</sub>

</div>

<br />

### 人机协同闭环

```mermaid
flowchart LR
    H["开发者（模拟器 + 悬浮窗）"] -->|"全局热键无损拍图"| E["共享 Python 引擎<br/>ADB 帧缓冲 · PNG IHDR 审计 · compare_image"]
    E -->|"1:1 聚焦预览 / 暗幕质检"| H
    A["AI 编程助手<br/>Claude Code · Cursor · Codex · Antigravity"] -->|"stdio MCP (12 Tools) + SKILL.md"| E
    E -->|"审图接触表 · 1-2px 紧裁建议 · 交叉校验报告"| A
    E -->|"写入 3 通道 BGR PNG + 同步 x_y_range"| R["blue_archive_auto_script 仓库"]
```

---

## 快速开始

### 1. 启动并绑定 BAAS 仓库
- 按下方 [本地构建与测试](#本地构建与测试) 构建对应平台版本（macOS `BAAS Capture.app` / Windows 11 `BAASCapture.exe`）。
- 启动后会自动探测常见开发目录下的 `blue_archive_auto_script`；若未命中，**直接将仓库或 worktree 文件夹拖入悬浮窗**即可切换。

### 2. 连接模拟器并开始无损采集
- 打开任意模拟器（MuMu / 雷电 / 蓝叠 / 夜神）或连接真机，点击顶栏设备下拉框即可自动探测本机端口，或手动输入 `host:port` 连接。
- 切到目标游戏界面后按 `⌥⇧S`（Windows：`Alt+Shift+S`）即可无损拍图并自动推进到下一项；带风险的弹窗项会以 **`拍完点取消`** 或 **`需消耗票券`** 醒目标注。

### 3. 可选：接入 AI 编程工具（MCP + Agent Skill）
- 点击右上角 **设置**：
  - 点击 **复制 MCP JSON**（通用客户端）或 **Claude CLI**（`claude mcp add` 一行命令），粘贴到你的 AI 工具配置中即可。
  - 点击 **复制 Skill** 或 **Skill 目录**，按你的客户端习惯安装 [skills/baas-capture/SKILL.md](skills/baas-capture/SKILL.md)。
- 一组图拍完后，点底栏 **提示词** 复制带当前仓库路径、分支与原图目录的指令发给 AI，即可自动完成接触表审图、紧裁切、真实 `compare_image` 交叉验证与 PR 草稿整理。

<details>
<summary><b>首次运行与环境排障（画面参数 / 缺少 OpenCV / ADB 探测 / 系统提示）</b></summary>

- **BAAS 推荐画面设置**：模拟器分辨率锁定横屏 `1280×720`；游戏内使用 **兼容渲染模式**、开启后处理与抗锯齿、关闭战斗黑边（Battle Letterbox）；确保 Android `pointer_location=0`（设备弹窗支持一键关闭）。
- **本机无 OpenCV Python 环境**：后端会自动依次探测 `手动指定 → BAAS_CAPTURE_PYTHON → BAAS 仓库 .venv/venv → 应用独立 venv → Conda / pyenv / Homebrew`。若均未命中，错误页可直接点 **「复制建环境命令」** 创建独立轻量环境（仅安装 `opencv-python-headless` 与 `numpy`），执行完点重试即自动识别。
- **ADB 自动发现与手动覆盖**：支持按 `手动指定 → BAAS_CAPTURE_ADB → PATH → ANDROID_HOME → 仓库内置 → Homebrew / MuMu / 雷电 / 蓝叠 / 夜神` 自动查找；也可在设置页手动指定 `adb` 路径。
- **macOS 首次运行**：本地 ad-hoc 签名构建无需辅助功能权限（Carbon 热键原生免授权）；如通过压缩包分发遇到 Gatekeeper 拦截，在「系统设置 → 隐私与安全性」点 **仍要打开** 即可。

</details>

<details>
<summary><b>便携 MCP 配置示例与 12 个工具清单</b></summary>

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

仓库路径按以下顺序动态解析：`工具参数 repo` → `--repo` → `BAAS_REPO_ROOT` → HUD 当前活跃仓库（`config.json`）→ 当前工作目录。

| 阶段 | MCP 工具 | 作用 |
| :--- | :--- | :--- |
| **审计与分支** | `baas_audit_repo` / `baas_list_tasks` | 扫描 5 服模板缺口、读取模块坐标与参考图 |
| | `baas_git_status` / `baas_git_checkout` | 检查工作区干净状态并安全切换/新建特性分支 |
| **编排与遥控** | `baas_push_capture_plan` / `baas_clear_plan` | 推送自定义采集顺序、分组与中文说明到实时 HUD |
| | `baas_switch_hud` | 同步切换 HUD 仓库/worktree、区服、模块或筛选态 |
| **审图与重拍** | `baas_get_session` / `baas_render_contact_sheet` | 读取会话原图与质检结果，拼出单张审图接触表 |
| | `baas_clear_capture` | 清除不合格帧并自动将 HUD 聚焦到该项待重拍 |
| **裁切与校验** | `baas_suggest_crop` / `baas_apply_and_verify` | 计算 1–2px 紧边界框、写入 3 通道 BGR PNG、同步 `x_y_range` 并跑真实 `compare_image` 交叉校验 |

</details>

---

## 平台支持与快捷键

| 端侧 | 技术栈与原生特性 | 状态 |
| :--- | :--- | :---: |
| **macOS**（`14.0+`） | SwiftPM SwiftUI + `NSPanel` 非抢焦点 + `NSVisualEffectView` 毛玻璃 + Carbon 全局热键 | ✅ 实机验证 |
| **Windows 11** | .NET 8 WPF + DWM Mica / Acrylic + `WS_EX_NOACTIVATE` + Win32 `RegisterHotKey` + Job Object | ✅ 实机验证 |
| **共享引擎 & MCP** | Python 3.9+ 标准库 `ThreadingHTTPServer` + 零依赖 stdio MCP + OpenCV / NumPy（macOS / Win / Linux） | ✅ 跨平台验证 |

> [!TIP]
> **仓库级自定义采集引导**：如需为新活动或特殊模块补充默认引导文案，可在 `blue_archive_auto_script` 根目录放置可选 `.baas-capture-guides.json`（优先级：`内置 guides.json < 仓库 .baas-capture-guides.json < MCP 动态编排`），无需修改本应用。

> [!NOTE]
> **模板合规保证**：本工具仅读取/写入开发者指定的本地 BAAS 仓库模板与 `x_y_range/*.py`，所有临时原图、预览图与编排计划均独立存于系统应用数据目录，不会把杂项文件写进 BAAS 仓库；写入模板强制校验 3 通道 BGR、无下划线命名与像素宽高完全一致。

### 全局快捷键

所有热键均可在设置页自定义，注册被其他软件占用时会在底栏明确提示具体冲突键位：

| 动作 | macOS | Windows |
| :--- | :---: | :---: |
| 拍摄当前项并自动推进下一步 | `⌥⇧S` | `Alt+Shift+S` |
| 撤回并重拍上一张 | `⌥⇧R` | `Alt+Shift+R` |
| 跳过 / 回到上一项 | `⌥⇧N` / `⌥⇧P` | `Alt+Shift+N` / `Alt+Shift+P` |
| 展开 / 收起 `640×360` 大图检视 | `⌥⇧V` | `Alt+Shift+V` |
| 隐藏 / 唤出悬浮窗 | `⌥⇧H` | `Alt+Shift+H` |

---

## 本地构建与测试

```bash
# 共享后端与 MCP 单元测试（可选设置 BAAS_TEST_REPO=/path/to/blue_archive_auto_script 跑实仓 compare_image 校验）
python3 -m unittest discover -s backend/tests -v

# macOS：运行 Swift 单测、构建 Release、打包后端与 Skill 并 ad-hoc 签名（产物：dist/BAAS Capture.app）
./macos/scripts/build-app.sh
```

```powershell
# Windows 11：运行后端与 .NET 单测并打包便携版（产物：dist\BAAS Capture\BAASCapture.exe）
.\windows\scripts\build-app.ps1
```

<details>
<summary><b>展开查看仓库目录结构</b></summary>

```text
BAASCapture/
├── backend/                     # 跨平台共享 Python 本地引擎 + stdio MCP Server（macOS / Windows / Linux）
│   ├── server.py                # 零外部框架依赖 ThreadingHTTPServer + --parent-pid 看门狗
│   ├── mcp_server.py            # 零依赖 JSON-RPC 2.0 stdio MCP Server（12 工具）
│   ├── adb_manager.py           # 跨平台 ADB 自动发现 + 原始帧缓冲极速无损截屏
│   ├── baas_scanner.py          # AST 安全扫描 + PNG IHDR 快速读头 + x_y_range 原子更新
│   ├── image_ops.py             # 质检、紧裁建议、审图接触表与真实 BAAS compare_image 校验
│   └── tests/                   # 跨平台共享后端与 MCP 单元测试
├── macos/                       # macOS 14+ 原生 SwiftPM 工程（BAASCaptureCore + BAASCapture + Tests）
├── windows/                     # Windows 11 原生 .NET 8 WPF + Mica/Acrylic 工程（Core + App + Tests）
├── skills/baas-capture/         # 随包分发的便携 Agent Skill 规范（SKILL.md）
└── docs/                        # 自适应主题界面图与 Windows 原生壳架构文档
```

</details>

---

## 文档与说明

| 分类 | 文档入口 |
| :--- | :--- |
| **AI 工作流规范** | [`Agent Skill 规范 (SKILL.md)`](skills/baas-capture/SKILL.md) |
| **共享引擎接口** | [`跨平台 HTTP 后端文档 (backend/README.md)`](backend/README.md) |
| **原生壳架构** | [`Windows 11 原生云母壳架构 (docs/windows-native-shell.md)`](docs/windows-native-shell.md) |

### 致谢与声明

- 面向开源项目 [`pur1fying/blue_archive_auto_script`](https://github.com/pur1fying/blue_archive_auto_script) 的图像模板贡献与维护场景构建，为独立社区辅助工具，与游戏官方及上游仓库无隶属关系。
- 仅通过标准 ADB 接口采集本机画面并辅助开发者校验本地开源代码仓的图像模板，不修改任何游戏客户端文件。
