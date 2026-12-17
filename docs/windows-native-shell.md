# Windows Native Shell Architecture (Planned)

`BAAS Capture` separates the cross-platform engine (`backend/`) from thin OS-native shells so Windows contributors get native performance, low memory (~30–50 MB), and authentic Windows 11 aesthetics instead of a heavy browser or Electron wrapper.

## Shared Contract (`backend/`)
- Launches `python -u backend/server.py --host 127.0.0.1 --port 0 --repo <path>` and reads `READY http://127.0.0.1:<port>` from stdout.
- Reuses 100% of ADB raw framebuffer capture, AST 5-server auditing, real BAAS `core.image.compare_image` verification, and stdio MCP (`backend/mcp_server.py`).

## Recommended Windows Native Stack
- **UI Framework**: **WinUI 3 (Windows App SDK, C# / .NET 8 NativeAOT)** or **WPF + Fluent/Mica**
  - Native Windows 11 **Mica (`MicaBackdrop` / `MicaAlt`)** & **Acrylic (`DesktopAcrylicBackdrop`)** material via `DwmSetWindowAttribute(DWMWA_SYSTEMBACKDROP_TYPE)`.
  - Zero-focus-stealing always-on-top tool window via Win32 `WS_EX_NOACTIVATE | WS_EX_TOPMOST` (exact equivalent of macOS `NSPanel.nonactivatingPanel`).
  - Native global hotkeys via Win32 `RegisterHotKey` (exact equivalent of macOS Carbon `RegisterEventHotKey`, zero admin/hook overhead).
  - Native Windows process lifecycle via a Win32 Job Object (`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`) so the Python backend exits automatically even on crash.
