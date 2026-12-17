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
| `GET` | `/devices?probe=0\|1` | List live ADB devices (USB + TCP); `probe=1` scans common local emulator ports |
| `POST` | `/devices/connect` | Connect to any custom `host:port` ADB endpoint |
| `GET` | `/devices/health?serial=...` | Check ADB readiness, `1280×720` geometry, `pointer_location=0`, foreground focus |
| `POST` | `/devices/fix-pointer` | Set `pointer_location=0` on the selected device |
| `GET` | `/repo/audit?repo=...` | AST-scan all 5 BAAS servers and report missing/mismatched/underscore template gaps |
| `GET` | `/repo/modules?repo=...&locale=...` | List modules sorted by priority and gap count |
| `GET` | `/session/tasks?repo=...&locale=...&module=...` | Ordered To-Do list with reference templates, guides, audit status, and captured state |
| `POST` | `/capture` | Capture lossless `1280×720` BGR frame via `adb exec-out screencap -p`, run quality checks, render focus/thumb/loupe previews |
| `POST` | `/capture/clear` | Remove a captured item for retake |
| `POST` | `/crop/apply` | Crop lossless 3-channel PNG into BAAS repo and atomically sync `x_y_range/*.py` |
| `POST` | `/verify` | Run BAAS real `core.position.init_image_data` + `core.image.compare_image` positive/negative cross-check and generate PR Markdown report |
| `GET` | `/image?path=...` | Serve allowlisted PNGs inside sessions or BAAS `src/images/` |
