# BAAS Capture 脚本采集与 PTC 方向

## 目标

把一次采集任务组织成一个可检查、受目标项目规则约束、可复现的脚本流程。Agent 负责在目标仓库编写导航脚本，BAAS Capture 负责任务清单、采集暂存、质量检查和会话落盘。

DeepSeekHarness 的 PTC 模式把多个工具收敛到一个 `run_code` 入口，由程序在运行时组合生成 SDK 中的工具调用。工具调用仍经过统一的策略、超时和取消链路。参考官方的 [Computer use 指南](https://deepseek-harness.github.io/deepseek-harness/en/guide/computer-use)、[PTC runtime 参考](https://deepseek-harness.github.io/deepseek-harness/en/reference/subsystems/ptc-runtime) 和 [工具目录](https://deepseek-harness.github.io/deepseek-harness/en/reference/tool-catalog)。

## 当前桥接

MCP 已提供 `baas_prepare_capture_script` 和 `baas_import_capture_frames`。

`baas_prepare_capture_script` 返回待采集任务、目标框、成本提示和临时暂存目录。Agent 应在目标 BAAS 仓库里写脚本并复用已有导航原语。`baas_import_capture_frames` 只接受准备好的 session staging 目录中的 PNG，再走 BAAS Capture 的正常质量检查、预览生成和会话落盘。

脚本的职责包括以下内容。

| 脚本动作 | 要求 |
| --- | --- |
| 导航 | 复用 `Baas_thread.to_main_page()`、`core.picture.co_detect()` 和既有模块导航 |
| 到位判断 | 使用模板、RGB 特征或 OCR 确认页面稳定，避免固定坐标盲点 |
| 采集 | 保存无损 1280×720 BGR PNG 到 `stagingDir`，不直接写 `src/images` |
| 收尾 | 调用 `baas_import_capture_frames`，再做审图、紧裁和 `compare_image` 校验 |

最小演练示例

```json
{
  "locale": "Global_zh-tw",
  "module": "total_assault",
  "tasks": ["menu", "room-info"]
}
```

这份结构用于表达脚本目标，不是让 Agent 直接向设备逐帧发送点击。设备输入由目标项目脚本负责，脚本必须遵守目标仓库的无损采集和到位校验规则。

## 推荐的安全闭环

1. 读取设备健康状态和当前画面尺寸
2. 生成脚本 brief 和 staging 目录
3. Agent 在目标仓库编写并运行采集脚本
4. 脚本用特征检测确认页面稳定后保存帧
5. 导入时运行质量检查，错误帧停留在当前任务
6. 返回精简摘要，把中间帧留在本地会话目录

游戏内消耗资源的步骤应带有成本标签，并在执行前要求二次确认。设备切换、模块切换和应用退出都应自动撤销输入权限。紧急停止快捷键需要优先于普通步骤。

## 后续实现顺序

第一阶段先加入脚本运行状态读取和截图变化检测，减少固定等待时间。第二阶段在双端 UI 增加脚本运行监控、导入进度和失败重试入口。第三阶段再考虑生成 TypeScript SDK，让外部 Agent 通过单一 `run_code` 入口组合 brief、脚本运行、导入和校验能力。

当前没有启用任意 TypeScript 或 Python 执行，也没有把原始 ADB 点击暴露给 Agent。坐标和旋转由目标项目的设备层负责，BAAS Capture 只接收脚本产出的规范帧。
