# Windows 11 Native Shell Architecture

`BAAS Capture` separates the cross-platform engine (`backend/`) from thin OS-native shells so Windows contributors get native performance, low memory (~35–55 MB), and authentic Windows 11 aesthetics instead of a heavy browser or Electron wrapper.

## Shared Contract (`backend/`)
- Launches `python.exe -u backend/server.py --host 127.0.0.1 --port 0 --repo <path> --parent-pid <pid>` (with `CreateNoWindow=true` and `PYTHONUTF8=1`) and reads `READY http://127.0.0.1:<port>` from stdout.
- Reuses 100% of ADB raw framebuffer capture, AST 5-server auditing, real BAAS `core.image.compare_image` verification, and 12-tool stdio MCP (`backend/mcp_server.py`).

## Implemented Windows Native Stack (`windows/`)
- **UI Framework**: **C# / .NET 8 WPF (`net8.0-windows`) + Native Win32 / DWM Interop** (`BAASCapture.Core` + `BAASCapture` + `BAASCapture.Core.Tests`)
  - **Windows 11 System Backdrop**: Native **Mica (`DWMSBT_MAINWINDOW`)**, **Acrylic (`DWMSBT_TRANSIENTWINDOW`)**, and **Solid (`DWMSBT_NONE`)** via `DwmSetWindowAttribute(DWMWA_SYSTEMBACKDROP_TYPE)` + `DwmExtendFrameIntoClientArea`, paired with `DWMWA_USE_IMMERSIVE_DARK_MODE` and `DWMWA_WINDOW_CORNER_PREFERENCE` (`DWMWCP_ROUND`).
  - **Zero-Focus-Stealing Always-On-Top HUD**: Win32 `WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW` + selective `WM_MOUSEACTIVATE` hook (`MA_NOACTIVATE` for buttons/list clicks, `MA_ACTIVATE` only when clicking editable text inputs).
  - **Native Global Hotkeys**: Win32 `RegisterHotKey` with `MOD_NOREPEAT` (default `Alt+Shift+S / R / N / P / V / H`, customizable in Settings with conflict detection; zero admin rights or keyboard hook overhead).
  - **Crash-Safe Process Lifecycle**: Win32 Job Object (`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`) guarantees the Python backend and any child `adb.exe`/`git.exe` exit immediately even if the GUI crashes or is terminated.
  - **System Tray & Audio Feedback**: Native Windows tray icon (`NotifyIcon`) + synthesized low-latency in-memory PCM shutter/step/warning sounds.
  - **Loupe Inspector**: Lossless pixel-exact RGB sampling from `1280×720` raw PNG via `BitmapSource.CopyPixels`, live crosshair, Click copy coords / `Alt+Click` copy RGB, interactive drag + 1px nudge crop box writing directly to the BAAS repo.

## Build & Test

```powershell
# Run shared Python backend tests + .NET Core unit tests and publish portable app to dist\BAAS Capture\
.\windows\scripts\build-app.ps1

# Optional: build a standalone zero-runtime bundle or zip archive
.\windows\scripts\build-app.ps1 -SelfContained -Zip
```
