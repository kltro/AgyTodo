#!/usr/bin/env python3
"""
AgyDock 跨平台多机同步工具（macOS & Windows 10/11 通用，零第三方依赖）
通过 rclone（如 Google Drive）在多台设备间双向同步 Token 用量与待办事项：
- Token：一机一文件（devices/<deviceId>.json），读取全部设备文件自动去重合并
- 待办：一机一文件（todos/<deviceId>.json）+ Tombstone 软删除 + updatedAt LWW 自动合并
"""

import argparse
import datetime
import json
import os
import platform
import re
import shutil
import socket
import sqlite3
import subprocess
import sys
import urllib.request
import uuid
from pathlib import Path
from typing import Any

CACHE_VERSION = 4
MAX_ACTIVE_GAP_SECONDS = 1800.0


def home_dir() -> Path:
    return Path.home()


def todo_dir() -> Path:
    return home_dir() / ".gemini" / "todo"


def todos_file() -> Path:
    return todo_dir() / "todos.json"


def tombstones_file() -> Path:
    return todo_dir() / "todo_tombstones.json"


def sync_config_file() -> Path:
    return todo_dir() / "sync_config.json"


def token_cache_file() -> Path:
    return todo_dir() / "token_cache.json"


def sync_root_dir() -> Path:
    return todo_dir() / "sync"


def devices_sync_dir() -> Path:
    return sync_root_dir() / "devices"


def todos_sync_dir() -> Path:
    return sync_root_dir() / "todos"


def brain_dir() -> Path:
    return home_dir() / ".gemini" / "antigravity" / "brain"


def summary_db_file() -> Path:
    return home_dir() / ".gemini" / "antigravity" / "conversation_summaries.db"


def now_utc_iso() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def current_platform_name() -> str:
    sys_name = platform.system().lower()
    if sys_name == "windows":
        return "Windows"
    if sys_name == "darwin":
        return "macOS"
    return platform.system() or "Unknown"


def default_device_id() -> str:
    prefix = "win" if platform.system().lower() == "windows" else "mac"
    return f"{prefix}-{uuid.uuid4().hex[:8]}"


def default_device_name() -> str:
    name = (platform.node() or socket.gethostname() or "").strip()
    if name.endswith(".local"):
        name = name[:-6]
    return name or current_platform_name()


def atomic_write_json(path: Path, data: object, indent: int | None = 2) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.parent / f".{path.name}.{os.getpid()}.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        if indent is None:
            json.dump(data, f, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
        else:
            json.dump(data, f, ensure_ascii=False, indent=indent, sort_keys=True)
            f.write("\n")
    os.replace(tmp, path)


def load_json_safe(path: Path, default):
    if not path.exists():
        return default
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return default


def load_or_create_sync_config(
    remote_override: str | None = None,
    device_name_override: str | None = None,
    enable_override: bool | None = None,
    sync_todos_override: bool | None = None,
) -> dict:
    cfg = load_json_safe(sync_config_file(), None)
    changed = False
    if not isinstance(cfg, dict):
        cfg = {
            "enabled": False,
            "syncTodos": True,
            "remote": "gdrive:AgyDockSync",
            "deviceId": default_device_id(),
            "deviceName": default_device_name(),
        }
        changed = True
    if "syncTodos" not in cfg or not isinstance(cfg.get("syncTodos"), bool):
        cfg["syncTodos"] = True
        changed = True
    if not str(cfg.get("deviceId") or "").strip():
        cfg["deviceId"] = default_device_id()
        changed = True
    if not str(cfg.get("deviceName") or "").strip():
        cfg["deviceName"] = default_device_name()
        changed = True
    if not str(cfg.get("remote") or "").strip():
        cfg["remote"] = "gdrive:AgyDockSync"
        changed = True

    if remote_override is not None and remote_override.strip():
        val = remote_override.strip()
        if cfg.get("remote") != val:
            cfg["remote"] = val
            changed = True
    if device_name_override is not None and device_name_override.strip():
        val = device_name_override.strip()
        if cfg.get("deviceName") != val:
            cfg["deviceName"] = val
            changed = True
    if enable_override is not None and bool(cfg.get("enabled")) != enable_override:
        cfg["enabled"] = enable_override
        changed = True
    if sync_todos_override is not None and bool(cfg.get("syncTodos", True)) != sync_todos_override:
        cfg["syncTodos"] = sync_todos_override
        changed = True

    if changed:
        atomic_write_json(sync_config_file(), cfg, indent=2)
    return cfg


def find_rclone() -> str | None:
    found = shutil.which("rclone")
    if found:
        return found
    candidates: list[Path] = []
    if platform.system().lower() == "windows":
        local_app = os.environ.get("LOCALAPPDATA", "")
        prog_data = os.environ.get("ProgramData", r"C:\ProgramData")
        user_home = str(home_dir())
        candidates.extend([
            Path(prog_data) / "chocolatey" / "bin" / "rclone.exe",
            Path(local_app) / "Microsoft" / "WinGet" / "Links" / "rclone.exe",
            Path(user_home) / "scoop" / "shims" / "rclone.exe",
            Path(r"C:\rclone\rclone.exe"),
        ])
    else:
        candidates.extend([
            Path("/opt/homebrew/bin/rclone"),
            Path("/usr/local/bin/rclone"),
            home_dir() / ".local" / "bin" / "rclone",
            Path("/usr/bin/rclone"),
        ])
    for c in candidates:
        if c.is_file():
            return str(c)
    return None


def env_with_system_proxy() -> dict[str, str]:
    env = dict(os.environ)
    if (env.get("HTTPS_PROXY") or env.get("https_proxy")) and (env.get("HTTP_PROXY") or env.get("http_proxy")):
        return env

    proxies = urllib.request.getproxies()
    if proxies:
        https_p = proxies.get("https") or proxies.get("http")
        http_p = proxies.get("http")
        socks_p = proxies.get("socks") or proxies.get("socks5")
        if https_p and not (env.get("HTTPS_PROXY") or env.get("https_proxy")):
            env["HTTPS_PROXY"] = https_p
            env["https_proxy"] = https_p
        if http_p and not (env.get("HTTP_PROXY") or env.get("http_proxy")):
            env["HTTP_PROXY"] = http_p
            env["http_proxy"] = http_p
        if socks_p and not (env.get("ALL_PROXY") or env.get("all_proxy")):
            env["ALL_PROXY"] = socks_p
            env["all_proxy"] = socks_p
    return env


def _subprocess_hidden_kwargs(platform_name: str | None = None) -> dict[str, Any]:
    target = platform_name or sys.platform
    if target != "win32":
        return {}
    kwargs: dict[str, Any] = {
        "creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000),
    }
    startupinfo_cls = getattr(subprocess, "STARTUPINFO", None)
    if startupinfo_cls is not None:
        si = startupinfo_cls()
        si.dwFlags |= getattr(subprocess, "STARTF_USESHOWWINDOW", 1)
        si.wShowWindow = getattr(subprocess, "SW_HIDE", 0)
        kwargs["startupinfo"] = si
    return kwargs


def run_rclone(rclone_exe: str, args: list[str]) -> tuple[int, str, str]:
    cmd = [rclone_exe] + args + ["--contimeout", "15s", "--timeout", "30s", "--retries", "2"]
    proc = subprocess.run(
        cmd,
        env=env_with_system_proxy(),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        **_subprocess_hidden_kwargs(),
    )
    return proc.returncode, proc.stdout, proc.stderr


def parse_iso_to_local(ts: str) -> datetime.datetime | None:
    if not ts or not isinstance(ts, str):
        return None
    try:
        s = ts.strip()
        if s.endswith("Z"):
            s = s[:-1] + "+00:00"
        dt = datetime.datetime.fromisoformat(s)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=datetime.timezone.utc)
        return dt.astimezone()
    except Exception:
        return None


def append_active_interval(intervals: list[dict], start_ts: float, end_ts: float) -> None:
    if end_ts <= start_ts:
        return
    if intervals and start_ts <= intervals[-1]["end"]:
        if end_ts > intervals[-1]["end"]:
            intervals[-1]["end"] = end_ts
        return
    intervals.append({"start": start_ts, "end": end_ts})


def parse_transcript_file(path: Path) -> dict[str, dict]:
    by_day: dict[str, dict] = {}
    last_event_dt: datetime.datetime | None = None

    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if (
                    '"PLANNER_RESPONSE"' not in line
                    and '"CHECKPOINT"' not in line
                    and '"USER_INPUT"' not in line
                ):
                    continue
                try:
                    obj = json.loads(line)
                except Exception:
                    continue
                if not isinstance(obj, dict):
                    continue
                ev_type = obj.get("type")
                if ev_type not in ("PLANNER_RESPONSE", "CHECKPOINT", "USER_INPUT"):
                    continue

                parsed_dt = parse_iso_to_local(obj.get("created_at") or "")
                iv_to_add = None
                if parsed_dt is not None:
                    day_key = parsed_dt.strftime("%Y-%m-%d")
                    if ev_type != "USER_INPUT":
                        if last_event_dt is not None:
                            gap = (parsed_dt - last_event_dt).total_seconds()
                            if 0 < gap <= MAX_ACTIVE_GAP_SECONDS:
                                iv_to_add = (last_event_dt.timestamp(), parsed_dt.timestamp())
                        if last_event_dt is None or parsed_dt > last_event_dt:
                            last_event_dt = parsed_dt
                else:
                    day_key = "unknown"

                bucket = by_day.setdefault(
                    day_key,
                    {
                        "totals": {"calls": 0, "inputTokens": 0, "cacheReadTokens": 0, "outputTokens": 0},
                        "byModel": {},
                        "userMessages": 0,
                        "toolCalls": {},
                        "activeIntervals": [],
                    },
                )

                if iv_to_add is not None:
                    append_active_interval(bucket["activeIntervals"], iv_to_add[0], iv_to_add[1])

                if ev_type == "USER_INPUT":
                    bucket["userMessages"] += 1
                    continue

                inp = int(obj.get("input_tokens") or 0)
                cache = int(obj.get("cache_read_tokens") or 0)
                out = int(obj.get("output_tokens") or 0)
                raw_model = str(obj.get("model") or "").strip()
                if raw_model:
                    model = raw_model
                elif ev_type == "CHECKPOINT":
                    model = "(checkpoint)"
                else:
                    model = "(unknown)"

                bt = bucket["totals"]
                bt["calls"] += 1
                bt["inputTokens"] += inp
                bt["cacheReadTokens"] += cache
                bt["outputTokens"] += out

                mt = bucket["byModel"].setdefault(
                    model,
                    {"calls": 0, "inputTokens": 0, "cacheReadTokens": 0, "outputTokens": 0},
                )
                mt["calls"] += 1
                mt["inputTokens"] += inp
                mt["cacheReadTokens"] += cache
                mt["outputTokens"] += out

                if ev_type == "PLANNER_RESPONSE":
                    tcs = obj.get("tool_calls")
                    if isinstance(tcs, list):
                        for call in tcs:
                            if isinstance(call, dict):
                                name = str(call.get("name") or "").strip()
                                if name:
                                    bucket["toolCalls"][name] = bucket["toolCalls"].get(name, 0) + 1
    except OSError:
        return {}

    return by_day


def load_conversation_metadata() -> tuple[dict[str, str], dict[str, str]]:
    db = summary_db_file().resolve()
    if not db.exists():
        return {}, {}
    titles: dict[str, str] = {}
    parents: dict[str, str] = {}
    try:
        conn = sqlite3.connect(f"file:{db.as_posix()}?mode=ro", uri=True, timeout=5.0)
        try:
            cur = conn.execute("SELECT conversation_id, title, parent_conversation_id FROM conversation_summaries;")
            for conv_id, title, parent_id in cur.fetchall():
                if not conv_id:
                    continue
                if isinstance(title, str) and title.strip():
                    titles[conv_id] = title.strip()
                if isinstance(parent_id, str) and parent_id.strip():
                    parents[conv_id] = parent_id.strip()
        finally:
            conn.close()
    except Exception:
        return {}, {}
    return titles, parents


def scan_local_tokens(force_full: bool = False) -> tuple[dict[str, dict], dict[str, str], dict[str, str], int]:
    cache_raw = {} if force_full else load_json_safe(token_cache_file(), {})
    prev_files = (
        cache_raw.get("files", {})
        if isinstance(cache_raw, dict) and cache_raw.get("version") == CACHE_VERSION and isinstance(cache_raw.get("files"), dict)
        else {}
    )
    next_files: dict[str, dict] = {}
    rescanned = 0
    changed = force_full

    bdir = brain_dir().resolve()
    if bdir.exists() and bdir.is_dir():
        for entry in bdir.iterdir():
            if entry.name.startswith("."):
                continue
            resolved_entry = entry.resolve()
            if not resolved_entry.is_dir():
                continue
            conv_id = entry.name
            log_path = (resolved_entry / ".system_generated" / "logs" / "transcript.jsonl").resolve()
            if not log_path.is_file():
                continue
            st = log_path.stat()
            size = int(st.st_size)
            mtime = float(st.st_mtime)
            cached = prev_files.get(conv_id)
            if (
                isinstance(cached, dict)
                and int(cached.get("fileSize", -1)) == size
                and abs(float(cached.get("mtime", -1.0)) - mtime) < 0.001
            ):
                next_files[conv_id] = cached
            else:
                by_day = parse_transcript_file(log_path)
                next_files[conv_id] = {
                    "mtime": mtime,
                    "fileSize": size,
                    "byDay": by_day,
                }
                rescanned += 1
                changed = True

    if len(next_files) != len(prev_files):
        changed = True
    if changed:
        atomic_write_json(token_cache_file(), {"version": CACHE_VERSION, "files": next_files}, indent=None)

    titles, parents = load_conversation_metadata()
    return next_files, titles, parents, rescanned


def load_local_todos() -> tuple[list[dict], dict[str, str]]:
    data = load_json_safe(todos_file(), {"version": 1, "items": []})
    items = data.get("items", []) if isinstance(data, dict) else []
    if not isinstance(items, list):
        items = []
    tombstones = load_json_safe(tombstones_file(), {})
    if not isinstance(tombstones, dict):
        tombstones = {}
    return items, {str(k): str(v) for k, v in tombstones.items()}


def short_device_tag(device_id: str) -> str:
    alnum = "".join(ch for ch in str(device_id) if ch.isalnum())
    return alnum[-4:].lower()


def is_local_todo_item(item: dict, local_device_id: str) -> bool:
    dev_id = str(item.get("sourceDeviceId") or "").strip()
    if not dev_id or not local_device_id:
        return True
    return dev_id == local_device_id


def merge_todos(
    local_items: list[dict],
    local_tombstones: dict[str, str],
    remote_snapshots: list[dict],
    local_device_id: str = "",
    local_device_name: str = "",
) -> tuple[list[dict], dict[str, str], bool]:
    merged_tombstones = dict(local_tombstones)
    for snap in remote_snapshots:
        for tid, ts in (snap.get("tombstones") or {}).items():
            if tid not in merged_tombstones or str(ts) > merged_tombstones[tid]:
                merged_tombstones[tid] = str(ts)

    tag_to_device: dict[str, tuple[str, str]] = {}
    latest_name_by_device: dict[str, tuple[str, str]] = {}

    for snap in remote_snapshots:
        dev_id = str(snap.get("deviceId") or "").strip()
        dev_name = str(snap.get("deviceName") or "").strip()
        snap_upd = str(snap.get("updatedAt") or "")
        if dev_id:
            tag = short_device_tag(dev_id)
            if tag:
                tag_to_device[tag] = (dev_id, dev_name)
            if dev_name:
                prev = latest_name_by_device.get(dev_id)
                if prev is None or snap_upd >= prev[0]:
                    latest_name_by_device[dev_id] = (snap_upd, dev_name)

    trimmed_local_id = str(local_device_id or "").strip()
    trimmed_local_name = str(local_device_name or "").strip()
    if trimmed_local_id:
        tag = short_device_tag(trimmed_local_id)
        if tag:
            tag_to_device[tag] = (trimmed_local_id, trimmed_local_name)
        if trimmed_local_name:
            latest_name_by_device[trimmed_local_id] = ("9999-99-99T99:99:99Z", trimmed_local_name)

    def infer_source_from_id(item_id: str) -> tuple[str, str] | None:
        if not item_id.startswith("todo-"):
            return None
        rest = item_id[5:]
        if "-" not in rest:
            return None
        tag, seq = rest.split("-", 1)
        if not tag or not seq or not seq.isdigit():
            return None
        return tag_to_device.get(tag.lower())

    local_id_set = {str(i.get("id") or "") for i in local_items if i.get("id")}
    remote_id_set = {
        str(i.get("id") or "")
        for snap in remote_snapshots
        for i in (snap.get("items") or [])
        if i.get("id")
    }

    best_by_id: dict[str, tuple[dict, str]] = {}
    for raw_item in local_items:
        tid = raw_item.get("id")
        if not tid:
            continue
        item = dict(raw_item)
        if not str(item.get("sourceDeviceId") or "").strip():
            inferred = infer_source_from_id(str(tid))
            if inferred:
                item["sourceDeviceId"] = inferred[0]
                if not item.get("sourceDeviceName"):
                    item["sourceDeviceName"] = inferred[1]
            elif str(tid) not in remote_id_set and trimmed_local_id:
                item["sourceDeviceId"] = trimmed_local_id
                item["sourceDeviceName"] = trimmed_local_name
        best_by_id[tid] = (item, trimmed_local_id)

    for snap in remote_snapshots:
        snap_dev_id = str(snap.get("deviceId") or "").strip()
        snap_dev_name = str(snap.get("deviceName") or "").strip()
        for raw_item in snap.get("items") or []:
            tid = raw_item.get("id")
            if not tid:
                continue
            item = dict(raw_item)
            if not str(item.get("sourceDeviceId") or "").strip():
                inferred = infer_source_from_id(str(tid))
                if inferred:
                    item["sourceDeviceId"] = inferred[0]
                    if not item.get("sourceDeviceName"):
                        item["sourceDeviceName"] = inferred[1]
                elif str(tid) not in local_id_set and snap_dev_id:
                    item["sourceDeviceId"] = snap_dev_id
                    item["sourceDeviceName"] = snap_dev_name

            if tid not in best_by_id:
                best_by_id[tid] = (item, snap_dev_id)
                continue

            cur_item, cur_dev = best_by_id[tid]
            new_upd = str(item.get("updatedAt") or "")
            cur_upd = str(cur_item.get("updatedAt") or "")
            new_src = str(item.get("sourceDeviceId") or "").strip()
            cur_src = str(cur_item.get("sourceDeviceId") or "").strip()
            if new_upd != cur_upd:
                is_newer = new_upd > cur_upd
            elif bool(item.get("completed")) != bool(cur_item.get("completed")):
                is_newer = bool(item.get("completed")) and not bool(cur_item.get("completed"))
            elif bool(new_src) != bool(cur_src):
                is_newer = bool(new_src)
            else:
                lhs = new_src or snap_dev_id
                rhs = cur_src or cur_dev
                is_newer = lhs > rhs

            if is_newer:
                if not new_src and cur_src:
                    item["sourceDeviceId"] = cur_src
                    item["sourceDeviceName"] = cur_item.get("sourceDeviceName") or ""
                best_by_id[tid] = (item, snap_dev_id)
            elif not cur_src and new_src:
                patched = dict(cur_item)
                patched["sourceDeviceId"] = new_src
                patched["sourceDeviceName"] = item.get("sourceDeviceName") or ""
                best_by_id[tid] = (patched, cur_dev)

    final_items: list[dict] = []
    for tid, (item, _) in best_by_id.items():
        del_ts = merged_tombstones.get(tid)
        if del_ts and del_ts >= str(item.get("updatedAt") or ""):
            continue
        out_item = dict(item)
        src_id = str(out_item.get("sourceDeviceId") or "").strip()
        if src_id and src_id in latest_name_by_device and latest_name_by_device[src_id][1]:
            out_item["sourceDeviceName"] = latest_name_by_device[src_id][1]
        final_items.append(out_item)

    final_items.sort(key=lambda x: (str(x.get("createdAt") or ""), str(x.get("id") or "")))
    local_map = {i.get("id"): i for i in local_items if i.get("id")}
    final_map = {i.get("id"): i for i in final_items if i.get("id")}
    changed = (local_map != final_map) or (merged_tombstones != local_tombstones)
    return final_items, merged_tombstones, changed


def load_remote_snapshots(folder: Path, excluding_device_id: str) -> list[dict]:
    if not folder.exists():
        return []
    out: list[dict] = []
    for p in sorted(folder.glob("*.json")):
        if p.stem == excluding_device_id:
            continue
        obj = load_json_safe(p, None)
        if isinstance(obj, dict):
            out.append(obj)
    return out


def cmd_init(args: argparse.Namespace) -> int:
    sync_todos_override = None
    if getattr(args, "sync_todos", False):
        sync_todos_override = True
    elif getattr(args, "no_sync_todos", False):
        sync_todos_override = False
    cfg = load_or_create_sync_config(
        remote_override=args.remote,
        device_name_override=args.name,
        enable_override=True if args.enable else None,
        sync_todos_override=sync_todos_override,
    )
    devices_sync_dir().mkdir(parents=True, exist_ok=True)
    todos_sync_dir().mkdir(parents=True, exist_ok=True)
    rclone_exe = find_rclone()
    print(f"配置文件：{sync_config_file()}")
    print(f"本机 ID：{cfg['deviceId']} | 名称：{cfg['deviceName']} | 平台：{current_platform_name()}")
    print(f"远端路径：{cfg['remote']} | 已启用：{cfg['enabled']} | 待办同步：{cfg.get('syncTodos', True)}")
    if not rclone_exe:
        print("警告：尚未检测到 rclone，请先安装并执行 `rclone config` 创建同名 Google Drive 远端。", file=sys.stderr)
        return 1
    rc, out, _ = run_rclone(rclone_exe, ["listremotes"])
    remotes = [line.strip() for line in out.splitlines() if line.strip()] if rc == 0 else []
    print(f"已检测到 rclone ({rclone_exe})，可用远端：{', '.join(remotes) if remotes else '（暂无，请运行 rclone config 添加）'}")
    return 0


def cmd_sync(args: argparse.Namespace) -> int:
    sync_todos_override = None
    if getattr(args, "sync_todos", False):
        sync_todos_override = True
    elif getattr(args, "no_sync_todos", False):
        sync_todos_override = False
    cfg = load_or_create_sync_config(
        remote_override=args.remote,
        device_name_override=args.name,
        enable_override=True if args.enable else None,
        sync_todos_override=sync_todos_override,
    )
    rclone_exe = find_rclone()
    if not rclone_exe:
        print("错误：未找到 rclone，请先安装并配置 Google Drive 远端。", file=sys.stderr)
        return 1

    devices_sync_dir().mkdir(parents=True, exist_ok=True)
    todos_sync_dir().mkdir(parents=True, exist_ok=True)

    device_id = cfg["deviceId"]
    device_name = cfg["deviceName"]
    sync_todos = bool(cfg.get("syncTodos", True))
    remote_base = cfg["remote"].rstrip("/")

    files, titles, parents, rescanned = scan_local_tokens(force_full=args.force_rescan)
    local_items, local_tombstones = load_local_todos()

    token_snap = {
        "version": 1,
        "deviceId": device_id,
        "deviceName": device_name,
        "platform": current_platform_name(),
        "updatedAt": now_utc_iso(),
        "files": files,
        "titles": titles,
        "parents": parents,
    }
    local_token_path = devices_sync_dir() / f"{device_id}.json"
    atomic_write_json(local_token_path, token_snap, indent=None)

    steps = [
        (["copyto", str(local_token_path), f"{remote_base}/devices/{device_id}.json"], "上传本机 Token 快照"),
        (["copy", f"{remote_base}/devices", str(devices_sync_dir()), "--exclude", f"{device_id}.json"], "拉取其他设备 Token 快照"),
    ]
    local_todo_path = todos_sync_dir() / f"{device_id}.json"
    todo_snap = None
    if sync_todos:
        todo_snap = {
            "version": 1,
            "deviceId": device_id,
            "deviceName": device_name,
            "platform": current_platform_name(),
            "updatedAt": now_utc_iso(),
            "items": local_items,
            "tombstones": local_tombstones,
        }
        atomic_write_json(local_todo_path, todo_snap, indent=None)
        steps.extend([
            (["copyto", str(local_todo_path), f"{remote_base}/todos/{device_id}.json"], "上传本机待办快照"),
            (["copy", f"{remote_base}/todos", str(todos_sync_dir()), "--exclude", f"{device_id}.json"], "拉取其他设备待办快照"),
        ])

    for rargs, desc in steps:
        rc, _, err = run_rclone(rclone_exe, rargs)
        if rc != 0:
            msg = err.strip().splitlines()[-1] if err.strip() else f"exit {rc}"
            print(f"错误（{desc}）：{msg}", file=sys.stderr)
            return 1

    merged_items = local_items
    if sync_todos and todo_snap is not None:
        remote_todos = load_remote_snapshots(todos_sync_dir(), device_id)
        merged_items, merged_tombstones, changed = merge_todos(
            local_items,
            local_tombstones,
            remote_todos,
            local_device_id=device_id,
            local_device_name=device_name,
        )
        if changed:
            atomic_write_json(todos_file(), {"version": 1, "items": merged_items}, indent=2)
            atomic_write_json(tombstones_file(), merged_tombstones, indent=2)
            todo_snap["items"] = merged_items
            todo_snap["tombstones"] = merged_tombstones
            todo_snap["updatedAt"] = now_utc_iso()
            atomic_write_json(local_todo_path, todo_snap, indent=None)
            run_rclone(rclone_exe, ["copyto", str(local_todo_path), f"{remote_base}/todos/{device_id}.json"])

    remote_tokens = load_remote_snapshots(devices_sync_dir(), device_id)
    if sync_todos:
        open_todos = sum(1 for i in merged_items if not i.get("completed"))
        todo_summary = f"待办 {open_todos} 未完成 / {len(merged_items)} 总计"
    else:
        todo_summary = f"待办同步=已关闭（本地 {len(local_items)} 条未变动）"
    print(
        f"同步完成 [{device_name}]: 本机 {len(files)} 会话（重扫 {rescanned}）| "
        f"共发现 {1 + len(remote_tokens)} 台设备 | {todo_summary}"
    )
    return 0


def merged_token_files(cfg: dict, device_filter: str | None = None) -> tuple[dict[str, dict], list[dict]]:
    local_files, local_titles, local_parents, _ = scan_local_tokens(force_full=False)
    self_snap = {
        "deviceId": cfg["deviceId"],
        "deviceName": cfg["deviceName"],
        "platform": current_platform_name(),
        "updatedAt": now_utc_iso(),
        "files": local_files,
        "titles": local_titles,
        "parents": local_parents,
        "isLocal": True,
    }
    all_snaps = [self_snap]
    for s in load_remote_snapshots(devices_sync_dir(), cfg["deviceId"]):
        s["isLocal"] = False
        all_snaps.append(s)

    merged: dict[str, dict] = {}
    for snap in all_snaps:
        if device_filter and device_filter.lower() not in (
            str(snap.get("deviceId") or "").lower(),
            str(snap.get("deviceName") or "").lower(),
        ):
            continue
        for conv_id, entry in (snap.get("files") or {}).items():
            cur = merged.get(conv_id)
            if cur is None or int(entry.get("fileSize") or 0) > int(cur.get("fileSize") or 0):
                merged[conv_id] = entry
    return merged, all_snaps


def format_cn_compact(value: int) -> str:
    abs_v = abs(float(value))
    sign = "-" if value < 0 else ""
    if abs_v >= 100_000_000:
        return f"{sign}{abs_v / 100_000_000:.1f} 亿"
    if abs_v >= 10_000:
        wan = abs_v / 10_000
        return f"{sign}{wan:.0f} 万" if wan >= 100 else f"{sign}{wan:.1f} 万"
    return f"{value:,}"


def cmd_status(args: argparse.Namespace) -> int:
    cfg = load_or_create_sync_config()
    _, snaps = merged_token_files(cfg)
    local_items, _ = load_local_todos()
    dev_id = str(cfg.get("deviceId") or "").strip()
    local_cnt = sum(1 for i in local_items if is_local_todo_item(i, dev_id))
    remote_cnt = len(local_items) - local_cnt
    open_cnt = sum(1 for i in local_items if not i.get("completed"))
    sync_todos_label = "开" if cfg.get("syncTodos", True) else "关"
    print(
        f"配置：enabled={cfg['enabled']} | 待办同步={sync_todos_label} | remote={cfg['remote']} | "
        f"本机={cfg['deviceName']} ({cfg['deviceId']})"
    )
    print(f"本地待办：未完成 {open_cnt} / 总计 {len(local_items)}（本机 {local_cnt} · 其他设备 {remote_cnt}）")
    print(f"已发现设备 ({len(snaps)}):")
    for s in snaps:
        tag = " [本机]" if s.get("isLocal") else ""
        print(f"  - {s.get('deviceName')} ({s.get('platform')}){tag}: {len(s.get('files') or {})} 会话 | 更新于 {s.get('updatedAt')}")
    return 0


def cmd_todos(args: argparse.Namespace) -> int:
    cfg = load_or_create_sync_config()
    dev_id = str(cfg.get("deviceId") or "").strip()
    items, _ = load_local_todos()
    if not args.all:
        items = [i for i in items if not i.get("completed")]
    if args.project:
        target = args.project.strip().lower()
        items = [i for i in items if str(i.get("project") or "").lower() == target]
    if getattr(args, "local_only", False):
        items = [i for i in items if is_local_todo_item(i, dev_id)]
    if getattr(args, "device", None):
        needle = args.device.strip().lower()
        items = [
            i for i in items
            if needle in str(i.get("sourceDeviceId") or "").lower()
            or needle in str(i.get("sourceDeviceName") or "").lower()
        ]
    if not items:
        print("（当前无待办事项）")
        return 0
    grouped: dict[str, list[dict]] = {}
    for item in items:
        grouped.setdefault(item.get("project") or "通用待办", []).append(item)
    prio_order = {"urgent": 0, "high": 1, "medium": 2, "low": 3, "none": 4}
    for proj, group in grouped.items():
        group.sort(key=lambda x: (1 if x.get("completed") else 0, prio_order.get(x.get("priority", "none"), 4), str(x.get("id") or "")))
        print(f"=== {proj} ({len(group)}) ===")
        for idx, item in enumerate(group, 1):
            mark = "[x]" if item.get("completed") else "[ ]"
            prio = item.get("priority", "none")
            tag = f"[{prio}] " if prio != "none" else ""
            dev_badge = ""
            if not is_local_todo_item(item, dev_id):
                dev_name = str(item.get("sourceDeviceName") or item.get("sourceDeviceId") or "其他设备").strip()
                dev_badge = f" [{dev_name}]"
            print(f"  {idx}. {mark} {tag}{item.get('title', '')}  [{item.get('id')}]{dev_badge}")
    return 0


def cmd_stats(args: argparse.Namespace) -> int:
    cfg = load_or_create_sync_config()
    files, snaps = merged_token_files(cfg, device_filter=args.device)
    cutoff = None
    if args.days and args.days > 0:
        today = datetime.date.today()
        cutoff = (today - datetime.timedelta(days=args.days - 1)).strftime("%Y-%m-%d")

    calls = 0
    inp = 0
    cache = 0
    out = 0
    by_day: dict[str, int] = {}
    by_model: dict[str, int] = {}
    for entry in files.values():
        for day, bucket in (entry.get("byDay") or {}).items():
            if cutoff and (day == "unknown" or day < cutoff):
                continue
            t = bucket.get("totals") or {}
            c = int(t.get("calls") or 0)
            i = int(t.get("inputTokens") or 0)
            cr = int(t.get("cacheReadTokens") or 0)
            o = int(t.get("outputTokens") or 0)
            calls += c
            inp += i
            cache += cr
            out += o
            tot = i + cr + o
            if day != "unknown":
                by_day[day] = by_day.get(day, 0) + tot
            for m, mt in (bucket.get("byModel") or {}).items():
                mtot = int(mt.get("inputTokens") or 0) + int(mt.get("cacheReadTokens") or 0) + int(mt.get("outputTokens") or 0)
                by_model[m] = by_model.get(m, 0) + mtot

    total = inp + cache + out
    net = inp + out
    scope = args.device or f"全部 {len(snaps)} 台设备"
    win_label = f"近 {args.days} 天" if args.days else "全部历史"
    print(f"Antigravity Token 汇总（{scope} · {win_label} · {len(files)} 会话）")
    print(f"- 总 Token：{format_cn_compact(total)} ({total:,})")
    print(f"- 净消耗：{format_cn_compact(net)} (入 {format_cn_compact(inp)} · 出 {format_cn_compact(out)})")
    hit = (cache / (inp + cache) * 100.0) if (inp + cache) > 0 else 0.0
    print(f"- 缓存读取：{format_cn_compact(cache)} (命中率 {hit:.1f}%) · 调用 {calls:,} 次")
    if by_day:
        print("最近日期：")
        for day in sorted(by_day.keys(), reverse=True)[:7]:
            print(f"  {day}: {format_cn_compact(by_day[day])}")
    if by_model:
        print("Top 模型：")
        for m, v in sorted(by_model.items(), key=lambda kv: kv[1], reverse=True)[:5]:
            share = (v / total * 100.0) if total > 0 else 0.0
            print(f"  {m}: {format_cn_compact(v)} ({share:.1f}%)")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(prog="agy_sync.py", description="AgyDock 跨平台多机同步工具 (macOS & Windows)")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_init = sub.add_parser("init", help="初始化并启用同步配置")
    p_init.add_argument("--remote", help="rclone 远端路径（默认 gdrive:AgyDockSync）")
    p_init.add_argument("--name", help="本机显示名称")
    p_init.add_argument("--enable", action="store_true", help="同时标记为已启用")
    g_init_todos = p_init.add_mutually_exclusive_group()
    g_init_todos.add_argument("--sync-todos", action="store_true", help="启用待办双向同步（默认）")
    g_init_todos.add_argument("--no-sync-todos", action="store_true", help="关闭待办同步（仅同步 Token）")

    p_sync = sub.add_parser("sync", help="执行一次双向同步（Token + 待办）")
    p_sync.add_argument("--remote", help="覆盖远端路径")
    p_sync.add_argument("--name", help="覆盖本机名称")
    p_sync.add_argument("--enable", action="store_true", help="同时标记为已启用")
    g_sync_todos = p_sync.add_mutually_exclusive_group()
    g_sync_todos.add_argument("--sync-todos", action="store_true", help="启用待办双向同步")
    g_sync_todos.add_argument("--no-sync-todos", action="store_true", help="关闭待办同步（仅同步 Token）")
    p_sync.add_argument("--force-rescan", action="store_true", help="强制全量重扫本地日志")

    sub.add_parser("status", help="查看所有设备同步状态")

    p_todos = sub.add_parser("todos", help="查看多机合并后的统一待办")
    p_todos.add_argument("--project", help="按项目筛选")
    p_todos.add_argument("--local-only", action="store_true", help="仅查看本机待办")
    p_todos.add_argument("--device", help="按来源设备名称或 ID 筛选")
    p_todos.add_argument("--all", action="store_true", help="包含已完成")

    p_stats = sub.add_parser("stats", help="查看多机合并后的 Token 统计")
    p_stats.add_argument("--days", type=int, default=7, help="统计天数（0 表示全部历史，默认 7）")
    p_stats.add_argument("--device", help="筛选单台设备名称或 ID")

    args = parser.parse_args()
    if args.cmd == "init":
        return cmd_init(args)
    if args.cmd == "sync":
        return cmd_sync(args)
    if args.cmd == "status":
        return cmd_status(args)
    if args.cmd == "todos":
        return cmd_todos(args)
    if args.cmd == "stats":
        return cmd_stats(args)
    return 0


if __name__ == "__main__":
    sys.exit(main())
