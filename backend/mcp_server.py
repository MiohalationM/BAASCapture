#!/usr/bin/env python3
"""Zero-dependency stdio MCP server for BAAS Capture.

Allows any AI coding agent (Antigravity, Claude Code, Codex, Cursor) to:
1. Audit real 5-server BAAS template gaps.
2. Inspect x_y_range modules and existing captures.
3. Push custom ordered capture plans directly into the live BAAS Capture HUD.
4. Compute pixel-tight 1-2px crop boxes from human-captured lossless frames.
5. Apply verified crops into BAAS and run real core.image.compare_image validation.
"""

import argparse
import datetime
import json
import os
import sys
from typing import Any, Dict, List

BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

import baas_scanner  # noqa: E402
import capture_bridge  # noqa: E402
import image_ops  # noqa: E402
import server as capture_server  # noqa: E402

PROTOCOL_VERSION = "2024-11-05"

TOOLS: List[Dict[str, Any]] = [
    {
        "name": "baas_audit_repo",
        "description": "Scan a local blue_archive_auto_script repo across all 5 servers and return missing, mismatched, and underscore template gaps.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string", "description": "Absolute path to blue_archive_auto_script repository."}
            },
        },
    },
    {
        "name": "baas_list_tasks",
        "description": "List all template keys, coordinates, reference images, audit issues, and capture status for a BAAS (locale, module).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string"},
                "locale": {"type": "string", "description": "e.g. Global_zh-tw, Global_ko-kr, Global_en-us, CN, JP"},
                "module": {"type": "string", "description": "e.g. total_assault, joint_firing_drill, main_page"},
            },
            "required": ["locale", "module"],
        },
    },
    {
        "name": "baas_push_capture_plan",
        "description": "Push an AI-orchestrated capture plan (custom order, groups, Chinese instructions, cost tiers) into the live BAAS Capture HUD. Optionally switch the HUD immediately.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "locale": {"type": "string"},
                "module": {"type": "string"},
                "displayName": {"type": "string"},
                "switchHud": {"type": "boolean", "default": False, "description": "If true, immediately switch the live BAAS Capture HUD to this locale & module."},
                "items": {
                    "type": "object",
                    "description": "Map of template key -> {order, group, cost('free'|'cancel'|'daily'), title, instruction, caution}.",
                },
            },
            "required": ["locale", "module", "items"],
        },
    },
    {
        "name": "baas_clear_plan",
        "description": "Clear the temporary MCP capture plan for a (locale, module) and restore default guides in the live HUD.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "locale": {"type": "string"},
                "module": {"type": "string"},
            },
            "required": ["locale", "module"],
        },
    },
    {
        "name": "baas_clear_capture",
        "description": "Remove an invalid captured frame from a session and optionally refocus the live BAAS Capture HUD on that key for immediate retake.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "locale": {"type": "string"},
                "module": {"type": "string"},
                "key": {"type": "string"},
                "refocusHud": {"type": "boolean", "default": True},
                "note": {"type": "string"},
            },
            "required": ["locale", "module", "key"],
        },
    },
    {
        "name": "baas_render_contact_sheet",
        "description": "Stitch all captured frames in a (locale, module) session into a single visual audit PNG (1:1 focus crop + full thumbnail + luma) and return its path.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "locale": {"type": "string"},
                "module": {"type": "string"},
            },
            "required": ["locale", "module"],
        },
    },
    {
        "name": "baas_switch_hud",
        "description": "Live-control the running BAAS Capture HUD: switch active repository/worktree, locale, module, gaps-only filter, or display a short status banner.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string", "description": "Optional absolute path to a valid BAAS repo/worktree to focus in the HUD."},
                "locale": {"type": "string"},
                "module": {"type": "string"},
                "gapsOnly": {"type": "boolean"},
                "note": {"type": "string", "description": "Optional short banner message displayed in the HUD footer."},
            },
        },
    },
    {
        "name": "baas_git_status",
        "description": "Inspect the current Git branch and working tree status of the target BAAS repository.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string"},
            },
        },
    },
    {
        "name": "baas_git_checkout",
        "description": "Safely switch to an existing Git branch or create a new branch from a base ref (refuses if uncommitted changes exist).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string"},
                "branch": {"type": "string", "description": "Target branch name, e.g. feat/global-total-assault-templates"},
                "createFrom": {"type": "string", "description": "Optional base ref such as origin/master to create a new branch from."},
            },
            "required": ["branch"],
        },
    },
    {
        "name": "baas_get_session",
        "description": "Read all lossless captured frames and quality inspection results for a (locale, module) capture session.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "locale": {"type": "string"},
                "module": {"type": "string"},
            },
            "required": ["locale", "module"],
        },
    },
    {
        "name": "baas_suggest_crop",
        "description": "Compute a pixel-tight (x1, y1, x2, y2) crop box with 1-2px margin around text/icon from a captured lossless 1280x720 frame.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string"},
                "locale": {"type": "string"},
                "module": {"type": "string"},
                "key": {"type": "string"},
                "margin": {"type": "integer", "default": 2},
            },
            "required": ["locale", "module", "key"],
        },
    },
    {
        "name": "baas_apply_and_verify",
        "description": "Crop lossless 3-channel BGR PNG(s) from captured session frames into BAAS repo, sync x_y_range, and run real core.image.compare_image verification.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string"},
                "locale": {"type": "string"},
                "module": {"type": "string"},
                "boxes": {
                    "type": "object",
                    "description": "Optional map of key -> [x1, y1, x2, y2] to crop and apply before running verification.",
                },
            },
            "required": ["locale", "module"],
        },
    },
    {
        "name": "baas_prepare_capture_script",
        "description": "Prepare a script-oriented capture brief with pending template keys, a staging directory, and the target BAAS navigation contract. The script must use existing BAAS navigation primitives.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string"},
                "locale": {"type": "string"},
                "module": {"type": "string"},
                "includeCaptured": {"type": "boolean", "default": False},
            },
            "required": ["locale", "module"],
        },
    },
    {
        "name": "baas_import_capture_frames",
        "description": "Import lossless PNG frames produced by a target-repo navigation script from the prepared staging directory, then run normal quality checks and session saving.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "repo": {"type": "string"},
                "serial": {"type": "string"},
                "locale": {"type": "string"},
                "module": {"type": "string"},
                "files": {"type": "object", "description": "Map of template key to staged PNG path."},
            },
            "required": ["serial", "locale", "module", "files"],
        },
    },
]


class MCPDispatcher:
    def __init__(self, default_repo: str, sessions_root: str):
        self.default_repo = os.path.abspath(default_repo) if default_repo else ""
        self.store = capture_server.SessionStore(sessions_root)

    def _repo(self, args: Dict[str, Any]) -> str:
        candidates = [
            str(args.get("repo") or "").strip(),
            self.default_repo,
            os.environ.get("BAAS_REPO_ROOT", "").strip(),
            str(self.store.load_config().get("lastRepo") or "").strip(),
        ]
        for val in candidates:
            if val:
                return os.path.abspath(os.path.expanduser(val))
        cwd = os.getcwd()
        if baas_scanner.validate_baas_repo(cwd)["valid"]:
            return cwd
        raise ValueError(
            "No BAAS repository specified. Pass `repo`, set BAAS_REPO_ROOT, or select a repo in the BAAS Capture HUD."
        )

    def call_tool(self, name: str, args: Dict[str, Any]) -> Dict[str, Any]:
        if name == "baas_audit_repo":
            return baas_scanner.build_repo_audit_summary(self._repo(args))

        if name == "baas_list_tasks":
            repo = self._repo(args)
            locale = str(args["locale"])
            module = str(args["module"])
            data = baas_scanner.get_module_tasks(repo, locale, module)
            sess_meta = self.store.load_meta(locale, module)
            plan = self.store.load_plan(locale, module)
            data["sessionDir"] = self.store.session_dir(locale, module)
            data["capturedKeys"] = sorted(sess_meta.get("captures", {}).keys())
            data["hasDynamicPlan"] = plan is not None
            return data

        if name == "baas_push_capture_plan":
            locale = str(args["locale"])
            module = str(args["module"])
            items = args.get("items")
            if not isinstance(items, dict) or not items:
                raise ValueError("items must be a non-empty dict keyed by template key")
            plan_doc = {
                "locale": locale,
                "module": module,
                "displayName": args.get("displayName"),
                "source": "mcp",
                "updatedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                "items": items,
            }
            path = self.store.save_plan(locale, module, plan_doc)
            if args.get("switchHud"):
                self.store.push_hud_control(
                    locale=locale,
                    module=module,
                    note="MCP 已切换至 %s / %s" % (locale, module),
                )
            return {"ok": True, "planPath": path, "itemCount": len(items)}

        if name == "baas_clear_plan":
            locale = str(args["locale"])
            module = str(args["module"])
            removed = self.store.clear_plan(locale, module)
            self.store.push_hud_control(locale=locale, module=module, note="已清除 MCP 编排")
            return {"ok": True, "removed": removed}

        if name == "baas_clear_capture":
            locale = str(args["locale"])
            module = str(args["module"])
            key = str(args["key"])
            removed = self.store.clear_capture(locale, module, key)
            if args.get("refocusHud", True):
                self.store.push_hud_control(
                    locale=locale,
                    module=module,
                    active_key=key,
                    note=str(args.get("note") or ("请重拍 " + key)),
                )
            return {"ok": True, "removed": removed}

        if name == "baas_render_contact_sheet":
            locale = str(args["locale"])
            module = str(args["module"])
            sess_dir = self.store.session_dir(locale, module)
            meta = self.store.load_meta(locale, module)
            out_path = os.path.join(sess_dir, "preview", "contact_sheet.png")
            return image_ops.render_session_contact_sheet(meta.get("captures", {}), out_path)

        if name == "baas_switch_hud":
            ctrl = self.store.push_hud_control(
                repo=args.get("repo"),
                locale=args.get("locale"),
                module=args.get("module"),
                gaps_only=args.get("gapsOnly"),
                active_key=args.get("activeKey"),
                note=args.get("note"),
            )
            return {"ok": True, "control": ctrl}

        if name == "baas_git_status":
            return capture_server.get_git_status(self._repo(args))

        if name == "baas_git_checkout":
            repo = self._repo(args)
            branch = str(args["branch"]).strip()
            create_from = args.get("createFrom")
            return capture_server.checkout_git_branch(
                repo, branch, create_from=str(create_from) if create_from else None
            )

        if name == "baas_get_session":
            locale = str(args["locale"])
            module = str(args["module"])
            meta = self.store.load_meta(locale, module)
            return {
                "locale": locale,
                "module": module,
                "sessionDir": self.store.session_dir(locale, module),
                "lastCapturedKey": meta.get("lastCapturedKey"),
                "captures": meta.get("captures", {}),
            }

        if name == "baas_suggest_crop":
            repo = self._repo(args)
            locale = str(args["locale"])
            module = str(args["module"])
            key = str(args["key"])
            margin = int(args.get("margin", 2))
            mod_data = baas_scanner.get_module_tasks(repo, locale, module)
            task = next((t for t in mod_data["tasks"] if t["key"] == key), None)
            if task is None:
                raise ValueError("Unknown key in module: %s" % key)
            cap = self.store.load_meta(locale, module).get("captures", {}).get(key)
            if not cap or not os.path.isfile(cap.get("rawPath", "")):
                raise FileNotFoundError("No captured raw frame for key: %s" % key)
            return image_ops.suggest_tight_box(cap["rawPath"], tuple(task["box"]), margin=margin)

        if name == "baas_apply_and_verify":
            repo = self._repo(args)
            locale = str(args["locale"])
            module = str(args["module"])
            boxes = args.get("boxes") or {}
            mod_data = baas_scanner.get_module_tasks(repo, locale, module)
            sess_meta = self.store.load_meta(locale, module)
            applied = []
            for k, box_val in boxes.items():
                cap = sess_meta.get("captures", {}).get(k)
                if not cap or not os.path.isfile(cap.get("rawPath", "")):
                    raise FileNotFoundError("No captured raw frame for key: %s" % k)
                box = (int(box_val[0]), int(box_val[1]), int(box_val[2]), int(box_val[3]))
                applied.append(
                    image_ops.apply_crop_to_repo(
                        raw_path=cap["rawPath"],
                        tpl_dir=mod_data["templateDir"],
                        xy_range_file=mod_data["xyRangeFile"],
                        key=k,
                        box=box,
                    )
                )
            raw_dir = os.path.join(self.store.session_dir(locale, module), "raw")
            report = image_ops.verify_module_with_baas(
                repo_root=repo, locale=locale, module_id=module, raw_dir=raw_dir
            )
            return {"applied": applied, "verification": report}

        if name == "baas_prepare_capture_script":
            repo = self._repo(args)
            return capture_bridge.prepare_capture_script(
                repo=repo,
                sessions_root=self.store.sessions_root,
                locale=str(args["locale"]),
                module=str(args["module"]),
                include_captured=bool(args.get("includeCaptured", False)),
            )

        if name == "baas_import_capture_frames":
            repo = self._repo(args)
            return capture_bridge.import_capture_frames(
                repo=repo,
                sessions_root=self.store.sessions_root,
                serial=str(args["serial"]),
                locale=str(args["locale"]),
                module=str(args["module"]),
                files=args.get("files"),
            )

        raise ValueError("Unknown tool: %s" % name)

    def handle_request(self, req: Dict[str, Any]) -> Dict[str, Any]:
        req_id = req.get("id")
        method = req.get("method", "")
        params = req.get("params") or {}

        if method == "initialize":
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "protocolVersion": PROTOCOL_VERSION,
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "baas-capture-mcp", "version": "0.6.0"},
                },
            }

        if method == "ping":
            return {"jsonrpc": "2.0", "id": req_id, "result": {}}

        if method == "tools/list":
            return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}}

        if method == "tools/call":
            tool_name = params.get("name", "")
            tool_args = params.get("arguments") or {}
            try:
                result = self.call_tool(tool_name, tool_args)
                return {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "content": [
                            {
                                "type": "text",
                                "text": json.dumps(result, ensure_ascii=False, indent=2),
                            }
                        ]
                    },
                }
            except Exception as exc:
                return {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "isError": True,
                        "content": [{"type": "text", "text": str(exc)}],
                    },
                }

        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32601, "message": "Method not found: %s" % method},
        }


def main():
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            try:
                stream.reconfigure(encoding="utf-8", errors="replace")
            except Exception:
                pass

    parser = argparse.ArgumentParser(description="BAAS Capture stdio MCP server")
    parser.add_argument("--repo", default="")
    parser.add_argument("--sessions-dir", default=capture_server.default_sessions_root())
    args = parser.parse_args()

    dispatcher = MCPDispatcher(default_repo=args.repo, sessions_root=args.sessions_dir)
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except Exception:
            continue
        # JSON-RPC notifications have no "id" and expect no reply
        if "id" not in msg:
            continue
        resp = dispatcher.handle_request(msg)
        sys.stdout.write(json.dumps(resp, ensure_ascii=False) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
