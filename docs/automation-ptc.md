# BAAS Capture 自动化与 PTC 方向

## 目标

把一次采集任务组织成一个可检查、受时限控制、可复现的设备流程。模型负责编排步骤，BAAS Capture 负责设备状态、触控输入、截图、质量检查和会话落盘。

DeepSeekHarness 的 PTC 模式把多个工具收敛到一个 `run_code` 入口，由程序在运行时组合生成 SDK 中的工具调用。工具调用仍经过统一的策略、超时和取消链路。参考官方的 [Computer use 指南](https://deepseek-harness.github.io/deepseek-harness/en/guide/computer-use)、[PTC runtime 参考](https://deepseek-harness.github.io/deepseek-harness/en/reference/subsystems/ptc-runtime) 和 [工具目录](https://deepseek-harness.github.io/deepseek-harness/en/reference/tool-catalog)。

## 当前原型

MCP 已提供 `baas_run_capture_program`。它接受一个有上限的声明式步骤列表，当前支持以下动作。

| 动作 | 作用 |
| --- | --- |
| `tap` | 在 1280×720 截图坐标空间发送一次触控 |
| `swipe` | 发送一次受时长限制的滑动 |
| `wait` | 等待设备界面稳定 |
| `capture` | 取一张无损帧，运行质检并写入当前会话 |

最小演练示例

```json
{
  "serial": "127.0.0.1:16384",
  "locale": "Global_zh-tw",
  "module": "total_assault",
  "steps": [
    {"action": "tap", "x": 640, "y": 360},
    {"action": "wait", "ms": 600},
    {"action": "capture", "key": "menu"}
  ]
}
```

默认是演练模式，不会点击设备，也不会写入截图。真实执行必须同时设置 `dryRun=false` 和 `confirmInput=true`。每次运行最多 64 步，最长 120 秒，触控坐标限制在 1280×720 范围内。

## 推荐的安全闭环

1. 读取设备健康状态和当前画面尺寸
2. 生成步骤并先运行演练
3. 由操作者一次性启用输入权限
4. 每次点击后等待并重新取帧
5. 失败时停止流程，不自动跳过质量错误
6. 返回精简摘要，把中间帧留在本地会话目录

游戏内消耗资源的步骤应带有成本标签，并在执行前要求二次确认。设备切换、模块切换和应用退出都应自动撤销输入权限。紧急停止快捷键需要优先于普通步骤。

## 后续实现顺序

第一阶段先加入截图变化检测和 ROI 条件等待，减少固定等待时间。第二阶段在双端 UI 增加自动化开关、演练预览、步骤进度和急停按钮。第三阶段再考虑生成 TypeScript SDK，让外部 Agent 通过单一 `run_code` 入口组合这些受控能力。

当前没有启用任意 TypeScript 或 Python 执行。坐标空间也需要在 MuMu、雷电和 USB 设备上分别校准，确认 Android 旋转状态后再扩大设备支持范围。
