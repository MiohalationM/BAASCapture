# BAAS Capture Shared Backend

Cross-platform localhost HTTP engine (`macOS` / `Windows` / `Linux`) used by the native macOS SwiftUI shell and any future Windows/Linux client.

## Launch

```bash
python -u server.py --host 127.0.0.1 --port 0 --repo /path/to/blue_archive_auto_script
```

Prints `READY http://127.0.0.1:<port>` on stdout once listening.

## Endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/health` | Service readiness, version, default repo, sessions root |
| `GET`/`POST` | `/config` | Read or update shared `config.json` (`lastRepo`, `recentRepos`, `adbPath`, `resolvedAdbPath`) |
| `GET` | `/hud/state?repo=...` | Lightweight local state sync (`hud_control.json` seq, plans mtime, git branch/dirty status) |
| `GET` | `/devices?probe=0\|1` | List live ADB devices (USB + TCP); `probe=1` scans common local emulator ports |
| `POST` | `/devices/connect` | Connect to any custom `host:port` ADB endpoint |
| `GET` | `/devices/health?serial=...` | Check ADB readiness, `1280×720` geometry, and `pointer_location=0` in a single shell call |
| `POST` | `/devices/fix-pointer` | Set `pointer_location=0` on the selected device |
| `GET` | `/repo/audit?repo=...` | AST-scan all 5 BAAS servers and report missing/mismatched/underscore template gaps |
| `GET` | `/repo/modules?repo=...&locale=...` | List modules sorted by priority and gap count |
| `GET` | `/repo/git?repo=...` | Inspect active branch, local branches, and working tree status |
| `POST` | `/repo/git/checkout` | Safely switch or create a git branch (refuses when working tree is dirty) |
| `GET` | `/session/tasks?repo=...&locale=...&module=...` | Ordered To-Do list merging bundled guides, repo `.baas-capture-guides.json`, and live MCP plans |
| `POST` | `/capture` | Capture lossless `1280×720` BGR frame via raw `adb exec-out screencap` (PNG fallback), run quality checks, write lossless PNG level 1 |
| `POST` | `/loupe` | Lazily render `1280×720` annotated loupe preview on demand |
| `POST` | `/capture/clear` | Remove a captured item for retake |
| `POST` | `/plan/push` / `/plan/clear` | Push or clear dynamic MCP capture plans |
| `POST` | `/crop/suggest` / `/crop/apply` | Suggest pixel-tight 1–2px crop boxes or write lossless 3-ch PNG + atomically sync `x_y_range/*.py` |
| `POST` | `/verify` | Run BAAS real `core.position.init_image_data` + `core.image.compare_image` positive/negative cross-check and generate PR Markdown report |
| `GET` | `/image?path=...` | Serve allowlisted PNGs inside sessions or BAAS `src/images/` |
