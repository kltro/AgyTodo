#!/usr/bin/env python3
"""
AgyDock Windows 桌面端主入口：
- 默认启动 Edge WebView2 原生窗口（pywebview）+ 系统托盘（pystray）+ Win32 三态窗口层级/透明度/深浅色标题栏控制
- 支持最小化后显示迷你 Token 胶囊（capsule.html），悬停或从托盘唤起快捷控制面板（quickpanel.html）
- 若命令行传入 --web-only，则仅启动本地 HTTP+JSON 服务并打印访问 URL（便于调试与无桌面环境预览）
- 若命令行传入 --self-test，则执行打包完整性与本地 API 冒烟测试后退出 0（供 CI 构建门禁使用）
"""

from __future__ import annotations

import argparse
import ctypes
import json
import os
import queue
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path

from backend import AgyDockHTTPServer, AgyDockService, UI_DIR_PATH, agy_sync


def resource_base_dir() -> Path:
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS)
    return Path(__file__).resolve().parent


def app_icon_path() -> Path | None:
    p = resource_base_dir() / "app.ico"
    if p.is_file():
        return p
    alt = Path(__file__).resolve().parent / "app.ico"
    return alt if alt.is_file() else None


class Win32WindowController:
    """封装 Win32 原生窗口置顶/贴桌面层、WS_EX_LAYERED 透明度、TOOLWINDOW/Win11 圆角与 DWM 深浅色标题栏。"""

    HWND_TOPMOST = -1
    HWND_NOTOPMOST = -2
    HWND_BOTTOM = 1
    SWP_NOMOVE = 0x0002
    SWP_NOSIZE = 0x0001
    SWP_NOZORDER = 0x0004
    SWP_NOACTIVATE = 0x0010
    SWP_FRAMECHANGED = 0x0020

    GWL_EXSTYLE = -20
    WS_EX_LAYERED = 0x00080000
    WS_EX_TOOLWINDOW = 0x00000080
    WS_EX_APPWINDOW = 0x00040000
    LWA_ALPHA = 0x00000002

    DWMWA_USE_IMMERSIVE_DARK_MODE = 20
    DWMWA_WINDOW_CORNER_PREFERENCE = 33
    DWMWA_BORDER_COLOR = 34
    DWMWA_CAPTION_COLOR = 35
    DWMWA_TEXT_COLOR = 36
    DWMWCP_ROUND = 2

    WM_SETICON = 0x0080
    ICON_SMALL = 0
    ICON_BIG = 1
    IMAGE_ICON = 1
    LR_LOADFROMFILE = 0x0010

    def __init__(self) -> None:
        self.hwnd: int | None = None
        self.is_win32 = sys.platform == "win32"
        self._hicon_small: int | None = None
        self._hicon_big: int | None = None

    @staticmethod
    def enable_dpi_awareness() -> None:
        if sys.platform != "win32":
            return
        try:
            ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
        except Exception:
            try:
                ctypes.windll.user32.SetProcessDPIAware()
            except Exception:
                pass

    @staticmethod
    def is_system_dark_mode() -> bool:
        if sys.platform != "win32":
            return True
        try:
            import winreg  # type: ignore
            with winreg.OpenKey(
                winreg.HKEY_CURRENT_USER,
                r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
            ) as key:
                val, _ = winreg.QueryValueEx(key, "AppsUseLightTheme")
                return int(val) == 0
        except Exception:
            return True

    @staticmethod
    def get_dpi_scale(hwnd: int | None = None) -> float:
        if sys.platform != "win32":
            return 1.0
        try:
            user32 = ctypes.windll.user32
            dpi = 0
            if hwnd:
                dpi = int(user32.GetDpiForWindow(ctypes.c_void_p(hwnd)))
            if dpi <= 0:
                dpi = int(user32.GetDpiForSystem())
            if dpi > 0:
                return max(1.0, float(dpi) / 96.0)
        except Exception:
            pass
        return 1.0

    @staticmethod
    def find_hwnd(title: str) -> int | None:
        if sys.platform != "win32":
            return None
        try:
            hwnd = ctypes.windll.user32.FindWindowW(None, title)
            return int(hwnd) if hwnd else None
        except Exception:
            return None

    @staticmethod
    def get_work_area() -> tuple[int, int, int, int]:
        if sys.platform != "win32":
            return (0, 0, 1440, 900)
        try:
            class RECT(ctypes.Structure):
                _fields_ = [
                    ("left", ctypes.c_long),
                    ("top", ctypes.c_long),
                    ("right", ctypes.c_long),
                    ("bottom", ctypes.c_long),
                ]

            rect = RECT()
            ctypes.windll.user32.SystemParametersInfoW(0x0030, 0, ctypes.byref(rect), 0)  # SPI_GETWORKAREA
            return (rect.left, rect.top, rect.right, rect.bottom)
        except Exception:
            return (0, 0, 1440, 900)

    @classmethod
    def get_logical_work_area(cls, hwnd: int | None = None) -> tuple[int, int, int, int]:
        wl, wt, wr, wb = cls.get_work_area()
        scale = cls.get_dpi_scale(hwnd)
        return (
            int(round(wl / scale)),
            int(round(wt / scale)),
            int(round(wr / scale)),
            int(round(wb / scale)),
        )

    @classmethod
    def get_window_logical_bounds(cls, hwnd: int | None) -> tuple[int, int, int, int] | None:
        if sys.platform != "win32" or not hwnd:
            return None
        try:
            class RECT(ctypes.Structure):
                _fields_ = [
                    ("left", ctypes.c_long),
                    ("top", ctypes.c_long),
                    ("right", ctypes.c_long),
                    ("bottom", ctypes.c_long),
                ]

            rc = RECT()
            if not ctypes.windll.user32.GetWindowRect(ctypes.c_void_p(hwnd), ctypes.byref(rc)):
                return None
            scale = cls.get_dpi_scale(hwnd)
            return (
                int(round(rc.left / scale)),
                int(round(rc.top / scale)),
                max(1, int(round((rc.right - rc.left) / scale))),
                max(1, int(round((rc.bottom - rc.top) / scale))),
            )
        except Exception:
            return None

    @classmethod
    def place_window_logical(cls, hwnd: int | None, x_log: int, y_log: int, w_log: int, h_log: int) -> None:
        if sys.platform != "win32" or not hwnd:
            return
        try:
            wl, wt, wr, wb = cls.get_work_area()
            scale = cls.get_dpi_scale(hwnd)
            pw = min(max(1, int(round(w_log * scale))), max(1, wr - wl))
            ph = min(max(1, int(round(h_log * scale))), max(1, wb - wt))
            px = max(wl, min(int(round(x_log * scale)), wr - pw))
            py = max(wt, min(int(round(y_log * scale)), wb - ph))
            ctypes.windll.user32.SetWindowPos(
                ctypes.c_void_p(hwnd),
                None,
                px,
                py,
                pw,
                ph,
                cls.SWP_NOZORDER | cls.SWP_NOACTIVATE,
            )
        except Exception:
            pass

    @classmethod
    def configure_floating_tool_window(cls, title: str, round_capsule: bool = False) -> None:
        if sys.platform != "win32":
            return
        try:
            hwnd = ctypes.windll.user32.FindWindowW(None, title)
            if not hwnd:
                return
            ex = ctypes.windll.user32.GetWindowLongW(hwnd, cls.GWL_EXSTYLE)
            new_ex = (ex | cls.WS_EX_TOOLWINDOW) & (~cls.WS_EX_APPWINDOW)
            ctypes.windll.user32.SetWindowLongW(hwnd, cls.GWL_EXSTYLE, new_ex)
            ctypes.windll.user32.SetWindowPos(
                hwnd,
                cls.HWND_TOPMOST,
                0,
                0,
                0,
                0,
                cls.SWP_NOMOVE | cls.SWP_NOSIZE | cls.SWP_NOACTIVATE | cls.SWP_FRAMECHANGED,
            )
            corner = ctypes.c_int(cls.DWMWCP_ROUND)
            ctypes.windll.dwmapi.DwmSetWindowAttribute(
                hwnd, cls.DWMWA_WINDOW_CORNER_PREFERENCE, ctypes.byref(corner), ctypes.sizeof(corner)
            )
            if round_capsule:
                class _CAP_RECT(ctypes.Structure):
                    _fields_ = [
                        ("left", ctypes.c_long),
                        ("top", ctypes.c_long),
                        ("right", ctypes.c_long),
                        ("bottom", ctypes.c_long),
                    ]
                rc = _CAP_RECT()
                user32 = ctypes.windll.user32
                gdi32 = ctypes.windll.gdi32
                if user32.GetWindowRect(hwnd, ctypes.byref(rc)):
                    w = max(1, rc.right - rc.left)
                    h = max(1, rc.bottom - rc.top)
                    gdi32.CreateRoundRectRgn.argtypes = [
                        ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int
                    ]
                    gdi32.CreateRoundRectRgn.restype = ctypes.c_void_p
                    user32.SetWindowRgn.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_bool]
                    user32.SetWindowRgn.restype = ctypes.c_int
                    gdi32.DeleteObject.argtypes = [ctypes.c_void_p]
                    gdi32.DeleteObject.restype = ctypes.c_int
                    rgn = gdi32.CreateRoundRectRgn(0, 0, w + 1, h + 1, h, h)
                    if rgn:
                        if not user32.SetWindowRgn(ctypes.c_void_p(hwnd), rgn, True):
                            gdi32.DeleteObject(rgn)
        except Exception:
            pass

    def bind_hwnd(self, title: str = "AgyDock") -> int | None:
        if not self.is_win32:
            return None
        if self.hwnd:
            return self.hwnd
        try:
            hwnd = ctypes.windll.user32.FindWindowW(None, title)
            if hwnd:
                self.hwnd = int(hwnd)
                ex = ctypes.windll.user32.GetWindowLongW(hwnd, self.GWL_EXSTYLE)
                ctypes.windll.user32.SetWindowLongW(hwnd, self.GWL_EXSTYLE, ex | self.WS_EX_LAYERED)
                return self.hwnd
        except Exception:
            pass
        return None

    def apply_window_icon(self, ico_path: Path | None) -> None:
        if not self.is_win32 or not self.hwnd or ico_path is None or not ico_path.is_file():
            return
        if self._hicon_small is not None and self._hicon_big is not None:
            return
        try:
            user32 = ctypes.windll.user32
            user32.LoadImageW.argtypes = [
                ctypes.c_void_p,
                ctypes.c_wchar_p,
                ctypes.c_uint,
                ctypes.c_int,
                ctypes.c_int,
                ctypes.c_uint,
            ]
            user32.LoadImageW.restype = ctypes.c_void_p
            user32.SendMessageW.argtypes = [
                ctypes.c_void_p,
                ctypes.c_uint,
                ctypes.c_uint,
                ctypes.c_void_p,
            ]
            user32.SendMessageW.restype = ctypes.c_ssize_t

            path_str = str(ico_path)
            if self._hicon_small is None:
                h_sm = user32.LoadImageW(None, path_str, self.IMAGE_ICON, 16, 16, self.LR_LOADFROMFILE)
                if h_sm:
                    self._hicon_small = int(h_sm)
                    user32.SendMessageW(ctypes.c_void_p(self.hwnd), self.WM_SETICON, self.ICON_SMALL, ctypes.c_void_p(h_sm))
            if self._hicon_big is None:
                h_lg = user32.LoadImageW(None, path_str, self.IMAGE_ICON, 32, 32, self.LR_LOADFROMFILE)
                if h_lg:
                    self._hicon_big = int(h_lg)
                    user32.SendMessageW(ctypes.c_void_p(self.hwnd), self.WM_SETICON, self.ICON_BIG, ctypes.c_void_p(h_lg))
        except Exception:
            pass

    def apply_theme(self, theme: str) -> None:
        if not self.is_win32 or not self.hwnd:
            return
        dark = self.is_system_dark_mode() if theme == "system" else (theme != "light")
        try:
            dwm = ctypes.windll.dwmapi
            val = ctypes.c_int(1 if dark else 0)
            dwm.DwmSetWindowAttribute(self.hwnd, self.DWMWA_USE_IMMERSIVE_DARK_MODE, ctypes.byref(val), ctypes.sizeof(val))
            # 0x00BBGGRR（与 --bg-shell #15171c / #f2f4f8 无缝衔接）
            cap_col = ctypes.c_int(0x001C1715 if dark else 0x00F8F4F2)
            txt_col = ctypes.c_int(0x00F9F5F1 if dark else 0x002A170F)
            border_col = ctypes.c_int(0x003B302B if dark else 0x00E8E2DC)
            dwm.DwmSetWindowAttribute(self.hwnd, self.DWMWA_CAPTION_COLOR, ctypes.byref(cap_col), ctypes.sizeof(cap_col))
            dwm.DwmSetWindowAttribute(self.hwnd, self.DWMWA_TEXT_COLOR, ctypes.byref(txt_col), ctypes.sizeof(txt_col))
            dwm.DwmSetWindowAttribute(self.hwnd, self.DWMWA_BORDER_COLOR, ctypes.byref(border_col), ctypes.sizeof(border_col))
        except Exception:
            pass

    def apply_mode(self, mode: str, focused: bool = True) -> None:
        if not self.is_win32 or not self.hwnd:
            return
        flags = self.SWP_NOMOVE | self.SWP_NOSIZE | self.SWP_NOACTIVATE
        try:
            if mode == "floating":
                ctypes.windll.user32.SetWindowPos(self.hwnd, self.HWND_TOPMOST, 0, 0, 0, 0, flags)
            elif mode == "desktop" and not focused:
                ctypes.windll.user32.SetWindowPos(self.hwnd, self.HWND_BOTTOM, 0, 0, 0, 0, flags)
            else:
                ctypes.windll.user32.SetWindowPos(self.hwnd, self.HWND_NOTOPMOST, 0, 0, 0, 0, flags)
        except Exception:
            pass

    def apply_opacity(self, alpha: float) -> None:
        if not self.is_win32 or not self.hwnd:
            return
        clamped = min(1.0, max(0.20, float(alpha)))
        byte_alpha = int(round(clamped * 255))
        try:
            ctypes.windll.user32.SetLayeredWindowAttributes(self.hwnd, 0, byte_alpha, self.LWA_ALPHA)
        except Exception:
            pass


def compute_initial_bounds(
    prefs: dict,
    logical_work_area: tuple[int, int, int, int] | None = None,
) -> tuple[int, int, int, int]:
    wl, wt, wr, wb = logical_work_area or Win32WindowController.get_logical_work_area()
    work_w = max(800, wr - wl)
    work_h = max(600, wb - wt)

    saved = prefs.get("bounds")
    if isinstance(saved, dict):
        try:
            x = int(saved["x"])
            y = int(saved["y"])
            w = int(saved["width"])
            h = int(saved["height"])
            # 若保存的坐标完整位于当前逻辑工作区内（允许 24px 边缘容差），恢复并钳位；否则丢弃旧版错乱坐标
            if (
                380 <= w <= work_w
                and 460 <= h <= work_h
                and x >= wl - 24
                and x + w <= wr + 24
                and y >= wt - 24
                and y + h <= wb + 24
            ):
                clamped_x = max(wl, min(x, wr - w))
                clamped_y = max(wt, min(y, wb - h))
                return clamped_x, clamped_y, w, h
        except Exception:
            pass

    width = min(460, work_w - 24)
    height = min(740, work_h - 32)
    x = max(wl, wr - width - 16)
    y = max(wt, wt + 16)
    return x, y, width, height


def compute_capsule_bounds(
    prefs: dict,
    logical_work_area: tuple[int, int, int, int] | None = None,
) -> tuple[int, int, int, int]:
    wl, wt, wr, wb = logical_work_area or Win32WindowController.get_logical_work_area()
    w = 202 if prefs.get("capsuleShowTodoCount") else 164
    h = 38
    saved = prefs.get("capsuleBounds")
    if isinstance(saved, dict):
        try:
            x = int(saved["x"])
            y = int(saved["y"])
            if wl - 24 <= x <= wr - w + 24 and wt - 24 <= y <= wb - h + 24:
                return max(wl, min(x, wr - w)), max(wt, min(y, wb - h)), w, h
        except Exception:
            pass
    return max(wl, wr - w - 20), max(wt, wb - h - 14), w, h


def compute_quick_panel_bounds(
    source: str,
    capsule_window: object | None,
    logical_work_area: tuple[int, int, int, int] | None = None,
    capsule_logical_rect: tuple[int, int, int, int] | None = None,
) -> tuple[int, int, int, int]:
    wl, wt, wr, wb = logical_work_area or Win32WindowController.get_logical_work_area()
    w, h = 388, 524
    cap_rect = capsule_logical_rect
    if source == "capsule" and cap_rect is None and capsule_window is not None:
        try:
            cap_rect = (
                int(capsule_window.x),  # type: ignore[attr-defined]
                int(capsule_window.y),  # type: ignore[attr-defined]
                int(capsule_window.width),  # type: ignore[attr-defined]
                int(capsule_window.height),  # type: ignore[attr-defined]
            )
        except Exception:
            cap_rect = None
    if source == "capsule" and cap_rect is not None:
        cx, cy, cw, ch = cap_rect
        px = cx + cw // 2 - w // 2
        px = max(wl + 8, min(px, wr - w - 8))
        if cy > (wt + wb) // 2:
            py = cy - h
        else:
            py = cy + ch
        py = max(wt + 8, min(py, wb - h - 8))
        return px, py, w, h
    px = max(wl + 8, wr - w - 16)
    py = max(wt + 8, wb - h - 12)
    return px, py, w, h


def run_self_test() -> int:
    required_assets = [
        UI_DIR_PATH / "index.html",
        UI_DIR_PATH / "capsule.html",
        UI_DIR_PATH / "quickpanel.html",
        UI_DIR_PATH / "brand-icon.png",
    ]
    for asset in required_assets:
        if not asset.is_file():
            print(f"SELF_TEST_FAIL: missing UI asset at {asset}", file=sys.stderr)
            return 1

    if sys.platform == "win32":
        import webview  # noqa: F401
        import pystray  # noqa: F401
        from PIL import Image  # noqa: F401

    svc = AgyDockService()
    srv = AgyDockHTTPServer(svc, port=0)
    srv.start()
    try:
        with urllib.request.urlopen(f"{srv.url}api/health", timeout=5) as resp:
            health = json.loads(resp.read().decode("utf-8"))
        with urllib.request.urlopen(f"{srv.url}api/bootstrap", timeout=10) as resp:
            boot = json.loads(resp.read().decode("utf-8"))
        with urllib.request.urlopen(f"{srv.url}api/capsule-summary", timeout=10) as resp:
            cap = json.loads(resp.read().decode("utf-8"))
        for page in ("capsule.html", "quickpanel.html", "brand-icon.png"):
            with urllib.request.urlopen(f"{srv.url}{page}", timeout=5) as resp:
                assert resp.status == 200
                body = resp.read()
                assert len(body) > 64

        assert health.get("ok") is True
        assert "todos" in boot and "token" in boot and "sync" in boot and "launchAtLogin" in boot and "capsuleMetrics" in boot
        assert "capsuleValueText" in cap and "preview" in cap and "topOpenTodos" in cap
        assert boot["capsuleMetrics"].get("todayTotal") == cap.get("capsuleValueText")

        req = urllib.request.Request(
            f"{srv.url}api/prefs",
            data=json.dumps({"capsuleMetric": "allTotal", "capsuleShowTodoCount": True}).encode("utf-8"),
            headers={"Content-Type": "application/json", "X-AgyDock-Token": srv.api_token},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            updated_prefs = json.loads(resp.read().decode("utf-8"))
        assert updated_prefs.get("capsuleMetric") == "allTotal" and updated_prefs.get("capsuleShowTodoCount") is True

        req_reset = urllib.request.Request(
            f"{srv.url}api/prefs",
            data=json.dumps({"resetCapsule": True}).encode("utf-8"),
            headers={"Content-Type": "application/json", "X-AgyDock-Token": srv.api_token},
            method="POST",
        )
        with urllib.request.urlopen(req_reset, timeout=5) as resp:
            reset_prefs = json.loads(resp.read().decode("utf-8"))
        assert reset_prefs.get("capsuleMetric") == "todayTotal" and reset_prefs.get("capsuleShowTodoCount") is False
        assert compute_capsule_bounds({"capsuleShowTodoCount": False})[2] == 164
        assert compute_capsule_bounds({"capsuleShowTodoCount": True})[2] == 202

        hidden_kw = agy_sync._subprocess_hidden_kwargs("win32")
        assert hidden_kw.get("creationflags") == 0x08000000

        lwa = (0, 0, 1706, 1018)
        bad_offscreen = {"bounds": {"x": 2084, "y": 24, "width": 690, "height": 1110}}
        bx, by, bw, bh = compute_initial_bounds(bad_offscreen, logical_work_area=lwa)
        assert (bx, by, bw, bh) == (1230, 16, 460, 740) and bx + bw <= lwa[2], f"Offscreen bounds not reset: {(bx, by, bw, bh)}"

        valid_saved = {"bounds": {"x": 1180, "y": 40, "width": 480, "height": 720}}
        vx, vy, vw, vh = compute_initial_bounds(valid_saved, logical_work_area=lwa)
        assert (vx, vy, vw, vh) == (1180, 40, 480, 720), f"Valid bounds altered unexpectedly: {(vx, vy, vw, vh)}"

        cap_bad = compute_capsule_bounds({"capsuleBounds": {"x": 2400, "y": 1400}, "capsuleShowTodoCount": False}, logical_work_area=lwa)
        assert cap_bad[0] + cap_bad[2] <= lwa[2] and cap_bad[1] + cap_bad[3] <= lwa[3], f"Capsule offscreen bounds not reset: {cap_bad}"

        # 验证 update_prefs(..., notify=False) 不触发 UI 重刷回调（避免 WinForms closing 事件线程死锁）
        notify_hits = [0]
        prev_bounds = svc.get_prefs().get("bounds")
        svc.set_ui_change_callback(lambda: notify_hits.__setitem__(0, notify_hits[0] + 1))
        try:
            svc.update_prefs({"bounds": {"x": 100, "y": 100, "width": 460, "height": 740}}, notify=False)
            assert notify_hits[0] == 0, f"notify=False unexpectedly triggered callback: {notify_hits[0]}"
            svc.update_prefs({"theme": svc.get_prefs().get("theme", "system")}, notify=True)
            assert notify_hits[0] == 1, f"notify=True did not trigger callback: {notify_hits[0]}"
        finally:
            svc.set_ui_change_callback(None)
            svc.update_prefs({"bounds": prev_bounds}, notify=False)

        # 验证多设备胶囊口径切换、selectedDeviceId 持久化与失效设备回退
        import datetime as _dt
        today_str = _dt.date.today().strftime("%Y-%m-%d")
        with svc._data_lock:
            orig_local = dict(svc._local_files)
            orig_remotes = list(svc._remote_snapshots)
            orig_cfg = dict(svc._sync_config)
        prev_sel_dev = svc.get_prefs().get("selectedDeviceId")
        orig_load_cfg = agy_sync.load_or_create_sync_config
        sim_cfg = {
            "enabled": True,
            "syncTodos": True,
            "remote": "gdrive:AgyDockSync",
            "deviceId": "win-local-test",
            "deviceName": "本机测试",
        }
        try:
            agy_sync.load_or_create_sync_config = lambda: dict(sim_cfg)
            with svc._data_lock:
                svc._sync_config = dict(sim_cfg)
                svc._local_files = {
                    "c-l1": {
                        "fileSize": 100,
                        "byDay": {
                            today_str: {
                                "totals": {"calls": 1, "inputTokens": 800, "cacheReadTokens": 0, "outputTokens": 200},
                                "byModel": {"gemini-test": {"calls": 1, "inputTokens": 800, "cacheReadTokens": 0, "outputTokens": 200}},
                            }
                        },
                    }
                }
                svc._remote_snapshots = [
                    {
                        "version": 1,
                        "deviceId": "mac-remote-test",
                        "deviceName": "远端测试机",
                        "platform": "macOS",
                        "updatedAt": "2026-12-29T00:00:00Z",
                        "files": {
                            "c-r1": {
                                "fileSize": 200,
                                "byDay": {
                                    today_str: {
                                        "totals": {"calls": 2, "inputTokens": 4000, "cacheReadTokens": 0, "outputTokens": 1000},
                                        "byModel": {"gemini-test": {"calls": 2, "inputTokens": 4000, "cacheReadTokens": 0, "outputTokens": 1000}},
                                    }
                                },
                            }
                        },
                        "titles": {"c-r1": "Remote Conv"},
                        "parents": {},
                    }
                ]

            def _set_dev(dev_id):
                r = urllib.request.Request(
                    f"{srv.url}api/prefs",
                    data=json.dumps({"selectedDeviceId": dev_id}).encode("utf-8"),
                    headers={"Content-Type": "application/json", "X-AgyDock-Token": srv.api_token},
                    method="POST",
                )
                with urllib.request.urlopen(r, timeout=5) as rp:
                    return json.loads(rp.read().decode("utf-8"))

            _set_dev("mac-remote-test")
            with urllib.request.urlopen(f"{srv.url}api/capsule-summary", timeout=5) as rp:
                cap_rem = json.loads(rp.read().decode("utf-8"))
            assert cap_rem["selectedDeviceId"] == "mac-remote-test"
            assert cap_rem["scopeLabel"] == "远端测试机", f"Unexpected remote scopeLabel: {cap_rem}"
            assert cap_rem["preview"]["all"]["totals"]["totalTokens"] == 5000
            assert isinstance(cap_rem.get("devices"), list) and len(cap_rem["devices"]) == 2
            dev_map = {d["id"]: d for d in cap_rem["devices"]}
            assert dev_map["win-local-test"]["name"] == "本机测试" and dev_map["win-local-test"]["isLocal"] is True
            assert dev_map["mac-remote-test"]["name"] == "远端测试机" and dev_map["mac-remote-test"]["conversationCount"] == 1

            _set_dev("win-local-test")
            with urllib.request.urlopen(f"{srv.url}api/capsule-summary", timeout=5) as rp:
                cap_loc = json.loads(rp.read().decode("utf-8"))
            assert cap_loc["selectedDeviceId"] == "win-local-test"
            assert cap_loc["scopeLabel"] == "本机测试", f"Unexpected local scopeLabel: {cap_loc}"
            assert cap_loc["preview"]["all"]["totals"]["totalTokens"] == 1000

            _set_dev("non-existent-dev")
            with urllib.request.urlopen(f"{srv.url}api/capsule-summary", timeout=5) as rp:
                cap_fb = json.loads(rp.read().decode("utf-8"))
            assert cap_fb["selectedDeviceId"] is None, f"Invalid device did not fall back: {cap_fb}"
            assert cap_fb["scopeLabel"] == "全部 2 台设备", f"Unexpected fallback scopeLabel: {cap_fb}"
            assert cap_fb["preview"]["all"]["totals"]["totalTokens"] == 6000
        finally:
            agy_sync.load_or_create_sync_config = orig_load_cfg
            with svc._data_lock:
                svc._local_files = orig_local
                svc._remote_snapshots = orig_remotes
                svc._sync_config = orig_cfg
            svc.update_prefs({"selectedDeviceId": prev_sel_dev}, notify=False)

        print(f"SELF_TEST_OK version={boot.get('version')} platform={health.get('platform')} port={srv.port}")
        return 0
    finally:
        srv.stop()


def find_chromium_app_browser() -> str | None:
    candidates = [
        r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Google\Chrome\Application\chrome.exe",
        r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
    ]
    for name in ("msedge", "chrome", "google-chrome", "chromium"):
        hit = shutil.which(name)
        if hit:
            return hit
    for p in candidates:
        if os.path.isfile(p):
            return p
    return None


def main() -> int:
    parser = argparse.ArgumentParser(prog="agydock_win", description="AgyDock Windows 桌面客户端")
    parser.add_argument("--web-only", action="store_true", help="仅启动本地 Web 服务（供调试或浏览器打开）")
    parser.add_argument("--port", type=int, default=0, help="指定本地服务端口（默认随机）")
    parser.add_argument("--self-test", action="store_true", help="运行打包与本地 API 冒烟自检后退出")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    Win32WindowController.enable_dpi_awareness()
    win32 = Win32WindowController()
    service = AgyDockService()
    prefs = service.get_prefs()

    window_ref: dict[str, object] = {
        "window": None,
        "capsule": None,
        "quick_panel": None,
        "tray": None,
        "exiting": False,
        "visible": True,
        "quick_panel_visible": False,
    }

    _ui_queue: queue.SimpleQueue = queue.SimpleQueue()

    def _ui_worker() -> None:
        while True:
            task = _ui_queue.get()
            if task is None:
                break
            try:
                task()
            except Exception:
                pass

    threading.Thread(target=_ui_worker, daemon=True).start()

    def dispatch_ui_bg(fn) -> None:
        if not window_ref.get("exiting"):
            _ui_queue.put(fn)

    def reload_frontend(
        section: str | None = None,
        open_settings_tab: str | None = None,
        sub_tab: str | None = None,
        token_range: str | None = None,
        project: str | None = None,
    ) -> None:
        if window_ref.get("exiting"):
            return
        win = window_ref.get("window")
        if win is not None and window_ref.get("visible"):
            try:
                payload = {
                    "section": section,
                    "openSettingsTab": open_settings_tab,
                    "subTab": sub_tab,
                    "range": token_range,
                    "project": project,
                }
                arg_json = json.dumps(payload, ensure_ascii=False)
                win.evaluate_js(f"window.__AGYDOCK_RELOAD__ && window.__AGYDOCK_RELOAD__({arg_json})")  # type: ignore[attr-defined]
            except Exception:
                pass

        cap = window_ref.get("capsule")
        if cap is not None and not window_ref.get("visible"):
            try:
                cap.evaluate_js("window.__AGYDOCK_CAPSULE_RELOAD__ && window.__AGYDOCK_CAPSULE_RELOAD__()")  # type: ignore[attr-defined]
            except Exception:
                pass

        qp = window_ref.get("quick_panel")
        if qp is not None and window_ref.get("quick_panel_visible"):
            try:
                qp.evaluate_js("window.__AGYDOCK_QUICKPANEL_RELOAD__ && window.__AGYDOCK_QUICKPANEL_RELOAD__()")  # type: ignore[attr-defined]
            except Exception:
                pass

    def refresh_tray_tooltip() -> None:
        tray = window_ref.get("tray")
        if tray is None:
            return
        try:
            td = service.get_todos_payload()
            tray.title = f"AgyDock · {td['openCount']} 项未完成"
        except Exception:
            pass

    service.set_ui_change_callback(lambda: dispatch_ui_bg(lambda: (reload_frontend(), refresh_tray_tooltip())))

    def apply_prefs_to_window(p: dict, focused: bool = True, hovered: bool = False, preview: float | None = None) -> None:
        win32.bind_hwnd("AgyDock")
        win32.apply_window_icon(app_icon_path())
        win32.apply_theme(str(p.get("theme") or "system"))
        mode = str(p.get("windowMode") or "normal")
        win32.apply_mode(mode, focused=focused)
        if preview is not None:
            win32.apply_opacity(float(preview))
        elif mode == "desktop" and not focused and not hovered:
            win32.apply_opacity(float(p.get("desktopIdleOpacity") or 0.62))
        else:
            win32.apply_opacity(float(p.get("activeOpacity") or 1.0))

        # 若当前主窗处于隐藏状态，同步刷新迷你胶囊显隐与动态尺寸
        if not window_ref.get("visible"):
            cap = window_ref.get("capsule")
            if cap is not None:
                try:
                    if p.get("showMiniCapsuleOnMinimize", True):
                        cx, cy, cw, ch = compute_capsule_bounds(p)
                        cap.resize(cw, ch)  # type: ignore[attr-defined]
                        cap.move(cx, cy)  # type: ignore[attr-defined]
                        cap.show()  # type: ignore[attr-defined]
                        cap_hwnd = Win32WindowController.find_hwnd("AgyDock Capsule")
                        Win32WindowController.place_window_logical(cap_hwnd, cx, cy, cw, ch)
                        Win32WindowController.configure_floating_tool_window("AgyDock Capsule", round_capsule=True)
                    else:
                        cap.hide()  # type: ignore[attr-defined]
                except Exception:
                    pass

    def set_opacity_state(hovered: bool = False, focused: bool = True, preview: float | None = None) -> None:
        p = service.get_prefs()
        apply_prefs_to_window(p, focused=focused, hovered=hovered, preview=preview)

    def hide_quick_panel() -> None:
        qp = window_ref.get("quick_panel")
        window_ref["quick_panel_visible"] = False
        if qp is not None:
            try:
                qp.hide()  # type: ignore[attr-defined]
            except Exception:
                pass

    def open_quick_panel(source: str = "capsule") -> None:
        qp = window_ref.get("quick_panel")
        if qp is None:
            return
        cap_hwnd = Win32WindowController.find_hwnd("AgyDock Capsule")
        cap_rect = Win32WindowController.get_window_logical_bounds(cap_hwnd)
        px, py, pw, ph = compute_quick_panel_bounds(source, window_ref.get("capsule"), capsule_logical_rect=cap_rect)
        try:
            qp.move(px, py)  # type: ignore[attr-defined]
            qp.show()  # type: ignore[attr-defined]
            qp_hwnd = Win32WindowController.find_hwnd("AgyDock Quick Control")
            Win32WindowController.place_window_logical(qp_hwnd, px, py, pw, ph)
            window_ref["quick_panel_visible"] = True
            Win32WindowController.configure_floating_tool_window("AgyDock Quick Control")
            qp.evaluate_js("window.__AGYDOCK_QUICKPANEL_RELOAD__ && window.__AGYDOCK_QUICKPANEL_RELOAD__()")  # type: ignore[attr-defined]
        except Exception:
            pass

    def handle_hover_panel(action: str = "open", source: str = "capsule") -> None:
        if action == "close":
            hide_quick_panel()
        elif action == "toggle":
            if window_ref.get("quick_panel_visible"):
                hide_quick_panel()
            else:
                open_quick_panel(source=source)
        else:
            open_quick_panel(source=source)

    def save_capsule_bounds() -> None:
        cap = window_ref.get("capsule")
        if cap is None:
            return
        try:
            cap_hwnd = Win32WindowController.find_hwnd("AgyDock Capsule")
            if sys.platform == "win32":
                if not cap_hwnd or not ctypes.windll.user32.IsWindowVisible(ctypes.c_void_p(cap_hwnd)):
                    return
            lb = Win32WindowController.get_window_logical_bounds(cap_hwnd)
            cx = lb[0] if lb is not None else int(cap.x)  # type: ignore[attr-defined]
            cy = lb[1] if lb is not None else int(cap.y)  # type: ignore[attr-defined]
            lwl, lwt, lwr, lwb = Win32WindowController.get_logical_work_area(cap_hwnd)
            if lwl - 24 <= cx <= lwr and lwt - 24 <= cy <= lwb:
                service.update_prefs({"capsuleBounds": {"x": cx, "y": cy}}, notify=False)
        except Exception:
            pass

    def minimize_to_tray() -> None:
        win = window_ref.get("window")
        cap = window_ref.get("capsule")
        hide_quick_panel()
        if win is not None:
            try:
                win.hide()  # type: ignore[attr-defined]
                window_ref["visible"] = False
            except Exception:
                pass
        p = service.get_prefs()
        if cap is not None and p.get("showMiniCapsuleOnMinimize", True):
            cx, cy, cw, ch = compute_capsule_bounds(p)
            try:
                cap.resize(cw, ch)  # type: ignore[attr-defined]
                cap.move(cx, cy)  # type: ignore[attr-defined]
                cap.show()  # type: ignore[attr-defined]
                cap_hwnd = Win32WindowController.find_hwnd("AgyDock Capsule")
                Win32WindowController.place_window_logical(cap_hwnd, cx, cy, cw, ch)
                Win32WindowController.configure_floating_tool_window("AgyDock Capsule", round_capsule=True)
                cap.evaluate_js("window.__AGYDOCK_CAPSULE_RELOAD__ && window.__AGYDOCK_CAPSULE_RELOAD__()")  # type: ignore[attr-defined]
            except Exception:
                pass

    def show_main_window(
        section: str | None = None,
        open_settings_tab: str | None = None,
        sub_tab: str | None = None,
        token_range: str | None = None,
        project: str | None = None,
    ) -> None:
        win = window_ref.get("window")
        cap = window_ref.get("capsule")
        hide_quick_panel()
        if cap is not None:
            try:
                save_capsule_bounds()
                cap.hide()  # type: ignore[attr-defined]
            except Exception:
                pass
        if win is not None:
            try:
                win.show()  # type: ignore[attr-defined]
                win.restore()  # type: ignore[attr-defined]
                window_ref["visible"] = True
                apply_prefs_to_window(service.get_prefs(), focused=True)
                dispatch_ui_bg(
                    lambda: reload_frontend(
                        section=section,
                        open_settings_tab=open_settings_tab,
                        sub_tab=sub_tab,
                        token_range=token_range,
                        project=project,
                    )
                )
            except Exception:
                pass

    def save_current_bounds() -> None:
        if not window_ref.get("visible"):
            return
        try:
            if sys.platform == "win32" and win32.hwnd:
                user32 = ctypes.windll.user32
                if user32.IsIconic(ctypes.c_void_p(win32.hwnd)) or not user32.IsWindowVisible(ctypes.c_void_p(win32.hwnd)):
                    return
            lb = Win32WindowController.get_window_logical_bounds(win32.hwnd)
            if lb is not None:
                bx, by, bw, bh = lb
            else:
                bx, by, bw, bh = int(window.x), int(window.y), int(window.width), int(window.height)
            lwl, lwt, lwr, lwb = Win32WindowController.get_logical_work_area(win32.hwnd)
            if bw >= 380 and bh >= 460 and bx >= lwl - 24 and by >= lwt - 24 and bx + bw <= lwr + 24 and by + bh <= lwb + 24:
                service.update_prefs(
                    {
                        "bounds": {
                            "x": bx,
                            "y": by,
                            "width": bw,
                            "height": bh,
                        }
                    },
                    notify=False,
                )
        except Exception:
            pass

    def quit_entire_app() -> None:
        window_ref["exiting"] = True
        save_current_bounds()
        save_capsule_bounds()
        _ui_queue.put(None)
        tray = window_ref.get("tray")
        if tray is not None:
            try:
                tray.stop()  # type: ignore[attr-defined]
            except Exception:
                pass
        for key in ("quick_panel", "capsule", "window"):
            w = window_ref.get(key)
            if w is not None:
                try:
                    w.destroy()  # type: ignore[attr-defined]
                except Exception:
                    pass
        server.stop()

    server = AgyDockHTTPServer(
        service,
        window_actions={
            "apply_prefs": lambda p: apply_prefs_to_window(p, focused=True),
            "set_opacity_state": set_opacity_state,
            "minimize": minimize_to_tray,
            "show": show_main_window,
            "quit": quit_entire_app,
            "hover_panel": handle_hover_panel,
            "is_main_visible": lambda: bool(window_ref.get("visible")),
        },
        port=args.port,
    )
    server.start()

    if args.web_only:
        print(f"AgyDock Web 服务已启动：{server.url}")
        try:
            while True:
                time.sleep(1)
        except KeyboardInterrupt:
            server.stop()
            return 0

    try:
        import webview  # type: ignore
    except ImportError:
        browser = find_chromium_app_browser()
        if browser:
            print(f"未安装 pywebview，改用应用模式启动：{browser}")
            subprocess.Popen([browser, f"--app={server.url}", "--window-size=460,740"])
            try:
                while True:
                    time.sleep(1)
            except KeyboardInterrupt:
                server.stop()
                return 0
        print("错误：缺少依赖（pywebview / pystray / Pillow），请先运行：pip install -r windows/requirements.txt", file=sys.stderr)
        server.stop()
        return 1

    x, y, width, height = compute_initial_bounds(prefs)
    window = webview.create_window(
        "AgyDock",
        server.url,
        x=x,
        y=y,
        width=width,
        height=height,
        min_size=(380, 460),
        resizable=True,
        on_top=(prefs.get("windowMode") == "floating"),
    )
    window_ref["window"] = window

    cx, cy, cw, ch = compute_capsule_bounds(prefs)
    capsule_window = webview.create_window(
        "AgyDock Capsule",
        f"{server.url}capsule.html",
        x=cx,
        y=cy,
        width=cw,
        height=ch,
        frameless=True,
        easy_drag=True,
        on_top=True,
        resizable=False,
        hidden=True,
    )
    window_ref["capsule"] = capsule_window

    px, py, pw, ph = compute_quick_panel_bounds("tray", None)
    quick_panel_window = webview.create_window(
        "AgyDock Quick Control",
        f"{server.url}quickpanel.html",
        x=px,
        y=py,
        width=pw,
        height=ph,
        frameless=True,
        on_top=True,
        resizable=False,
        hidden=True,
    )
    window_ref["quick_panel"] = quick_panel_window

    def on_closing() -> bool:
        if window_ref.get("exiting"):
            return True
        if window_ref.get("tray") is not None:
            def _defer_minimize() -> None:
                save_current_bounds()
                minimize_to_tray()
            dispatch_ui_bg(_defer_minimize)
            return False
        dispatch_ui_bg(save_current_bounds)
        return True

    def _on_capsule_closing() -> bool:
        if window_ref.get("exiting"):
            return True
        dispatch_ui_bg(lambda: capsule_window.hide())
        return False

    def _on_quick_panel_closing() -> bool:
        if window_ref.get("exiting"):
            return True
        dispatch_ui_bg(hide_quick_panel)
        return False

    window.events.closing += on_closing
    capsule_window.events.closing += _on_capsule_closing
    quick_panel_window.events.closing += _on_quick_panel_closing

    def setup_tray() -> None:
        try:
            import pystray  # type: ignore
            from PIL import Image, ImageDraw  # type: ignore
        except Exception:
            return

        brand_png = UI_DIR_PATH / "brand-icon.png"
        ico = app_icon_path()
        if brand_png.is_file():
            image = Image.open(brand_png).convert("RGBA").resize((32, 32), Image.Resampling.LANCZOS)
        elif ico:
            image = Image.open(ico).convert("RGBA").resize((32, 32), Image.Resampling.LANCZOS)
        else:
            image = Image.new("RGBA", (32, 32), (18, 22, 31, 255))
            draw = ImageDraw.Draw(image)
            draw.rounded_rectangle([2, 2, 30, 30], radius=7, fill=(24, 29, 41, 255))

        def quit_app(_icon, _item) -> None:
            quit_entire_app()

        def set_mode(mode: str):
            def _handler(_icon, _item) -> None:
                p = service.update_prefs({"windowMode": mode})
                apply_prefs_to_window(p, focused=(mode != "desktop"))
                reload_frontend()
            return _handler

        menu = pystray.Menu(
            pystray.MenuItem(
                "显示 / 隐藏 AgyDock",
                lambda _i, _it: minimize_to_tray() if window_ref.get("visible") else show_main_window(),
                default=True,
            ),
            pystray.MenuItem("快捷控制与 Token 预览", lambda _i, _it: open_quick_panel("tray")),
            pystray.Menu.SEPARATOR,
            pystray.MenuItem("切换到：待办", lambda _i, _it: show_main_window("todo")),
            pystray.MenuItem("切换到：Token 统计", lambda _i, _it: show_main_window("token")),
            pystray.Menu.SEPARATOR,
            pystray.MenuItem("窗口模式：普通窗口", set_mode("normal")),
            pystray.MenuItem("窗口模式：始终置顶", set_mode("floating")),
            pystray.MenuItem("窗口模式：贴桌面层", set_mode("desktop")),
            pystray.Menu.SEPARATOR,
            pystray.MenuItem("立即云同步 (Google Drive)", lambda _i, _it: service.trigger_sync_async(force=True)),
            pystray.MenuItem(
                "待办页显示其他设备待办",
                lambda _i, _it: service.update_prefs({"showRemoteTodos": not service.get_prefs().get("showRemoteTodos", True)}),
                checked=lambda _it: bool(service.get_prefs().get("showRemoteTodos", True)),
            ),
            pystray.MenuItem("应用设置…", lambda _i, _it: show_main_window(open_settings_tab="general")),
            pystray.MenuItem("打开数据目录 (~/.gemini/todo)", lambda _i, _it: service.open_data_dir()),
            pystray.Menu.SEPARATOR,
            pystray.MenuItem("退出 AgyDock", quit_app),
        )

        tray = pystray.Icon("AgyDock", image, "AgyDock", menu)
        window_ref["tray"] = tray
        refresh_tray_tooltip()
        tray.run_detached()

    def on_shown() -> None:
        setup_tray()
        p = service.get_prefs()
        apply_prefs_to_window(p, focused=True)
        # 在开启 DPI 感知的前提下通过 Win32 原生坐标校准主窗口位置与宽高，防止 pywebview 初次缩放漂移出屏
        ix, iy, iw, ih = compute_initial_bounds(p)
        win32.place_window_logical(win32.hwnd, ix, iy, iw, ih)
        # 后台静默完成初始 Token 扫描与 1 次云同步（零定时轮询）
        def _bg_init() -> None:
            service.ensure_initial_token_scan(force_full=False)
            dispatch_ui_bg(reload_frontend)
            cfg = agy_sync.load_or_create_sync_config()
            if cfg.get("enabled"):
                service.sync_if_needed(min_interval=0)

        threading.Thread(target=_bg_init, daemon=True).start()

    window.events.shown += on_shown

    try:
        webview.start(debug=False)
    finally:
        _ui_queue.put(None)
        tray = window_ref.get("tray")
        if tray is not None:
            try:
                tray.stop()  # type: ignore[attr-defined]
            except Exception:
                pass
        server.stop()
    return 0


if __name__ == "__main__":
    sys.exit(main())