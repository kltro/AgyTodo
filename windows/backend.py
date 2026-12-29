#!/usr/bin/env python3
"""
AgyDock Windows 桌面端共享后端与本地 API 服务（纯 Python 标准库）
复用 scripts/agy_sync.py 的扫描与多机同步引擎，提供：
1. Todo CRUD + 仅本机/全设备筛选 + Tombstone 软删除 + 自动归属标注
2. Token 全套精确聚合（统计 / 概览 52 周热力图与柱图面积图 / 分析堆叠图与多折线图 / 汇总文本）
3. 后台串行 rclone 云同步（零定时器轮询，由前端交互触发）
4. 随机 127.0.0.1 端口 + X-AgyDock-Token 鉴权的本地 HTTP+JSON 服务
"""

from __future__ import annotations

import datetime
import functools
import importlib.util
import json
import mimetypes
import os
import secrets
import subprocess
import sys
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Callable
from urllib.parse import parse_qs, urlparse


def _find_project_paths() -> tuple[Path, Path]:
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        meipass = Path(sys._MEIPASS)
        sync_py = meipass / "scripts" / "agy_sync.py"
        if not sync_py.exists():
            sync_py = Path(sys.executable).resolve().parent / "scripts" / "agy_sync.py"
        ui_dir = meipass / "ui"
        if not ui_dir.exists():
            ui_dir = Path(sys.executable).resolve().parent / "ui"
        return sync_py, ui_dir
    here = Path(__file__).resolve().parent
    return here.parent / "scripts" / "agy_sync.py", here / "ui"


SYNC_SCRIPT_PATH, UI_DIR_PATH = _find_project_paths()


def _load_agy_sync():
    spec = importlib.util.spec_from_file_location("agy_sync", str(SYNC_SCRIPT_PATH))
    if spec is None or spec.loader is None:
        raise RuntimeError(f"无法加载同步引擎：{SYNC_SCRIPT_PATH}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


agy_sync = _load_agy_sync()

APP_VERSION = "2.0.7"
PRIORITY_ORDER = {"urgent": 0, "high": 1, "medium": 2, "low": 3, "none": 4}
FONT_CHOICE_ALLOWED = {"system", "rounded", "serif", "mono"}
WINDOW_MODE_ALLOWED = {"normal", "floating", "desktop"}
THEME_ALLOWED = {"system", "dark", "light"}
CAPSULE_METRIC_ALLOWED = {"todayTotal", "allTotal", "todayNet"}
_UNSET = object()


def win_prefs_file() -> Path:
    return agy_sync.todo_dir() / "win_ui_prefs.json"


def _normalize_device_id(val: Any) -> str | None:
    if val is None:
        return None
    s = str(val).strip()
    return s if s else None


def default_prefs() -> dict[str, Any]:
    return {
        "theme": "system",
        "windowMode": "normal",
        "desktopIdleOpacity": 0.62,
        "activeOpacity": 1.0,
        "fontScale": 1.0,
        "fontChoice": "system",
        "showRemoteTodos": True,
        "showCompleted": False,
        "capsuleMetric": "todayTotal",
        "capsuleShowTodoCount": False,
        "showMiniCapsuleOnMinimize": True,
        "hoverPanelShowTodos": True,
        "selectedDeviceId": None,
        "bounds": None,
        "capsuleBounds": None,
    }


def load_prefs() -> dict[str, Any]:
    raw = agy_sync.load_json_safe(win_prefs_file(), {})
    prefs = default_prefs()
    if not isinstance(raw, dict):
        return prefs
    if raw.get("theme") in THEME_ALLOWED:
        prefs["theme"] = raw["theme"]
    if raw.get("windowMode") in WINDOW_MODE_ALLOWED:
        prefs["windowMode"] = raw["windowMode"]
    try:
        prefs["desktopIdleOpacity"] = min(1.0, max(0.25, float(raw.get("desktopIdleOpacity", prefs["desktopIdleOpacity"]))))
    except (TypeError, ValueError):
        pass
    try:
        prefs["activeOpacity"] = min(1.0, max(0.40, float(raw.get("activeOpacity", prefs["activeOpacity"]))))
    except (TypeError, ValueError):
        pass
    try:
        scale = float(raw.get("fontScale", prefs["fontScale"]))
        prefs["fontScale"] = min(1.25, max(0.85, round(scale * 20.0) / 20.0))
    except (TypeError, ValueError):
        pass
    fc = str(raw.get("fontChoice") or "system").strip()
    if fc in FONT_CHOICE_ALLOWED or fc.startswith("custom:"):
        prefs["fontChoice"] = fc
    if isinstance(raw.get("showRemoteTodos"), bool):
        prefs["showRemoteTodos"] = raw["showRemoteTodos"]
    if isinstance(raw.get("showCompleted"), bool):
        prefs["showCompleted"] = raw["showCompleted"]
    if raw.get("capsuleMetric") in CAPSULE_METRIC_ALLOWED:
        prefs["capsuleMetric"] = raw["capsuleMetric"]
    if isinstance(raw.get("capsuleShowTodoCount"), bool):
        prefs["capsuleShowTodoCount"] = raw["capsuleShowTodoCount"]
    if isinstance(raw.get("showMiniCapsuleOnMinimize"), bool):
        prefs["showMiniCapsuleOnMinimize"] = raw["showMiniCapsuleOnMinimize"]
    if isinstance(raw.get("hoverPanelShowTodos"), bool):
        prefs["hoverPanelShowTodos"] = raw["hoverPanelShowTodos"]
    if "selectedDeviceId" in raw:
        prefs["selectedDeviceId"] = _normalize_device_id(raw.get("selectedDeviceId"))
    if isinstance(raw.get("bounds"), dict):
        prefs["bounds"] = raw["bounds"]
    if isinstance(raw.get("capsuleBounds"), dict):
        prefs["capsuleBounds"] = raw["capsuleBounds"]
    return prefs


def save_prefs(prefs: dict[str, Any]) -> dict[str, Any]:
    merged = default_prefs()
    merged.update(prefs)
    merged["theme"] = merged["theme"] if merged["theme"] in THEME_ALLOWED else "system"
    merged["windowMode"] = merged["windowMode"] if merged["windowMode"] in WINDOW_MODE_ALLOWED else "normal"
    merged["desktopIdleOpacity"] = min(1.0, max(0.25, float(merged["desktopIdleOpacity"])))
    merged["activeOpacity"] = min(1.0, max(0.40, float(merged["activeOpacity"])))
    merged["fontScale"] = min(1.25, max(0.85, round(float(merged["fontScale"]) * 20.0) / 20.0))
    merged["showRemoteTodos"] = bool(merged["showRemoteTodos"])
    merged["showCompleted"] = bool(merged["showCompleted"])
    merged["capsuleMetric"] = merged["capsuleMetric"] if merged["capsuleMetric"] in CAPSULE_METRIC_ALLOWED else "todayTotal"
    merged["capsuleShowTodoCount"] = bool(merged["capsuleShowTodoCount"])
    merged["showMiniCapsuleOnMinimize"] = bool(merged["showMiniCapsuleOnMinimize"])
    merged["hoverPanelShowTodos"] = bool(merged["hoverPanelShowTodos"])
    merged["selectedDeviceId"] = _normalize_device_id(merged.get("selectedDeviceId"))
    agy_sync.atomic_write_json(win_prefs_file(), merged, indent=2)
    return merged


# MARK: - 格式化工具（与 macOS TokenFormat 对齐）


def format_exact_int(val: int) -> str:
    return f"{int(val):,}"


def format_cn_compact(val: int) -> str:
    return agy_sync.format_cn_compact(int(val))


def format_duration(seconds: float) -> str:
    total = max(0, int(round(seconds)))
    if total == 0:
        return "0 分"
    if total < 60:
        return "< 1 分"
    if total >= 86400:
        days = total // 86400
        hours = (total % 86400) // 3600
        return f"{days} 天 {hours} 小时" if hours > 0 else f"{days} 天"
    if total >= 3600:
        hours = total // 3600
        mins = (total % 3600) // 60
        return f"{hours} 小时 {mins} 分" if mins > 0 else f"{hours} 小时"
    return f"{total // 60} 分"


def format_percent(ratio: float) -> str:
    return f"{ratio * 100.0:.1f}%"


def format_share_percent(ratio: float) -> str:
    if ratio <= 0:
        return "0%"
    if ratio < 0.001:
        return "<0.1%"
    return f"{ratio * 100.0:.1f}%"


def merged_duration(intervals: list[dict[str, Any]]) -> float:
    if not intervals:
        return 0.0
    pairs: list[tuple[float, float]] = []
    for iv in intervals:
        try:
            s = float(iv.get("start") or 0.0)
            e = float(iv.get("end") or 0.0)
            if e > s:
                pairs.append((s, e))
        except (TypeError, ValueError):
            continue
    if not pairs:
        return 0.0
    pairs.sort()
    total = 0.0
    cur_s, cur_e = pairs[0]
    for s, e in pairs[1:]:
        if s <= cur_e:
            if e > cur_e:
                cur_e = e
        else:
            total += max(0.0, cur_e - cur_s)
            cur_s, cur_e = s, e
    total += max(0.0, cur_e - cur_s)
    return total


def resolve_root_conv_id(conv_id: str, parents: dict[str, str]) -> str:
    cur = conv_id
    visited = {cur}
    while True:
        parent = (parents.get(cur) or "").strip()
        if not parent or parent in visited:
            break
        visited.add(parent)
        cur = parent
    return cur


def make_empty_totals() -> dict[str, int]:
    return {"calls": 0, "inputTokens": 0, "cacheReadTokens": 0, "outputTokens": 0}


def add_totals(dst: dict[str, int], src: dict[str, Any]) -> None:
    dst["calls"] += int(src.get("calls") or 0)
    dst["inputTokens"] += int(src.get("inputTokens") or 0)
    dst["cacheReadTokens"] += int(src.get("cacheReadTokens") or 0)
    dst["outputTokens"] += int(src.get("outputTokens") or 0)


def enrich_totals(raw: dict[str, int]) -> dict[str, Any]:
    inp = int(raw["inputTokens"])
    cr = int(raw["cacheReadTokens"])
    out = int(raw["outputTokens"])
    calls = int(raw["calls"])
    net = inp + out
    total = inp + cr + out
    prompt = inp + cr
    hit = (cr / prompt) if prompt > 0 else 0.0
    return {
        "calls": calls,
        "inputTokens": inp,
        "cacheReadTokens": cr,
        "outputTokens": out,
        "netTokens": net,
        "totalTokens": total,
        "cacheHitRate": hit,
    }


def monday_of_week(d: datetime.date) -> datetime.date:
    return d - datetime.timedelta(days=d.weekday())


def percentile(sorted_vals: list[int], p: float) -> int:
    if not sorted_vals:
        return 0
    idx = min(len(sorted_vals) - 1, max(0, int((len(sorted_vals) - 1) * p)))
    return sorted_vals[idx]


def format_hhmm_local(dt: datetime.datetime | None) -> str:
    if dt is None:
        return ""
    local_dt = dt.astimezone() if dt.tzinfo else dt
    return local_dt.strftime("%H:%M")


def parse_iso_dt(value: str) -> datetime.datetime | None:
    return agy_sync.parse_iso_to_local(value)


# MARK: - 核心服务状态与聚合


class AgyDockService:
    AUTO_REFRESH_INTERVAL = 30.0
    AUTO_SYNC_INTERVAL = 60.0

    def __init__(self, on_ui_state_changed: Callable[[], None] | None = None):
        self._data_lock = threading.RLock()
        self._scan_lock = threading.Lock()
        self._sync_lock = threading.Lock()

        self._on_ui_state_changed = on_ui_state_changed

        self._local_files: dict[str, dict] = {}
        self._local_titles: dict[str, str] = {}
        self._local_parents: dict[str, str] = {}
        self._remote_snapshots: list[dict] = []
        self._has_completed_initial_scan = False
        self._is_scanning = False
        self._last_scan_error: str | None = None
        self._last_updated_at: datetime.datetime | None = None

        self._is_syncing = False
        self._needs_follow_up_sync = False
        self._last_synced_at: datetime.datetime | None = None
        self._last_sync_error: str | None = None
        self._rclone_path: str | None = agy_sync.find_rclone()
        self._rclone_remotes: list[str] = []

        self._prefs = load_prefs()
        self._sync_config = agy_sync.load_or_create_sync_config()

        self.refresh_rclone_environment(async_fetch=False)

    def set_ui_change_callback(self, cb: Callable[[], None] | None) -> None:
        self._on_ui_state_changed = cb

    def _notify_ui_changed(self) -> None:
        cb = self._on_ui_state_changed
        if cb is not None:
            try:
                cb()
            except Exception:
                pass

    # MARK: 偏好设置

    def get_prefs(self) -> dict[str, Any]:
        with self._data_lock:
            return dict(self._prefs)

    def update_prefs(self, patch: dict[str, Any], notify: bool = True) -> dict[str, Any]:
        with self._data_lock:
            merged = dict(self._prefs)
            for k in (
                "theme",
                "windowMode",
                "desktopIdleOpacity",
                "activeOpacity",
                "fontScale",
                "fontChoice",
                "showRemoteTodos",
                "showCompleted",
                "capsuleMetric",
                "capsuleShowTodoCount",
                "showMiniCapsuleOnMinimize",
                "hoverPanelShowTodos",
                "selectedDeviceId",
                "bounds",
                "capsuleBounds",
            ):
                if k in patch:
                    merged[k] = patch[k]
            self._prefs = save_prefs(merged)
            out = dict(self._prefs)
        if notify:
            self._notify_ui_changed()
        return out

    def reset_capsule_prefs(self) -> dict[str, Any]:
        with self._data_lock:
            cur = dict(self._prefs)
            defaults = default_prefs()
            for k in ("capsuleMetric", "capsuleShowTodoCount", "showMiniCapsuleOnMinimize", "hoverPanelShowTodos"):
                cur[k] = defaults[k]
            self._prefs = save_prefs(cur)
            out = dict(self._prefs)
        self._notify_ui_changed()
        return out

    # MARK: 开机自启（Windows 注册表 HKCU\...\Run）

    @staticmethod
    def _launch_command_string() -> str:
        if getattr(sys, "frozen", False):
            return f'"{sys.executable}"'
        script_path = Path(__file__).resolve().parent / "agydock_win.py"
        exe = Path(sys.executable)
        pythonw = exe.with_name("pythonw.exe")
        runner = pythonw if pythonw.is_file() else exe
        return f'"{runner}" "{script_path}"'

    def get_launch_at_login(self) -> dict[str, Any]:
        cmd = self._launch_command_string()
        if sys.platform != "win32":
            return {"supported": False, "enabled": False, "command": cmd, "error": None}
        try:
            import winreg  # type: ignore
            with winreg.OpenKey(
                winreg.HKEY_CURRENT_USER,
                r"Software\Microsoft\Windows\CurrentVersion\Run",
                0,
                winreg.KEY_READ,
            ) as key:
                try:
                    val, _ = winreg.QueryValueEx(key, "AgyDock")
                    return {"supported": True, "enabled": bool(str(val).strip()), "command": str(val), "error": None}
                except FileNotFoundError:
                    return {"supported": True, "enabled": False, "command": cmd, "error": None}
        except Exception as exc:
            return {"supported": True, "enabled": False, "command": cmd, "error": str(exc)}

    def set_launch_at_login(self, enabled: bool) -> dict[str, Any]:
        if sys.platform != "win32":
            return {"supported": False, "enabled": False, "command": self._launch_command_string(), "error": "仅 Windows 环境支持注册表开机自启"}
        import winreg  # type: ignore
        with winreg.CreateKey(
            winreg.HKEY_CURRENT_USER,
            r"Software\Microsoft\Windows\CurrentVersion\Run",
        ) as key:
            if enabled:
                winreg.SetValueEx(key, "AgyDock", 0, winreg.REG_SZ, self._launch_command_string())
            else:
                try:
                    winreg.DeleteValue(key, "AgyDock")
                except FileNotFoundError:
                    pass
        self._notify_ui_changed()
        return self.get_launch_at_login()

    def reset_appearance(self) -> dict[str, Any]:
        with self._data_lock:
            cur = dict(self._prefs)
            defaults = default_prefs()
            for k in ("theme", "desktopIdleOpacity", "activeOpacity", "fontScale", "fontChoice"):
                cur[k] = defaults[k]
            self._prefs = save_prefs(cur)
            out = dict(self._prefs)
        self._notify_ui_changed()
        return out

    # MARK: 待办 CRUD 与来源过滤

    def _load_devices_name_map(self) -> dict[str, str]:
        with self._data_lock:
            cfg = dict(self._sync_config)
            remotes = list(self._remote_snapshots)
        mapping: dict[str, str] = {}
        for snap in remotes:
            did = str(snap.get("deviceId") or "").strip()
            dname = str(snap.get("deviceName") or "").strip()
            if did and dname:
                mapping[did] = dname
        # 读取磁盘上其余 token 快照补齐
        if cfg.get("enabled"):
            for snap in agy_sync.load_remote_snapshots(agy_sync.devices_sync_dir(), str(cfg.get("deviceId") or "")):
                did = str(snap.get("deviceId") or "").strip()
                dname = str(snap.get("deviceName") or "").strip()
                if did and dname and did not in mapping:
                    mapping[did] = dname
        did = str(cfg.get("deviceId") or "").strip()
        dname = str(cfg.get("deviceName") or "").strip()
        if did and dname:
            mapping[did] = dname
        return mapping

    def get_todos_payload(self) -> dict[str, Any]:
        items, _ = agy_sync.load_local_todos()
        cfg = agy_sync.load_or_create_sync_config()
        prefs = self.get_prefs()
        current_device_id = str(cfg.get("deviceId") or "").strip()
        show_remote = bool(prefs.get("showRemoteTodos", True))
        show_completed = bool(prefs.get("showCompleted", False))
        name_map = self._load_devices_name_map()

        remote_item_count = 0
        remote_open_count = 0
        enriched_all: list[dict[str, Any]] = []
        for raw in items:
            if not isinstance(raw, dict):
                continue
            item = dict(raw)
            is_local = agy_sync.is_local_todo_item(item, current_device_id)
            src_id = str(item.get("sourceDeviceId") or "").strip()
            resolved_name = name_map.get(src_id) or str(item.get("sourceDeviceName") or "").strip() or (src_id or "其他设备")
            item["isLocal"] = is_local
            item["resolvedDeviceName"] = str(cfg.get("deviceName") or "本机") if is_local else resolved_name
            if not is_local:
                remote_item_count += 1
                if not item.get("completed"):
                    remote_open_count += 1
            enriched_all.append(item)

        pool = enriched_all if show_remote else [i for i in enriched_all if i.get("isLocal")]

        seen_projects: set[str] = set()
        ordered_projects: list[str] = []
        open_count = 0
        open_by_project: dict[str, int] = {}
        grouped_visible: dict[str, list[dict[str, Any]]] = {}

        for item in pool:
            proj = str(item.get("project") or "通用待办")
            if proj not in seen_projects:
                seen_projects.add(proj)
                ordered_projects.append(proj)
            if not item.get("completed"):
                open_count += 1
                open_by_project[proj] = open_by_project.get(proj, 0) + 1
            if show_completed or not item.get("completed"):
                grouped_visible.setdefault(proj, []).append(item)

        sections = []
        for proj in ordered_projects:
            proj_items = grouped_visible.get(proj) or []
            if not proj_items:
                continue
            proj_items.sort(
                key=lambda x: (
                    1 if x.get("completed") else 0,
                    PRIORITY_ORDER.get(str(x.get("priority") or "none"), 4),
                    str(x.get("id") or ""),
                )
            )
            sections.append({"project": proj, "items": proj_items})

        return {
            "projects": [{"name": p, "openCount": open_by_project.get(p, 0)} for p in ordered_projects],
            "sections": sections,
            "openCount": open_count,
            "totalCount": len(pool),
            "remoteItemCount": remote_item_count,
            "remoteOpenCount": remote_open_count,
            "hasRemoteTodos": remote_item_count > 0,
            "showRemoteTodos": show_remote,
            "showCompleted": show_completed,
            "currentDeviceId": current_device_id,
        }

    def _next_todo_id(self, items: list[dict], tombstones: dict[str, str], cfg: dict[str, Any]) -> str:
        dev_id = str(cfg.get("deviceId") or "").strip()
        if cfg.get("enabled") and cfg.get("syncTodos", True) and dev_id:
            tag = agy_sync.short_device_tag(dev_id)
            prefix = f"todo-{tag}-"
            max_num = 0
            for item in items:
                raw_id = str(item.get("id") or "")
                if raw_id.startswith(prefix):
                    try:
                        max_num = max(max_num, int(raw_id[len(prefix):]))
                    except ValueError:
                        pass
            existing = {str(i.get("id") or "") for i in items}
            cand = max_num + 1
            while f"{prefix}{cand:03d}" in existing or f"{prefix}{cand:03d}" in tombstones:
                cand += 1
            return f"{prefix}{cand:03d}"

        max_num = 0
        for item in items:
            raw_id = str(item.get("id") or "")
            if raw_id.startswith("todo-"):
                try:
                    max_num = max(max_num, int(raw_id[5:]))
                except ValueError:
                    pass
        cand = max_num + 1
        existing = {str(i.get("id") or "") for i in items}
        while f"todo-{cand:03d}" in existing or f"todo-{cand:03d}" in tombstones:
            cand += 1
        return f"todo-{cand:03d}"

    def _save_todos_and_maybe_sync(self, items: list[dict], tombstones: dict[str, str] | None = None) -> None:
        agy_sync.atomic_write_json(agy_sync.todos_file(), {"version": 1, "items": items}, indent=2)
        if tombstones is not None:
            agy_sync.atomic_write_json(agy_sync.tombstones_file(), tombstones, indent=2)
        self._notify_ui_changed()
        cfg = agy_sync.load_or_create_sync_config()
        if cfg.get("enabled") and cfg.get("syncTodos", True):
            self.trigger_sync_async(force=True)

    def add_todo(self, payload: dict[str, Any]) -> dict[str, Any]:
        project = str(payload.get("project") or "").strip()
        title = str(payload.get("title") or "").strip()
        if not project or not title:
            raise ValueError("项目与标题不能为空")
        priority = str(payload.get("priority") or "medium").strip()
        if priority not in PRIORITY_ORDER:
            priority = "medium"
        summary = str(payload.get("summary") or "").strip()
        notes = str(payload.get("notes") or "")
        conv_title = str(payload.get("conversationTitle") or "").strip()
        conv_id = str(payload.get("conversationId") or "").strip()
        raw_checks = payload.get("checklistTexts") or []
        checklist = [
            {"id": f"c{idx + 1}", "text": str(t).strip(), "done": False}
            for idx, t in enumerate(raw_checks)
            if str(t).strip()
        ]
        items, tombstones = agy_sync.load_local_todos()
        cfg = agy_sync.load_or_create_sync_config()
        now = agy_sync.now_utc_iso()
        new_item = {
            "id": self._next_todo_id(items, tombstones, cfg),
            "project": project,
            "title": title,
            "priority": priority,
            "completed": False,
            "summary": summary,
            "checklist": checklist,
            "notes": notes,
            "conversationId": conv_id,
            "conversationTitle": conv_title,
            "externalLinks": [],
            "tags": [],
            "sourceDeviceId": str(cfg.get("deviceId") or "").strip(),
            "sourceDeviceName": str(cfg.get("deviceName") or "").strip(),
            "createdAt": now,
            "updatedAt": now,
        }
        items.append(new_item)
        self._save_todos_and_maybe_sync(items)
        return self.get_todos_payload()

    def update_todo(self, payload: dict[str, Any]) -> dict[str, Any]:
        todo_id = str(payload.get("id") or "").strip()
        project = str(payload.get("project") or "").strip()
        title = str(payload.get("title") or "").strip()
        if not todo_id or not project or not title:
            raise ValueError("参数不完整")
        priority = str(payload.get("priority") or "medium").strip()
        if priority not in PRIORITY_ORDER:
            priority = "medium"

        items, _ = agy_sync.load_local_todos()
        target = next((i for i in items if i.get("id") == todo_id), None)
        if target is None:
            raise ValueError(f"未找到待办：{todo_id}")

        old_done = {str(c.get("text") or ""): bool(c.get("done")) for c in (target.get("checklist") or [])}
        raw_checks = payload.get("checklistTexts") or []
        checklist = [
            {
                "id": f"c{idx + 1}",
                "text": str(t).strip(),
                "done": old_done.get(str(t).strip(), False),
            }
            for idx, t in enumerate(raw_checks)
            if str(t).strip()
        ]
        # 严格保留原 sourceDeviceId / sourceDeviceName，不覆盖原作者归属
        target["project"] = project
        target["title"] = title
        target["priority"] = priority
        target["summary"] = str(payload.get("summary") or "").strip()
        target["checklist"] = checklist
        target["notes"] = str(payload.get("notes") or "")
        target["conversationTitle"] = str(payload.get("conversationTitle") or "").strip()
        target["conversationId"] = str(payload.get("conversationId") or "").strip()
        target["updatedAt"] = agy_sync.now_utc_iso()
        self._save_todos_and_maybe_sync(items)
        return self.get_todos_payload()

    def toggle_todo(self, todo_id: str) -> dict[str, Any]:
        items, _ = agy_sync.load_local_todos()
        target = next((i for i in items if i.get("id") == todo_id), None)
        if target is None:
            raise ValueError(f"未找到待办：{todo_id}")
        target["completed"] = not bool(target.get("completed"))
        target["updatedAt"] = agy_sync.now_utc_iso()
        self._save_todos_and_maybe_sync(items)
        return self.get_todos_payload()

    def toggle_checklist(self, todo_id: str, check_id: str) -> dict[str, Any]:
        items, _ = agy_sync.load_local_todos()
        target = next((i for i in items if i.get("id") == todo_id), None)
        if target is None:
            raise ValueError(f"未找到待办：{todo_id}")
        checks = target.get("checklist") or []
        c_item = next((c for c in checks if c.get("id") == check_id), None)
        if c_item is None:
            raise ValueError(f"未找到验收项：{check_id}")
        c_item["done"] = not bool(c_item.get("done"))
        target["updatedAt"] = agy_sync.now_utc_iso()
        self._save_todos_and_maybe_sync(items)
        return self.get_todos_payload()

    def delete_todo(self, todo_id: str) -> dict[str, Any]:
        items, tombstones = agy_sync.load_local_todos()
        next_items = [i for i in items if i.get("id") != todo_id]
        if len(next_items) == len(items):
            raise ValueError(f"未找到待办：{todo_id}")
        tombstones[todo_id] = agy_sync.now_utc_iso()
        self._save_todos_and_maybe_sync(next_items, tombstones=tombstones)
        return self.get_todos_payload()

    # MARK: Token 扫描与聚合

    def ensure_initial_token_scan(self, force_full: bool = False) -> None:
        with self._data_lock:
            already = self._has_completed_initial_scan
            if not force_full and already and self._last_updated_at is not None:
                elapsed = (datetime.datetime.now(datetime.timezone.utc) - self._last_updated_at).total_seconds()
                if elapsed < self.AUTO_REFRESH_INTERVAL:
                    return
        self.refresh_tokens(force_full=force_full)

    def refresh_tokens(self, force_full: bool = False, notify: bool = False) -> None:
        if not self._scan_lock.acquire(blocking=False):
            return
        try:
            with self._data_lock:
                self._is_scanning = True
            err_msg: str | None = None
            try:
                files, titles, parents, _ = agy_sync.scan_local_tokens(force_full=force_full)
            except Exception as exc:
                files, titles, parents = {}, {}, {}
                err_msg = f"读取对话日志失败：{exc}"
            cfg = agy_sync.load_or_create_sync_config()
            remotes = (
                agy_sync.load_remote_snapshots(agy_sync.devices_sync_dir(), str(cfg.get("deviceId") or ""))
                if cfg.get("enabled")
                else []
            )
            with self._data_lock:
                self._local_files = files
                self._local_titles = titles
                self._local_parents = parents
                self._remote_snapshots = remotes
                self._sync_config = cfg
                self._last_scan_error = err_msg
                self._last_updated_at = datetime.datetime.now(datetime.timezone.utc)
                self._has_completed_initial_scan = True
        finally:
            with self._data_lock:
                self._is_scanning = False
            self._scan_lock.release()
        if notify:
            self._notify_ui_changed()

    def _reload_remote_device_snapshots_only(self) -> None:
        cfg = agy_sync.load_or_create_sync_config()
        remotes = (
            agy_sync.load_remote_snapshots(agy_sync.devices_sync_dir(), str(cfg.get("deviceId") or ""))
            if cfg.get("enabled")
            else []
        )
        with self._data_lock:
            self._sync_config = cfg
            self._remote_snapshots = remotes

    def _merge_device_data(self, selected_device_id: str | None):
        with self._data_lock:
            local_files = dict(self._local_files)
            local_titles = dict(self._local_titles)
            local_parents = dict(self._local_parents)
            remotes = list(self._remote_snapshots)
            cfg = dict(self._sync_config)
            local_updated_at = self._last_updated_at

        self_id = str(cfg.get("deviceId") or "")
        self_name = str(cfg.get("deviceName") or agy_sync.default_device_name())
        self_platform = agy_sync.current_platform_name()
        local_updated_iso = (local_updated_at or datetime.datetime.now(datetime.timezone.utc)).strftime("%Y-%m-%dT%H:%M:%SZ")

        devices = [
            {
                "id": self_id,
                "name": self_name,
                "platform": self_platform,
                "updatedAt": local_updated_iso,
                "conversationCount": len(local_files),
                "isLocal": True,
            }
        ]
        for snap in sorted(remotes, key=lambda s: str(s.get("deviceName") or "").lower()):
            devices.append(
                {
                    "id": str(snap.get("deviceId") or ""),
                    "name": str(snap.get("deviceName") or ""),
                    "platform": str(snap.get("platform") or ""),
                    "updatedAt": str(snap.get("updatedAt") or ""),
                    "conversationCount": len(snap.get("files") or {}),
                    "isLocal": False,
                }
            )

        if selected_device_id and not any(d["id"] == selected_device_id for d in devices):
            selected_device_id = None

        merged_files: dict[str, dict] = {}
        merged_titles: dict[str, str] = {}
        merged_parents: dict[str, str] = {}
        conv_origin: dict[str, tuple[str, bool, int]] = {}

        def absorb(files: dict, titles: dict, parents: dict, dev_name: str, is_local: bool) -> None:
            for k, v in (parents or {}).items():
                if v and k not in merged_parents:
                    merged_parents[k] = v
            for k, v in (titles or {}).items():
                if v and k not in merged_titles:
                    merged_titles[k] = v
            for conv_id, entry in (files or {}).items():
                sz = int(entry.get("fileSize") or 0)
                existing = merged_files.get(conv_id)
                if existing is not None:
                    ex_sz = int(existing.get("fileSize") or 0)
                    if sz > ex_sz:
                        merged_files[conv_id] = entry
                        conv_origin[conv_id] = (dev_name, is_local, sz)
                        if titles and titles.get(conv_id):
                            merged_titles[conv_id] = titles[conv_id]
                        if parents and parents.get(conv_id):
                            merged_parents[conv_id] = parents[conv_id]
                    elif sz == ex_sz and is_local:
                        conv_origin[conv_id] = (dev_name, True, sz)
                else:
                    merged_files[conv_id] = entry
                    conv_origin[conv_id] = (dev_name, is_local, sz)

        if selected_device_id:
            if selected_device_id == self_id:
                absorb(local_files, local_titles, local_parents, self_name, True)
            else:
                target = next((s for s in remotes if s.get("deviceId") == selected_device_id), None)
                if target is not None:
                    absorb(
                        target.get("files") or {},
                        target.get("titles") or {},
                        target.get("parents") or {},
                        str(target.get("deviceName") or ""),
                        False,
                    )
        else:
            absorb(local_files, local_titles, local_parents, self_name, True)
            for snap in remotes:
                absorb(
                    snap.get("files") or {},
                    snap.get("titles") or {},
                    snap.get("parents") or {},
                    str(snap.get("deviceName") or ""),
                    False,
                )

        origin_by_root: dict[str, tuple[str, bool]] = {}
        for conv_id, (dname, is_loc, _) in conv_origin.items():
            root_id = resolve_root_conv_id(conv_id, merged_parents)
            prev = origin_by_root.get(root_id)
            if prev is None or (not prev[1] and is_loc):
                origin_by_root[root_id] = (dname, is_loc)

        return merged_files, merged_titles, merged_parents, origin_by_root, devices, selected_device_id

    def _aggregate_stats(
        self,
        files: dict[str, dict],
        titles: dict[str, str],
        parents: dict[str, str],
        origins: dict[str, tuple[str, bool]],
        range_key: str,
    ) -> dict[str, Any]:
        days_map = {"today": 1, "last7Days": 7, "last30Days": 30, "all": None}
        day_count = days_map.get(range_key, 7)
        today = datetime.date.today()
        min_day_key = (today - datetime.timedelta(days=day_count - 1)).strftime("%Y-%m-%d") if day_count else None

        overall = make_empty_totals()
        by_day: dict[str, dict[str, int]] = {}
        by_model: dict[str, dict[str, int]] = {}
        by_root_conv: dict[str, dict[str, int]] = {}
        active_convs: set[str] = set()

        for conv_id, entry in files.items():
            conv_touched = False
            root_id = resolve_root_conv_id(conv_id, parents)
            for day, bucket in (entry.get("byDay") or {}).items():
                if min_day_key and (day == "unknown" or day < min_day_key):
                    continue
                conv_touched = True
                bt = bucket.get("totals") or {}
                add_totals(overall, bt)
                if day != "unknown":
                    dt = by_day.setdefault(day, make_empty_totals())
                    add_totals(dt, bt)
                for model, mt in (bucket.get("byModel") or {}).items():
                    agg = by_model.setdefault(model, make_empty_totals())
                    add_totals(agg, mt)
                ct = by_root_conv.setdefault(root_id, make_empty_totals())
                add_totals(ct, bt)
            if conv_touched:
                active_convs.add(conv_id)

        daily_rows = []
        for day in sorted((d for d in by_day if d != "unknown"), reverse=True):
            daily_rows.append(
                {
                    "day": day,
                    "shortLabel": day[5:] if len(day) >= 10 else day,
                    "totals": enrich_totals(by_day[day]),
                }
            )

        overall_enriched = enrich_totals(overall)
        denom = max(1, overall_enriched["totalTokens"])
        model_rows = []
        for model, raw_t in by_model.items():
            et = enrich_totals(raw_t)
            model_rows.append({"model": model, "totals": et, "share": et["totalTokens"] / denom})
        model_rows.sort(key=lambda r: (-r["totals"]["totalTokens"], r["model"]))

        top_convs = []
        for root_id, raw_t in by_root_conv.items():
            et = enrich_totals(raw_t)
            origin = origins.get(root_id)
            top_convs.append(
                {
                    "conversationId": root_id,
                    "title": titles.get(root_id) or root_id[:8],
                    "totals": et,
                    "deviceName": origin[0] if origin else "",
                    "isLocalDevice": origin[1] if origin else True,
                }
            )
        top_convs.sort(key=lambda c: -c["totals"]["totalTokens"])

        return {
            "range": range_key,
            "totals": overall_enriched,
            "activeConversationCount": len(active_convs),
            "totalConversationCount": len(files),
            "dailyRows": daily_rows,
            "modelRows": model_rows,
            "topConversations": top_convs[:5],
        }

    def _build_overview_bundle(
        self,
        files: dict[str, dict],
        titles: dict[str, str],
        parents: dict[str, str],
    ) -> tuple[dict[str, Any], list[dict], list[dict], list[dict]]:
        overall = make_empty_totals()
        by_day: dict[str, dict[str, int]] = {}
        by_model: dict[str, dict[str, int]] = {}
        intervals_by_root: dict[str, list[dict]] = {}

        for conv_id, entry in files.items():
            root_id = resolve_root_conv_id(conv_id, parents)
            for day, bucket in (entry.get("byDay") or {}).items():
                bt = bucket.get("totals") or {}
                add_totals(overall, bt)
                ivs = bucket.get("activeIntervals") or []
                if ivs:
                    intervals_by_root.setdefault(root_id, []).extend(ivs)
                if day != "unknown":
                    dt = by_day.setdefault(day, make_empty_totals())
                    add_totals(dt, bt)
                for model, mt in (bucket.get("byModel") or {}).items():
                    agg = by_model.setdefault(model, make_empty_totals())
                    add_totals(agg, mt)

        by_day_enriched = {day: enrich_totals(raw) for day, raw in by_day.items()}
        peak_day = ""
        peak_tokens = 0
        for day, et in by_day_enriched.items():
            if et["totalTokens"] > peak_tokens:
                peak_tokens = et["totalTokens"]
                peak_day = day

        longest_id = ""
        longest_secs = 0.0
        for root_id, ivs in intervals_by_root.items():
            secs = merged_duration(ivs)
            if secs > longest_secs:
                longest_secs = secs
                longest_id = root_id
        longest_title = (titles.get(longest_id) or longest_id[:8]) if longest_id else ""

        active_day_keys = {d for d, et in by_day_enriched.items() if et["totalTokens"] > 0}
        sorted_dates = sorted(datetime.date.fromisoformat(d) for d in active_day_keys)
        longest_streak = 0
        run = 0
        prev_d: datetime.date | None = None
        for d in sorted_dates:
            if prev_d is not None and (d - prev_d).days == 1:
                run += 1
            else:
                run = 1
            longest_streak = max(longest_streak, run)
            prev_d = d

        today = datetime.date.today()
        cursor = today
        if cursor.strftime("%Y-%m-%d") not in active_day_keys:
            cursor = today - datetime.timedelta(days=1)
        current_streak = 0
        while cursor.strftime("%Y-%m-%d") in active_day_keys:
            current_streak += 1
            cursor = cursor - datetime.timedelta(days=1)

        overall_enriched = enrich_totals(overall)
        denom = max(1, overall_enriched["totalTokens"])
        top_models = []
        for model, raw_m in by_model.items():
            et = enrich_totals(raw_m)
            top_models.append({"model": model, "totals": et, "share": et["totalTokens"] / denom})
        top_models.sort(key=lambda r: -r["totals"]["totalTokens"])

        # 52 周热力图（周一为每列第一格）
        non_zero = sorted(et["totalTokens"] for et in by_day_enriched.values() if et["totalTokens"] > 0)
        q25 = percentile(non_zero, 0.25)
        q50 = percentile(non_zero, 0.50)
        q75 = percentile(non_zero, 0.75)

        def heat_level(tok: int) -> int:
            if tok <= 0:
                return 0
            if tok <= q25:
                return 1
            if tok <= q50:
                return 2
            if tok <= q75:
                return 3
            return 4

        cur_week_start = monday_of_week(today)
        week_count = 52
        heatmap_weeks = []
        last_labeled_month = -1
        for idx in range(week_count):
            offset_weeks = idx - (week_count - 1)
            week_start = cur_week_start + datetime.timedelta(weeks=offset_weeks)
            cells = []
            month_label = None
            for day_idx in range(7):
                d = week_start + datetime.timedelta(days=day_idx)
                if d > today:
                    cells.append(None)
                    continue
                dk = d.strftime("%Y-%m-%d")
                tot = by_day_enriched.get(dk) or enrich_totals(make_empty_totals())
                cells.append({"day": dk, "totals": tot, "level": heat_level(tot["totalTokens"])})
                if d.day <= 7 and d.month != last_labeled_month and month_label is None:
                    month_label = f"{d.month}月"
                    last_labeled_month = d.month
            if idx == 0 and month_label is None:
                first_cell = next((c for c in cells if c is not None), None)
                if first_cell:
                    m = datetime.date.fromisoformat(first_cell["day"]).month
                    month_label = f"{m}月"
                    last_labeled_month = m
            heatmap_weeks.append({"index": idx, "monthLabel": month_label, "cells": cells})

        # 12 周柱状图
        weekly_bars = []
        for idx in range(12):
            offset_weeks = idx - 11
            ws = cur_week_start + datetime.timedelta(weeks=offset_weeks)
            w_raw = make_empty_totals()
            for day_idx in range(7):
                dk = (ws + datetime.timedelta(days=day_idx)).strftime("%Y-%m-%d")
                if dk in by_day:
                    add_totals(w_raw, by_day[dk])
            weekly_bars.append(
                {
                    "weekStart": ws.strftime("%Y-%m-%d"),
                    "label": f"{ws.month}/{ws.day}",
                    "totals": enrich_totals(w_raw),
                }
            )

        # 累计曲线
        running = 0
        cum_points = []
        for dk in sorted(by_day_enriched.keys()):
            day_tok = by_day_enriched[dk]["totalTokens"]
            running += day_tok
            cum_points.append(
                {
                    "day": dk,
                    "shortLabel": dk[5:] if len(dk) >= 10 else dk,
                    "cumulativeTokens": running,
                    "dayTokens": day_tok,
                }
            )

        overview = {
            "totalTokens": overall_enriched["totalTokens"],
            "netTokens": overall_enriched["netTokens"],
            "inputTokens": overall_enriched["inputTokens"],
            "cacheReadTokens": overall_enriched["cacheReadTokens"],
            "outputTokens": overall_enriched["outputTokens"],
            "peakDay": peak_day,
            "peakDayTokens": peak_tokens,
            "longestActiveSeconds": longest_secs,
            "longestConversationTitle": longest_title,
            "currentStreakDays": current_streak,
            "longestStreakDays": longest_streak,
            "cacheHitRate": overall_enriched["cacheHitRate"],
            "totalCalls": overall_enriched["calls"],
            "totalConversations": len(files),
            "topModels": top_models,
        }
        return overview, heatmap_weeks, weekly_bars, cum_points

    def _build_analysis_snapshot(
        self,
        files: dict[str, dict],
        titles: dict[str, str],
        parents: dict[str, str],
        origins: dict[str, tuple[str, bool]],
        window_days: int,
        offset: int,
        dimension: str,
    ) -> dict[str, Any]:
        days_count = 30 if window_days == 30 else 7
        offset = max(0, int(offset))
        today = datetime.date.today()
        end_date = today - datetime.timedelta(days=offset * days_count)
        start_date = end_date - datetime.timedelta(days=days_count - 1)
        day_dates = [start_date + datetime.timedelta(days=i) for i in range(days_count)]
        day_keys = [d.strftime("%Y-%m-%d") for d in day_dates]
        day_key_set = set(day_keys)
        start_day_key = day_keys[0] if day_keys else ""

        earliest_day_key: str | None = None
        window_raw = make_empty_totals()
        day_totals_map: dict[str, dict[str, int]] = {}
        cat_by_day: dict[str, dict[str, int]] = {}
        cat_totals: dict[str, int] = {}

        conv_totals: dict[str, dict[str, int]] = {}
        conv_intervals: dict[str, list[dict]] = {}
        conv_models: dict[str, dict[str, int]] = {}

        for conv_id, entry in files.items():
            has_parent = bool((parents.get(conv_id) or "").strip())
            root_id = resolve_root_conv_id(conv_id, parents)
            for day, bucket in (entry.get("byDay") or {}).items():
                bt = bucket.get("totals") or {}
                bt_total = int(bt.get("inputTokens") or 0) + int(bt.get("cacheReadTokens") or 0) + int(bt.get("outputTokens") or 0)
                if day != "unknown" and (bt_total > 0 or int(bucket.get("userMessages") or 0) > 0):
                    if earliest_day_key is None or day < earliest_day_key:
                        earliest_day_key = day
                if day not in day_key_set:
                    continue

                add_totals(window_raw, bt)
                ivs = bucket.get("activeIntervals") or []
                if ivs:
                    conv_intervals.setdefault(root_id, []).extend(ivs)
                dt = day_totals_map.setdefault(day, make_empty_totals())
                add_totals(dt, bt)
                ct = conv_totals.setdefault(root_id, make_empty_totals())
                add_totals(ct, bt)

                dc = cat_by_day.setdefault(day, {})
                by_model = bucket.get("byModel") or {}
                if dimension == "source":
                    for model, mt in by_model.items():
                        cat = "上下文压缩" if model == "(checkpoint)" else ("子智能体" if has_parent else "聊天")
                        v = int(mt.get("inputTokens") or 0) + int(mt.get("cacheReadTokens") or 0) + int(mt.get("outputTokens") or 0)
                        dc[cat] = dc.get(cat, 0) + v
                        cat_totals[cat] = cat_totals.get(cat, 0) + v
                elif dimension == "model":
                    for model, mt in by_model.items():
                        v = int(mt.get("inputTokens") or 0) + int(mt.get("cacheReadTokens") or 0) + int(mt.get("outputTokens") or 0)
                        dc[model] = dc.get(model, 0) + v
                        cat_totals[model] = cat_totals.get(model, 0) + v
                else:
                    cr = int(bt.get("cacheReadTokens") or 0)
                    inp = int(bt.get("inputTokens") or 0)
                    out = int(bt.get("outputTokens") or 0)
                    dc["缓存读取"] = dc.get("缓存读取", 0) + cr
                    dc["新输入"] = dc.get("新输入", 0) + inp
                    dc["输出"] = dc.get("输出", 0) + out
                    cat_totals["缓存读取"] = cat_totals.get("缓存读取", 0) + cr
                    cat_totals["新输入"] = cat_totals.get("新输入", 0) + inp
                    cat_totals["输出"] = cat_totals.get("输出", 0) + out

                cm = conv_models.setdefault(root_id, {})
                for model, mt in by_model.items():
                    v = int(mt.get("inputTokens") or 0) + int(mt.get("cacheReadTokens") or 0) + int(mt.get("outputTokens") or 0)
                    cm[model] = cm.get(model, 0) + v

        if dimension == "source":
            ordered_cats = ["聊天", "子智能体", "上下文压缩"]
            remap_other = False
        elif dimension == "tokenType":
            ordered_cats = ["缓存读取", "新输入", "输出"]
            remap_other = False
        else:
            sorted_models = [k for k, _ in sorted(cat_totals.items(), key=lambda kv: -kv[1])]
            if len(sorted_models) > 5:
                ordered_cats = sorted_models[:5] + ["其他"]
                remap_other = True
            else:
                ordered_cats = sorted_models
                remap_other = False

        top_model_set = {c for c in ordered_cats if c != "其他"}
        final_cat_totals = {c: 0 for c in ordered_cats}
        for cat, val in cat_totals.items():
            if remap_other and cat not in top_model_set:
                final_cat_totals["其他"] = final_cat_totals.get("其他", 0) + val
            elif cat in final_cat_totals:
                final_cat_totals[cat] += val

        window_enriched = enrich_totals(window_raw)
        denom = max(1, window_enriched["totalTokens"])
        legend = []
        for idx, cat in enumerate(ordered_cats):
            val = final_cat_totals.get(cat, 0)
            if dimension == "model" and val == 0:
                continue
            legend.append(
                {
                    "id": cat,
                    "category": cat,
                    "tokens": val,
                    "share": val / denom,
                    "colorIndex": idx,
                }
            )

        columns = []
        for key, d in zip(day_keys, day_dates):
            dt_e = enrich_totals(day_totals_map.get(key) or make_empty_totals())
            raw_cats = cat_by_day.get(key) or {}
            merged_cats: dict[str, int] = {}
            for cat, val in raw_cats.items():
                target_cat = "其他" if (remap_other and cat not in top_model_set) else cat
                merged_cats[target_cat] = merged_cats.get(target_cat, 0) + val
            segments = []
            for idx, cat in enumerate(ordered_cats):
                val = merged_cats.get(cat, 0)
                if val > 0:
                    segments.append({"id": f"{key}-{cat}", "category": cat, "tokens": val, "colorIndex": idx})
            columns.append(
                {
                    "day": key,
                    "shortLabel": f"{d.month}月{d.day}日",
                    "totalTokens": dt_e["totalTokens"],
                    "totals": dt_e,
                    "segments": segments,
                }
            )

        conversations = []
        for root_id, raw_ct in conv_totals.items():
            ct_e = enrich_totals(raw_ct)
            top_m = [
                {"model": m, "tokens": t}
                for m, t in sorted((conv_models.get(root_id) or {}).items(), key=lambda kv: -kv[1])[:3]
            ]
            origin = origins.get(root_id)
            conversations.append(
                {
                    "conversationId": root_id,
                    "title": titles.get(root_id) or root_id[:8],
                    "totals": ct_e,
                    "share": ct_e["totalTokens"] / denom,
                    "activeSeconds": merged_duration(conv_intervals.get(root_id) or []),
                    "topModels": top_m,
                    "deviceName": origin[0] if origin else "",
                    "isLocalDevice": origin[1] if origin else True,
                }
            )
        conversations.sort(key=lambda c: -c["totals"]["totalTokens"])

        can_go_prev = bool(earliest_day_key and start_day_key and start_day_key > earliest_day_key)
        return {
            "startDateLabel": start_date.strftime("%Y/%m/%d"),
            "endDateLabel": end_date.strftime("%Y/%m/%d"),
            "canGoPrev": can_go_prev,
            "canGoNext": offset > 0,
            "windowTotals": window_enriched,
            "columns": columns,
            "legend": legend,
            "conversations": conversations,
        }

    def _build_weekly_groups(self, files: dict[str, dict], parents: dict[str, str]) -> list[dict]:
        cur_week_start = monday_of_week(datetime.date.today())
        groups = []
        for w_idx in range(6):
            ws = cur_week_start - datetime.timedelta(weeks=w_idx)
            we = ws + datetime.timedelta(days=6)
            week_keys = {(ws + datetime.timedelta(days=d)).strftime("%Y-%m-%d") for d in range(7)}

            total_tokens = 0
            total_calls = 0
            user_msgs = 0
            tool_count = 0
            max_day = ""
            by_source: dict[str, int] = {}
            by_model: dict[str, int] = {}

            for conv_id, entry in files.items():
                has_parent = bool((parents.get(conv_id) or "").strip())
                for day, bucket in (entry.get("byDay") or {}).items():
                    if day not in week_keys:
                        continue
                    bt = bucket.get("totals") or {}
                    b_tot = int(bt.get("inputTokens") or 0) + int(bt.get("cacheReadTokens") or 0) + int(bt.get("outputTokens") or 0)
                    total_tokens += b_tot
                    total_calls += int(bt.get("calls") or 0)
                    user_msgs += int(bucket.get("userMessages") or 0)
                    tool_count += sum(int(c or 0) for c in (bucket.get("toolCalls") or {}).values())
                    if b_tot > 0 and day > max_day:
                        max_day = day
                    for model, mt in (bucket.get("byModel") or {}).items():
                        mtot = int(mt.get("inputTokens") or 0) + int(mt.get("cacheReadTokens") or 0) + int(mt.get("outputTokens") or 0)
                        src = "上下文压缩" if model == "(checkpoint)" else ("子智能体" if has_parent else "聊天")
                        by_source[src] = by_source.get(src, 0) + mtot
                        by_model[model] = by_model.get(model, 0) + mtot

            range_label = f"{ws.month}/{ws.day} – {we.month}/{we.day}"
            if max_day:
                md = datetime.date.fromisoformat(max_day)
                cutoff_label = f"截至 {md.month}月{md.day}日"
            else:
                cutoff_label = "该周期"
            subtitle = (
                f"{cutoff_label} · {format_exact_int(total_calls)} 次调用 · "
                f"{format_exact_int(tool_count)} 次工具 · {format_exact_int(user_msgs)} 条提问"
            )
            denom = max(1, total_tokens)
            source_items = []
            for src in ("聊天", "子智能体", "上下文压缩"):
                val = by_source.get(src, 0)
                if val > 0:
                    source_items.append({"id": f"src-{src}", "label": src, "share": val / denom, "tokens": val})
            model_items = []
            for model, val in sorted(by_model.items(), key=lambda kv: -kv[1])[:4]:
                if val > 0:
                    model_items.append({"id": f"model-{model}", "label": model, "share": val / denom, "tokens": val})

            groups.append(
                {
                    "id": ws.strftime("%Y-%m-%d"),
                    "rangeLabel": range_label,
                    "subtitle": subtitle,
                    "totalTokens": total_tokens,
                    "totalCalls": total_calls,
                    "userMessages": user_msgs,
                    "toolCallCount": tool_count,
                    "sourceItems": source_items,
                    "modelItems": model_items,
                }
            )
        return groups

    def _build_tool_chart(self, files: dict[str, dict], window_days: int) -> dict[str, Any]:
        days_count = 30 if window_days == 30 else 7
        today = datetime.date.today()
        start_date = today - datetime.timedelta(days=days_count - 1)
        dates = [start_date + datetime.timedelta(days=i) for i in range(days_count)]
        keys = [d.strftime("%Y-%m-%d") for d in dates]
        labels = [f"{d.month}月{d.day}日" for d in dates]
        key_set = set(keys)

        tool_totals: dict[str, int] = {}
        daily_by_tool: dict[str, dict[str, int]] = {}
        grand_total = 0

        for entry in files.values():
            for day, bucket in (entry.get("byDay") or {}).items():
                if day not in key_set:
                    continue
                for tool, cnt in (bucket.get("toolCalls") or {}).items():
                    c = int(cnt or 0)
                    if c <= 0:
                        continue
                    tool_totals[tool] = tool_totals.get(tool, 0) + c
                    dm = daily_by_tool.setdefault(day, {})
                    dm[tool] = dm.get(tool, 0) + c
                    grand_total += c

        sorted_tools = [k for k, _ in sorted(tool_totals.items(), key=lambda kv: (-kv[1], kv[0]))]
        top_tools = sorted_tools[:3]
        top_set = set(top_tools)
        series = []
        for idx, tool in enumerate(top_tools):
            vals = [daily_by_tool.get(k, {}).get(tool, 0) for k in keys]
            series.append({"id": tool, "label": tool, "colorIndex": idx, "values": vals, "total": sum(vals)})
        if len(sorted_tools) > 3:
            vals = [sum(v for t, v in daily_by_tool.get(k, {}).items() if t not in top_set) for k in keys]
            s = sum(vals)
            if s > 0:
                series.append({"id": "__other__", "label": "其他", "colorIndex": 3, "values": vals, "total": s})

        return {
            "totalCount": grand_total,
            "metricTitle": "工具调用",
            "subtitleCountText": f"工具调用 {format_exact_int(grand_total)} 次",
            "dayKeys": keys,
            "dayLabels": labels,
            "series": series,
        }

    def _build_message_chart(
        self,
        files: dict[str, dict],
        parents: dict[str, str],
        window_days: int,
        dimension: str,
    ) -> dict[str, Any]:
        days_count = 30 if window_days == 30 else 7
        today = datetime.date.today()
        start_date = today - datetime.timedelta(days=days_count - 1)
        dates = [start_date + datetime.timedelta(days=i) for i in range(days_count)]
        keys = [d.strftime("%Y-%m-%d") for d in dates]
        labels = [f"{d.month}月{d.day}日" for d in dates]
        key_set = set(keys)

        daily_user_msgs: dict[str, int] = {}
        daily_by_cat: dict[str, dict[str, int]] = {}
        cat_totals: dict[str, int] = {}
        total_user_msgs = 0
        total_model_calls = 0

        for conv_id, entry in files.items():
            has_parent = bool((parents.get(conv_id) or "").strip())
            for day, bucket in (entry.get("byDay") or {}).items():
                if day not in key_set:
                    continue
                um = int(bucket.get("userMessages") or 0)
                if um > 0:
                    daily_user_msgs[day] = daily_user_msgs.get(day, 0) + um
                    total_user_msgs += um
                for model, mt in (bucket.get("byModel") or {}).items():
                    c = int(mt.get("calls") or 0)
                    if c <= 0:
                        continue
                    total_model_calls += c
                    if dimension == "source":
                        cat = "上下文压缩" if model == "(checkpoint)" else ("子智能体" if has_parent else "聊天回复")
                    else:
                        cat = model
                    dm = daily_by_cat.setdefault(day, {})
                    dm[cat] = dm.get(cat, 0) + c
                    cat_totals[cat] = cat_totals.get(cat, 0) + c

        series = []
        if dimension == "source":
            user_vals = [daily_user_msgs.get(k, 0) for k in keys]
            if total_user_msgs > 0:
                series.append({"id": "用户提问", "label": "用户提问", "colorIndex": 0, "values": user_vals, "total": total_user_msgs})
            for idx, src in enumerate(("聊天回复", "子智能体", "上下文压缩")):
                vals = [daily_by_cat.get(k, {}).get(src, 0) for k in keys]
                s = sum(vals)
                if s > 0:
                    series.append({"id": src, "label": src, "colorIndex": idx + 1, "values": vals, "total": s})
            return {
                "totalCount": total_user_msgs + total_model_calls,
                "metricTitle": "消息与调用",
                "subtitleCountText": f"用户提问 {format_exact_int(total_user_msgs)} 条 · 模型调用 {format_exact_int(total_model_calls)} 次",
                "dayKeys": keys,
                "dayLabels": labels,
                "series": series,
            }

        sorted_models = [k for k, _ in sorted(cat_totals.items(), key=lambda kv: (-kv[1], kv[0]))]
        top_models = sorted_models[:4]
        top_set = set(top_models)
        for idx, m in enumerate(top_models):
            vals = [daily_by_cat.get(k, {}).get(m, 0) for k in keys]
            series.append({"id": m, "label": m, "colorIndex": idx, "values": vals, "total": sum(vals)})
        if len(sorted_models) > 4:
            vals = [sum(v for m, v in daily_by_cat.get(k, {}).items() if m not in top_set) for k in keys]
            s = sum(vals)
            if s > 0:
                series.append({"id": "__other_models__", "label": "其他", "colorIndex": 4, "values": vals, "total": s})

        return {
            "totalCount": total_model_calls,
            "metricTitle": "模型调用",
            "subtitleCountText": f"另含用户提问 {format_exact_int(total_user_msgs)} 条",
            "dayKeys": keys,
            "dayLabels": labels,
            "series": series,
        }

    def _build_summary_text(
        self,
        sub_tab: str,
        devices: list[dict],
        selected_device_id: str | None,
        stats: dict[str, Any],
        overview: dict[str, Any],
        analysis: dict[str, Any],
        weekly_groups: list[dict],
        tool_chart: dict[str, Any],
        msg_chart: dict[str, Any],
        tool_window: int,
        msg_window: int,
        msg_dim: str,
    ) -> str:
        if len(devices) <= 1:
            scope_title = "Antigravity"
        elif selected_device_id:
            dev = next((d for d in devices if d["id"] == selected_device_id), None)
            scope_title = f"Antigravity（{dev['name']}）" if dev else "Antigravity"
        else:
            scope_title = f"Antigravity（全部 {len(devices)} 台设备）"

        range_labels = {"today": "今日", "last7Days": "近 7 天", "last30Days": "近 30 天", "all": "全部"}
        if sub_tab == "stats":
            t = stats["totals"]
            lines = [
                f"{scope_title} Token 统计（{range_labels.get(stats['range'], '近 7 天')}）",
                f"- 总 Token：{format_exact_int(t['totalTokens'])}（{format_cn_compact(t['totalTokens'])}）",
                f"- 净消耗（新输入+输出）：{format_exact_int(t['netTokens'])}（入 {format_exact_int(t['inputTokens'])} · 出 {format_exact_int(t['outputTokens'])}）",
                f"- 缓存读取：{format_exact_int(t['cacheReadTokens'])}（命中率 {format_percent(t['cacheHitRate'])}）",
                f"- 调用次数：{format_exact_int(t['calls'])} · 覆盖会话：{stats['activeConversationCount']}（共 {stats['totalConversationCount']}）",
            ]
            if stats["dailyRows"]:
                lines.append("")
                lines.append("每日明细：")
                for row in stats["dailyRows"][:7]:
                    rt = row["totals"]
                    lines.append(
                        f"- {row['day']}：总 {format_exact_int(rt['totalTokens'])} | 入 {format_exact_int(rt['inputTokens'])} | "
                        f"缓存 {format_exact_int(rt['cacheReadTokens'])} | 出 {format_exact_int(rt['outputTokens'])} | {format_exact_int(rt['calls'])} 次"
                    )
            if stats["modelRows"]:
                lines.append("")
                lines.append("模型分布（Top 6）：")
                for row in stats["modelRows"][:6]:
                    lines.append(f"- {row['model']}：{format_exact_int(row['totals']['totalTokens'])}（{format_percent(row['share'])}）")
            return "\n".join(lines)

        lines = [
            f"{scope_title} 使用统计（共 {overview['totalConversations']} 个会话）",
            f"- 累计 Token：{format_cn_compact(overview['totalTokens'])}（{format_exact_int(overview['totalTokens'])}）",
            f"- 净消耗（新输入+输出）：{format_cn_compact(overview['netTokens'])}（入 {format_cn_compact(overview['inputTokens'])} · 出 {format_cn_compact(overview['outputTokens'])}）",
            f"- 峰值日：{overview['peakDay']}（{format_cn_compact(overview['peakDayTokens'])}）",
            f"- 最长聊天时长：{format_duration(overview['longestActiveSeconds'])}",
            f"- 连续天数：当前 {overview['currentStreakDays']} 天 / 最长 {overview['longestStreakDays']} 天",
            f"- 缓存命中率：{format_percent(overview['cacheHitRate'])}（共 {format_exact_int(overview['totalCalls'])} 次调用）",
        ]
        if analysis["startDateLabel"]:
            lines.append("")
            lines.append(
                f"当前分析窗口（{analysis['startDateLabel']} – {analysis['endDateLabel']}）："
                f"{format_cn_compact(analysis['windowTotals']['totalTokens'])}"
            )
            for item in analysis["legend"][:6]:
                lines.append(f"- {item['category']}：{format_share_percent(item['share'])}（{format_cn_compact(item['tokens'])}）")
        if sub_tab == "analysis":
            latest_week = next((w for w in weekly_groups if w["totalTokens"] > 0), None)
            if latest_week:
                lines.append("")
                lines.append(f"本周用量（{latest_week['rangeLabel']}）：{format_cn_compact(latest_week['totalTokens'])}（{latest_week['subtitle']}）")
            if tool_chart["series"]:
                lines.append("")
                lines.append(f"工具活动（{tool_window} 天，共 {format_exact_int(tool_chart['totalCount'])} 次）：")
                for s in tool_chart["series"]:
                    lines.append(f"- {s['label']}：{format_exact_int(s['total'])} 次")
            if msg_chart["series"]:
                dim_label = "按来源" if msg_dim == "source" else "按模型"
                lines.append("")
                lines.append(f"消息与调用（{msg_window} 天 · {dim_label}，{msg_chart['subtitleCountText']}）：")
                for s in msg_chart["series"]:
                    lines.append(f"- {s['label']}：{format_exact_int(s['total'])}")
        return "\n".join(lines)

    @staticmethod
    def _resolve_scope_label(devices: list[dict], selected_device_id: str | None, fallback_device_name: str) -> str:
        if selected_device_id:
            dev = next((d for d in devices if d["id"] == selected_device_id), None)
            if dev is not None:
                name = str(dev.get("name") or "").strip()
                return name or fallback_device_name or "本机"
        if len(devices) > 1:
            return f"全部 {len(devices)} 台设备"
        return (fallback_device_name or "").strip() or "本机"

    def get_token_payload(self, params: dict[str, Any] | None = None) -> dict[str, Any]:
        p = params or {}
        if not self._has_completed_initial_scan:
            self.ensure_initial_token_scan(force_full=False)

        has_explicit_device = "deviceId" in p
        if has_explicit_device:
            selected_device_id = _normalize_device_id(p.get("deviceId"))
        else:
            selected_device_id = _normalize_device_id(self.get_prefs().get("selectedDeviceId"))

        range_key = p.get("range") if p.get("range") in ("today", "last7Days", "last30Days", "all") else "last7Days"
        sub_tab = p.get("subTab") if p.get("subTab") in ("stats", "overview", "analysis") else "stats"
        analysis_window = 30 if str(p.get("analysisWindow")) == "30" else 7
        try:
            analysis_offset = max(0, int(p.get("analysisOffset") or 0))
        except (TypeError, ValueError):
            analysis_offset = 0
        analysis_dim = p.get("analysisDimension") if p.get("analysisDimension") in ("source", "model", "tokenType") else "source"
        tool_window = 30 if str(p.get("toolWindow")) == "30" else 7
        msg_window = 30 if str(p.get("messageWindow")) == "30" else 7
        msg_dim = p.get("messageDimension") if p.get("messageDimension") in ("model", "source") else "model"

        files, titles, parents, origins, devices, actual_sel = self._merge_device_data(selected_device_id)
        if not has_explicit_device and selected_device_id is not None and actual_sel is None and self._has_completed_initial_scan:
            self.update_prefs({"selectedDeviceId": None}, notify=False)
        stats = self._aggregate_stats(files, titles, parents, origins, range_key)
        overview, heatmap_weeks, weekly_bars, cum_points = self._build_overview_bundle(files, titles, parents)
        analysis = self._build_analysis_snapshot(files, titles, parents, origins, analysis_window, analysis_offset, analysis_dim)
        weekly_groups = self._build_weekly_groups(files, parents)
        tool_chart = self._build_tool_chart(files, tool_window)
        msg_chart = self._build_message_chart(files, parents, msg_window, msg_dim)

        summary_text = self._build_summary_text(
            sub_tab=sub_tab,
            devices=devices,
            selected_device_id=actual_sel,
            stats=stats,
            overview=overview,
            analysis=analysis,
            weekly_groups=weekly_groups,
            tool_chart=tool_chart,
            msg_chart=msg_chart,
            tool_window=tool_window,
            msg_window=msg_window,
            msg_dim=msg_dim,
        )

        with self._data_lock:
            is_scanning = self._is_scanning
            last_err = self._last_scan_error
            last_updated = self._last_updated_at

        if len(devices) <= 1:
            scope_badge = f"本地 {overview['totalConversations']} 会话"
        elif actual_sel:
            dev = next((d for d in devices if d["id"] == actual_sel), None)
            scope_badge = f"{dev['name']} · {overview['totalConversations']} 会话" if dev else f"本地 {overview['totalConversations']} 会话"
        else:
            scope_badge = f"全部 {len(devices)} 台设备 · {overview['totalConversations']} 会话"

        last_updated_text = f"更新于 {format_hhmm_local(last_updated)}" if last_updated else "尚未扫描"

        return {
            "isScanning": is_scanning,
            "lastError": last_err,
            "lastUpdatedText": last_updated_text,
            "scopeBadgeText": scope_badge,
            "devices": devices,
            "selectedDeviceId": actual_sel,
            "stats": stats,
            "overview": overview,
            "heatmapWeeks": heatmap_weeks,
            "weeklyBars": weekly_bars,
            "cumulativePoints": cum_points,
            "analysis": analysis,
            "weeklyGroups": weekly_groups,
            "toolActivityChart": tool_chart,
            "messageActivityChart": msg_chart,
            "summaryText": summary_text,
            "capsuleMetrics": self.get_capsule_metrics_map(selected_device_id=actual_sel),
        }

    # MARK: 云同步

    def refresh_rclone_environment(self, async_fetch: bool = True) -> None:
        exe = agy_sync.find_rclone()
        with self._data_lock:
            self._rclone_path = exe
        if not exe:
            with self._data_lock:
                self._rclone_remotes = []
            return

        def _probe():
            rc, out, _ = agy_sync.run_rclone(exe, ["listremotes"])
            remotes = [line.strip() for line in out.splitlines() if line.strip()] if rc == 0 else []
            with self._data_lock:
                self._rclone_remotes = remotes

        if async_fetch:
            threading.Thread(target=_probe, daemon=True).start()
        else:
            _probe()

    def get_sync_status(self) -> dict[str, Any]:
        cfg = agy_sync.load_or_create_sync_config()
        with self._data_lock:
            self._sync_config = cfg
            is_syncing = self._is_syncing
            last_synced = self._last_synced_at
            last_err = self._last_sync_error
            rclone_path = self._rclone_path
            remotes = list(self._rclone_remotes)
        last_synced_text = f"云同步于 {format_hhmm_local(last_synced)}" if last_synced else "尚未云同步"
        return {
            "config": cfg,
            "isSyncing": is_syncing,
            "lastSyncedText": last_synced_text,
            "lastSyncError": last_err,
            "rclonePath": rclone_path,
            "configuredRemotes": remotes,
        }

    def update_sync_config(self, patch: dict[str, Any]) -> dict[str, Any]:
        cur = agy_sync.load_or_create_sync_config()
        prev_sync_todos = bool(cur.get("syncTodos", True))
        if "enabled" in patch:
            cur["enabled"] = bool(patch["enabled"])
        if "syncTodos" in patch:
            cur["syncTodos"] = bool(patch["syncTodos"])
        if "deviceName" in patch:
            name = str(patch["deviceName"] or "").strip()
            cur["deviceName"] = name or agy_sync.default_device_name()
        if "remote" in patch:
            rem = str(patch["remote"] or "").strip()
            cur["remote"] = rem or "gdrive:AgyDockSync"
        agy_sync.atomic_write_json(agy_sync.sync_config_file(), cur, indent=2)
        with self._data_lock:
            self._sync_config = cur

        should_trigger = bool(cur["enabled"]) and bool(patch.get("triggerSync", True))
        # 若只是把 syncTodos 从开改成关，不额外触发一次同步
        if "syncTodos" in patch and prev_sync_todos and not cur["syncTodos"] and "enabled" not in patch and "remote" not in patch:
            should_trigger = False

        self._reload_remote_device_snapshots_only()
        self._notify_ui_changed()
        if should_trigger:
            self.trigger_sync_async(force=True)
        return self.get_sync_status()

    def sync_if_needed(self, min_interval: float = AUTO_SYNC_INTERVAL) -> bool:
        cfg = agy_sync.load_or_create_sync_config()
        if not cfg.get("enabled"):
            return False
        with self._data_lock:
            if self._is_syncing:
                self._needs_follow_up_sync = True
                return False
            if self._last_synced_at is not None:
                elapsed = (datetime.datetime.now(datetime.timezone.utc) - self._last_synced_at).total_seconds()
                if elapsed < min_interval:
                    return False
        self.trigger_sync_async(force=False)
        return True

    def trigger_sync_async(self, force: bool = True) -> bool:
        cfg = agy_sync.load_or_create_sync_config()
        if not cfg.get("enabled") and not force:
            return False
        with self._data_lock:
            if self._is_syncing:
                self._needs_follow_up_sync = True
                return False
            self._is_syncing = True
            self._last_sync_error = None
            self._needs_follow_up_sync = False
        threading.Thread(target=self._run_sync_worker, args=(force,), daemon=True).start()
        return True

    def _run_sync_worker(self, force: bool) -> None:
        while True:
            with self._sync_lock:
                err = self._perform_sync_once()
            with self._data_lock:
                if err:
                    self._last_sync_error = err
                else:
                    self._last_sync_error = None
                    self._last_synced_at = datetime.datetime.now(datetime.timezone.utc)
                follow_up = self._needs_follow_up_sync
                self._needs_follow_up_sync = False
                if not follow_up:
                    self._is_syncing = False
                    break
        self._reload_remote_device_snapshots_only()
        self._notify_ui_changed()

    def _perform_sync_once(self) -> str | None:
        cfg = agy_sync.load_or_create_sync_config()
        rclone_exe = agy_sync.find_rclone()
        with self._data_lock:
            self._rclone_path = rclone_exe
        if not rclone_exe:
            return "未检测到 rclone，请先在 PowerShell 安装并完成 Google Drive 授权"

        remote_base = str(cfg.get("remote") or "").strip().rstrip("/")
        if not remote_base:
            return "远端同步路径不能为空（例如 gdrive:AgyDockSync）"

        agy_sync.devices_sync_dir().mkdir(parents=True, exist_ok=True)
        agy_sync.todos_sync_dir().mkdir(parents=True, exist_ok=True)

        device_id = str(cfg["deviceId"])
        device_name = str(cfg["deviceName"])
        sync_todos = bool(cfg.get("syncTodos", True))

        files, titles, parents, _ = agy_sync.scan_local_tokens(force_full=False)
        with self._data_lock:
            self._local_files = files
            self._local_titles = titles
            self._local_parents = parents
            self._last_updated_at = datetime.datetime.now(datetime.timezone.utc)
            self._has_completed_initial_scan = True

        token_snap = {
            "version": 1,
            "deviceId": device_id,
            "deviceName": device_name,
            "platform": agy_sync.current_platform_name(),
            "updatedAt": agy_sync.now_utc_iso(),
            "files": files,
            "titles": titles,
            "parents": parents,
        }
        local_token_path = agy_sync.devices_sync_dir() / f"{device_id}.json"
        agy_sync.atomic_write_json(local_token_path, token_snap, indent=None)

        steps = [
            (["copyto", str(local_token_path), f"{remote_base}/devices/{device_id}.json"], "上传本机 Token 快照"),
            (["copy", f"{remote_base}/devices", str(agy_sync.devices_sync_dir()), "--exclude", f"{device_id}.json"], "拉取其他设备 Token 快照"),
        ]

        local_items, local_tombstones = agy_sync.load_local_todos()
        local_todo_path = agy_sync.todos_sync_dir() / f"{device_id}.json"
        todo_snap = None
        if sync_todos:
            todo_snap = {
                "version": 1,
                "deviceId": device_id,
                "deviceName": device_name,
                "platform": agy_sync.current_platform_name(),
                "updatedAt": agy_sync.now_utc_iso(),
                "items": local_items,
                "tombstones": local_tombstones,
            }
            agy_sync.atomic_write_json(local_todo_path, todo_snap, indent=None)
            steps.extend([
                (["copyto", str(local_todo_path), f"{remote_base}/todos/{device_id}.json"], "上传本机待办快照"),
                (["copy", f"{remote_base}/todos", str(agy_sync.todos_sync_dir()), "--exclude", f"{device_id}.json"], "拉取其他设备待办快照"),
            ])

        for rargs, desc in steps:
            rc, _, stderr = agy_sync.run_rclone(rclone_exe, rargs)
            if rc != 0:
                err_text = (stderr or "").strip()
                if "didn't find section in config file" in err_text:
                    return "未在 rclone 中找到远端配置，请先运行 rclone config 创建同名 Google Drive 远端"
                last_line = err_text.splitlines()[-1] if err_text else f"退出码 {rc}"
                return f"{desc}失败：{last_line}"

        if sync_todos and todo_snap is not None:
            remote_todos = agy_sync.load_remote_snapshots(agy_sync.todos_sync_dir(), device_id)
            merged_items, merged_tombstones, changed = agy_sync.merge_todos(
                local_items,
                local_tombstones,
                remote_todos,
                local_device_id=device_id,
                local_device_name=device_name,
            )
            if changed:
                agy_sync.atomic_write_json(agy_sync.todos_file(), {"version": 1, "items": merged_items}, indent=2)
                agy_sync.atomic_write_json(agy_sync.tombstones_file(), merged_tombstones, indent=2)
                todo_snap["items"] = merged_items
                todo_snap["tombstones"] = merged_tombstones
                todo_snap["updatedAt"] = agy_sync.now_utc_iso()
                agy_sync.atomic_write_json(local_todo_path, todo_snap, indent=None)
                agy_sync.run_rclone(rclone_exe, ["copyto", str(local_todo_path), f"{remote_base}/todos/{device_id}.json"])

        return None

    def open_data_dir(self) -> None:
        d = agy_sync.todo_dir()
        d.mkdir(parents=True, exist_ok=True)
        if sys.platform == "win32":
            os.startfile(str(d))  # type: ignore[attr-defined]
        elif sys.platform == "darwin":
            subprocess.Popen(["open", str(d)])
        else:
            subprocess.Popen(["xdg-open", str(d)])

    def get_capsule_metrics_map(self, selected_device_id: Any = _UNSET) -> dict[str, str]:
        if not self._has_completed_initial_scan:
            self.ensure_initial_token_scan(force_full=False)
        req_sel = (
            _normalize_device_id(self.get_prefs().get("selectedDeviceId"))
            if selected_device_id is _UNSET
            else _normalize_device_id(selected_device_id)
        )
        files, titles, parents, origins, devices, actual_sel = self._merge_device_data(req_sel)
        stats_today = self._aggregate_stats(files, titles, parents, origins, "today")
        stats_all = self._aggregate_stats(files, titles, parents, origins, "all")
        with self._data_lock:
            device_name = str(self._sync_config.get("deviceName") or agy_sync.default_device_name())
        scope_label = self._resolve_scope_label(devices, actual_sel, device_name)
        if not self._has_completed_initial_scan and stats_all["totals"]["calls"] == 0:
            return {"todayTotal": "—", "allTotal": "—", "todayNet": "—", "scopeLabel": scope_label}
        return {
            "todayTotal": format_cn_compact(stats_today["totals"]["totalTokens"]),
            "allTotal": format_cn_compact(stats_all["totals"]["totalTokens"]),
            "todayNet": format_cn_compact(stats_today["totals"]["netTokens"]),
            "scopeLabel": scope_label,
        }

    def get_capsule_summary_payload(self, is_main_visible: bool = True) -> dict[str, Any]:
        if not self._has_completed_initial_scan:
            self.ensure_initial_token_scan(force_full=False)

        prefs = self.get_prefs()
        req_sel = _normalize_device_id(prefs.get("selectedDeviceId"))
        files, titles, parents, origins, devices, actual_sel = self._merge_device_data(req_sel)
        if req_sel is not None and actual_sel is None and self._has_completed_initial_scan:
            prefs = self.update_prefs({"selectedDeviceId": None}, notify=False)
        stats_today = self._aggregate_stats(files, titles, parents, origins, "today")
        stats_7d = self._aggregate_stats(files, titles, parents, origins, "last7Days")
        stats_all = self._aggregate_stats(files, titles, parents, origins, "all")

        metric = prefs.get("capsuleMetric") or "todayTotal"
        if not self._has_completed_initial_scan and stats_all["totals"]["calls"] == 0:
            capsule_text = "—"
        elif metric == "allTotal":
            capsule_text = format_cn_compact(stats_all["totals"]["totalTokens"])
        elif metric == "todayNet":
            capsule_text = format_cn_compact(stats_today["totals"]["netTokens"])
        else:
            capsule_text = format_cn_compact(stats_today["totals"]["totalTokens"])

        with self._data_lock:
            device_name = str(self._sync_config.get("deviceName") or agy_sync.default_device_name())
        scope_label = self._resolve_scope_label(devices, actual_sel, device_name)

        todos_payload = self.get_todos_payload()
        flat_open: list[dict[str, Any]] = []
        for sec in todos_payload.get("sections") or []:
            for item in sec.get("items") or []:
                if not item.get("completed"):
                    flat_open.append(item)
        flat_open.sort(
            key=lambda x: (
                PRIORITY_ORDER.get(str(x.get("priority") or "none"), 4),
                str(x.get("id") or ""),
            )
        )
        top_todos = [
            {
                "id": it.get("id"),
                "project": it.get("project"),
                "title": it.get("title"),
                "priority": it.get("priority") or "none",
            }
            for it in flat_open[:2]
        ]

        with self._data_lock:
            is_scanning = self._is_scanning

        return {
            "version": APP_VERSION,
            "scopeLabel": scope_label,
            "selectedDeviceId": actual_sel,
            "devices": devices,
            "deviceCount": len(devices),
            "deviceName": device_name,
            "capsuleValueText": capsule_text,
            "capsuleMetric": metric,
            "capsuleShowTodoCount": bool(prefs.get("capsuleShowTodoCount", False)),
            "showMiniCapsuleOnMinimize": bool(prefs.get("showMiniCapsuleOnMinimize", True)),
            "hoverPanelShowTodos": bool(prefs.get("hoverPanelShowTodos", True)),
            "openTodoCount": int(todos_payload.get("openCount") or 0),
            "topOpenTodos": top_todos,
            "isMainWindowVisible": bool(is_main_visible),
            "windowMode": prefs.get("windowMode") or "normal",
            "isScanning": is_scanning,
            "sync": self.get_sync_status(),
            "launchAtLogin": self.get_launch_at_login(),
            "preview": {
                "today": stats_today,
                "last7Days": stats_7d,
                "all": stats_all,
            },
            "prefs": prefs,
        }

    def get_bootstrap_payload(self, token_params: dict[str, Any] | None = None) -> dict[str, Any]:
        return {
            "version": APP_VERSION,
            "platform": agy_sync.current_platform_name(),
            "prefs": self.get_prefs(),
            "todos": self.get_todos_payload(),
            "token": self.get_token_payload(token_params),
            "sync": self.get_sync_status(),
            "launchAtLogin": self.get_launch_at_login(),
            "capsuleMetrics": self.get_capsule_metrics_map(),
        }


# MARK: - 本地 HTTP Server（随机端口 + X-AgyDock-Token 防 CSRF）


class AgyDockHTTPServer:
    def __init__(
        self,
        service: AgyDockService,
        window_actions: dict[str, Callable[..., Any]] | None = None,
        ui_dir: Path = UI_DIR_PATH,
        port: int = 0,
    ):
        self.service = service
        self.window_actions = window_actions or {}
        self.ui_dir = ui_dir
        self.api_token = secrets.token_hex(24)

        handler_cls = functools.partial(
            _AgyDockRequestHandler,
            service=self.service,
            window_actions=self.window_actions,
            ui_dir=self.ui_dir,
            api_token=self.api_token,
        )
        self.httpd = ThreadingHTTPServer(("127.0.0.1", int(port)), handler_cls)
        self.port = int(self.httpd.server_address[1])
        self.url = f"http://127.0.0.1:{self.port}/"
        self._thread: threading.Thread | None = None

    def start(self) -> None:
        if self._thread is not None:
            return
        self._thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        try:
            self.httpd.shutdown()
            self.httpd.server_close()
        except Exception:
            pass


class _AgyDockRequestHandler(BaseHTTPRequestHandler):
    def __init__(
        self,
        *args,
        service: AgyDockService,
        window_actions: dict[str, Callable[..., Any]],
        ui_dir: Path,
        api_token: str,
        **kwargs,
    ):
        self.service = service
        self.window_actions = window_actions
        self.ui_dir = ui_dir
        self.api_token = api_token
        super().__init__(*args, **kwargs)

    def log_message(self, format: str, *args) -> None:
        return

    def _send_json(self, status: int, data: Any) -> None:
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _read_json_body(self) -> dict[str, Any]:
        length = int(self.headers.get("Content-Length") or "0")
        if length <= 0:
            return {}
        if length > 2 * 1024 * 1024:
            raise ValueError("请求体过大")
        raw = self.rfile.read(length)
        if not raw:
            return {}
        obj = json.loads(raw.decode("utf-8"))
        if not isinstance(obj, dict):
            raise ValueError("请求体必须是 JSON 对象")
        return obj

    def _require_token(self) -> bool:
        got = self.headers.get("X-AgyDock-Token") or ""
        if not secrets.compare_digest(got, self.api_token):
            self._send_json(HTTPStatus.FORBIDDEN, {"error": "Invalid or missing X-AgyDock-Token"})
            return False
        return True

    def _serve_static(self, rel_path: str) -> None:
        safe_rel = "index.html" if rel_path in ("", "/") else rel_path.lstrip("/")
        if ".." in Path(safe_rel).parts:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        file_path = (self.ui_dir / safe_rel).resolve()
        try:
            file_path.relative_to(self.ui_dir.resolve())
        except ValueError:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        if not file_path.is_file():
            self.send_error(HTTPStatus.NOT_FOUND)
            return

        if safe_rel.endswith(".html"):
            html = file_path.read_text(encoding="utf-8")
            injected = html.replace("__AGYDOCK_TOKEN__", self.api_token)
            body = injected.encode("utf-8")
            mime = "text/html; charset=utf-8"
        else:
            body = file_path.read_bytes()
            mime, _ = mimetypes.guess_type(str(file_path))
            if mime and mime.startswith("text/"):
                mime = f"{mime}; charset=utf-8"
            elif safe_rel.endswith(".js"):
                mime = "application/javascript; charset=utf-8"
            elif safe_rel.endswith(".css"):
                mime = "text/css; charset=utf-8"
            else:
                mime = mime or "application/octet-stream"

        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path
        qs = {k: v[-1] for k, v in parse_qs(parsed.query).items() if v}

        try:
            if path == "/api/health":
                self._send_json(HTTPStatus.OK, {"ok": True, "platform": agy_sync.current_platform_name()})
                return
            if path == "/api/bootstrap":
                self._send_json(HTTPStatus.OK, self.service.get_bootstrap_payload(qs))
                return
            if path == "/api/todos":
                self._send_json(HTTPStatus.OK, self.service.get_todos_payload())
                return
            if path == "/api/token":
                self._send_json(HTTPStatus.OK, self.service.get_token_payload(qs))
                return
            if path == "/api/sync/status":
                self._send_json(HTTPStatus.OK, self.service.get_sync_status())
                return
            if path == "/api/prefs":
                self._send_json(HTTPStatus.OK, self.service.get_prefs())
                return
            if path == "/api/capsule-summary":
                vis_fn = self.window_actions.get("is_main_visible")
                is_vis = bool(vis_fn()) if vis_fn else True
                self._send_json(HTTPStatus.OK, self.service.get_capsule_summary_payload(is_main_visible=is_vis))
                return
            self._serve_static(path)
        except Exception as exc:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": str(exc)})

    def do_POST(self) -> None:
        if not self._require_token():
            return
        parsed = urlparse(self.path)
        path = parsed.path
        try:
            body = self._read_json_body()
            if path == "/api/todos/add":
                self._send_json(HTTPStatus.OK, self.service.add_todo(body))
                return
            if path == "/api/todos/update":
                self._send_json(HTTPStatus.OK, self.service.update_todo(body))
                return
            if path == "/api/todos/toggle":
                self._send_json(HTTPStatus.OK, self.service.toggle_todo(str(body.get("id") or "")))
                return
            if path == "/api/todos/toggle-check":
                self._send_json(
                    HTTPStatus.OK,
                    self.service.toggle_checklist(str(body.get("todoId") or ""), str(body.get("checkId") or "")),
                )
                return
            if path == "/api/todos/delete":
                self._send_json(HTTPStatus.OK, self.service.delete_todo(str(body.get("id") or "")))
                return
            if path == "/api/token/refresh":
                force_full = bool(body.get("forceFull"))
                if force_full or body.get("immediate"):
                    self.service.refresh_tokens(force_full=force_full, notify=True)
                else:
                    self.service.ensure_initial_token_scan(force_full=False)
                if body.get("withSync"):
                    self.service.sync_if_needed(min_interval=0)
                self._send_json(HTTPStatus.OK, self.service.get_token_payload(body.get("params") or {}))
                return
            if path == "/api/sync/config":
                status = self.service.update_sync_config(body)
                self._send_json(HTTPStatus.OK, status)
                return
            if path == "/api/sync/now":
                force = bool(body.get("force", True))
                if force:
                    self.service.trigger_sync_async(force=True)
                else:
                    self.service.sync_if_needed()
                self._send_json(HTTPStatus.OK, self.service.get_sync_status())
                return
            if path == "/api/sync/refresh-env":
                self.service.refresh_rclone_environment(async_fetch=False)
                self._send_json(HTTPStatus.OK, self.service.get_sync_status())
                return
            if path == "/api/prefs":
                if body.get("resetAppearance"):
                    prefs = self.service.reset_appearance()
                elif body.get("resetCapsule"):
                    prefs = self.service.reset_capsule_prefs()
                else:
                    prefs = self.service.update_prefs(body)
                cb = self.window_actions.get("apply_prefs")
                if cb:
                    cb(prefs)
                self._send_json(HTTPStatus.OK, prefs)
                return
            if path == "/api/system/launch-at-login":
                res = self.service.set_launch_at_login(bool(body.get("enabled")))
                self._send_json(HTTPStatus.OK, res)
                return
            if path == "/api/window/mode":
                mode = str(body.get("windowMode") or "normal")
                prefs = self.service.update_prefs({"windowMode": mode})
                cb = self.window_actions.get("apply_prefs")
                if cb:
                    cb(prefs)
                self._send_json(HTTPStatus.OK, prefs)
                return
            if path == "/api/window/opacity":
                hovered = bool(body.get("hovered", False))
                focused = bool(body.get("focused", True))
                preview = body.get("previewOpacity")
                cb = self.window_actions.get("set_opacity_state")
                if cb:
                    cb(hovered=hovered, focused=focused, preview=preview)
                self._send_json(HTTPStatus.OK, {"ok": True})
                return
            if path == "/api/window/minimize":
                cb = self.window_actions.get("minimize")
                if cb:
                    cb()
                self._send_json(HTTPStatus.OK, {"ok": True})
                return
            if path == "/api/window/show":
                cb = self.window_actions.get("show")
                if cb:
                    cb(
                        section=body.get("section"),
                        open_settings_tab=body.get("openSettingsTab"),
                        sub_tab=body.get("subTab"),
                        token_range=body.get("range"),
                        project=body.get("project"),
                    )
                self._send_json(HTTPStatus.OK, {"ok": True})
                return
            if path == "/api/window/toggle-main":
                show = bool(body.get("visible", True))
                cb = self.window_actions.get("show" if show else "minimize")
                if cb:
                    if show:
                        cb(
                            section=body.get("section"),
                            open_settings_tab=body.get("openSettingsTab"),
                            sub_tab=body.get("subTab"),
                            token_range=body.get("range"),
                            project=body.get("project"),
                        )
                    else:
                        cb()
                self._send_json(HTTPStatus.OK, {"ok": True, "visible": show})
                return
            if path == "/api/window/quit":
                cb = self.window_actions.get("quit")
                if cb:
                    threading.Thread(target=cb, daemon=True).start()
                self._send_json(HTTPStatus.OK, {"ok": True})
                return
            if path == "/api/capsule/hover-panel":
                cb = self.window_actions.get("hover_panel")
                if cb:
                    cb(action=str(body.get("action") or "open"), source=str(body.get("source") or "capsule"))
                self._send_json(HTTPStatus.OK, {"ok": True})
                return
            if path == "/api/capsule/bounds":
                prefs = self.service.update_prefs({"capsuleBounds": body.get("bounds")}, notify=False)
                self._send_json(HTTPStatus.OK, prefs)
                return
            if path == "/api/window/open-data-dir":
                self.service.open_data_dir()
                self._send_json(HTTPStatus.OK, {"ok": True})
                return

            self._send_json(HTTPStatus.NOT_FOUND, {"error": f"Unknown endpoint: {path}"})
        except ValueError as exc:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
        except Exception as exc:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": str(exc)})
