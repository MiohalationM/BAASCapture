---
name: baas-capture
description: >-
  Human-in-the-loop lossless image template capture, pixel-tight cropping,
  verification, and PR workflow for blue_archive_auto_script (BAAS) using the
  BAAS Capture MCP server and floating HUD. Activate when auditing 5-server BAAS
  template gaps, orchestrating live emulator captures, cropping lossless PNG
  templates, syncing x_y_range/*.py, or verifying compare_image scores.
---

# BAAS Capture Workflow Skill

Use the `baas-capture` MCP tools alongside the `BAAS Capture` floating HUD so the
human safely drives the game UI (zero accidental ticket/Pyroxene spend) while
the AI handles gap auditing, capture orchestration, pixel-tight cropping,
`core.image.compare_image` verification, and clean PR creation.

## Hard Guardrails (`blue_archive_auto_script/AGENTS.md`)

1. **Lossless `1280×720` 3-channel BGR PNG only** — captured via `adb` (never `scrcpy`), `pointer_location=0`, Compatibility render mode, Post-Processing ON, Anti-Aliasing ON, Battle Letterbox OFF.
2. **Never copy templates across locales/servers** — leave uncaptured items empty and disclose them honestly in the PR.
3. **Strict naming & pixel alignment** — template filenames MUST NOT contain `_` (use `-`), and `(png.width, png.height)` MUST equal `(x2 - x1, y2 - y1)` in `x_y_range/*.py`.
4. **Never spend irreversible game resources** without explicit user confirmation; always schedule zero-cost screens (menus, Practice, popup-then-Cancel) first.
5. **Keep the BAAS git working tree clean** — never write raw full-screen captures, contact sheets, or scratch scripts inside `blue_archive_auto_script/`; never touch `roadmap/` in external PRs; never commit one-off template mock tests to `tests/` (put `compare_image` score tables in the PR body).

## End-to-End MCP Workflow

### 1. Audit, Workspace & Branch Hygiene
- MCP tools resolve `repo` automatically (`repo` arg → `BAAS_REPO_ROOT` → active HUD repo in `config.json` → cwd). When working across multiple forks or git worktrees, pass `repo` explicitly and optionally call `baas_switch_hud(repo="/abs/path")` to sync the HUD window.
- Call `baas_audit_repo` to inspect real missing, size-mismatched, and underscore-violating templates across all 5 servers (`CN`, `JP`, `Global_en-us`, `Global_zh-tw`, `Global_ko-kr`).
- Call `baas_git_status` before modifying any repo files. If the active branch belongs to another PR, call `baas_git_checkout(branch="feat/...", createFrom="origin/master")` on a clean working tree.
- Repositories may optionally include `.baas-capture-guides.json` at the repo root to provide custom default capture instructions without modifying BAAS Capture.

### 2. Orchestrate Live Capture in the HUD
- Inspect the target module with `baas_list_tasks(locale, module)` and read the relevant `module/<name>.py` to verify real UI flow and click coordinates.
- Call `baas_push_capture_plan(locale, module, items, switchHud=true)` grouping zero-cost / cancel-safe items first (`cost: "free" | "cancel"`) and ticket-consuming daily items last (`cost: "daily"`).
- Wait for the user to shoot via global hotkey (`⌥⇧S` capture, `⌥⇧R` retake, `⌥⇧N` skip).

### 3. Visual Audit & Retake Loop
- Call `baas_render_contact_sheet(locale, module)` and visually inspect the generated contact sheet image.
- Check for dark fade-in overlays, wrong popups, shifted headers, or redesigned button layouts (e.g., dual-button DEFEAT screens).
- If any capture is invalid, call `baas_clear_capture(locale, module, key, refocusHud=true)` so the HUD immediately focuses that item for retake.

### 4. Pixel-Tight Cropping & Disambiguation
- For each valid raw capture, call `baas_suggest_crop(locale, module, key, margin=2)` to get a pixel-level ink bounding box, then visually verify the crop edges (`1–2px` tight margin around text + trailing `?` icon, zero outer modal borders or dark button edges).
- Watch for cross-screen collisions:
  - Identical buttons across two screens (e.g. `battle-lost-confirm` vs `win-reward-confirm` yellow Confirm button): crop the unique sibling element (`Restart` vs `Lobby`) and verify click coordinates in `module/*.py`.
  - Prefix collisions (e.g. `Total Assault ?` vs `Total Assault Formation ?`): extend slightly into the uniform title bar white space if `compare_image` exceeds `0.80` on the longer screen.

### 5. Apply, Verify & Clean Up
- Call `baas_apply_and_verify(locale, module, boxes)` to write lossless 3-channel PNGs, sync `x_y_range/*.py`, and run real `core.position.init_image_data` + `core.image.compare_image(threshold=0.8, rgb_diff=20)` positive and negative cross-checks.
- Verify `0` false positives and exact `1.0000` positive scores on every newly captured template; check `python -m py_compile` on all touched `.py` files.
- Call `baas_clear_plan(locale, module)` once finished so the HUD returns cleanly to default guides.
- Present the contact sheet, `compare_image` score table, `git diff`, and PR draft to the user for approval before pushing or opening the PR.
