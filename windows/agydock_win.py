#!/usr/bin/env python3
"""
AgyDock Windows 桌面端主入口：
- 默认启动 Edge WebView2 原生窗口（pywebview）+ 系统托盘（pystray）+ Win32 三态窗口层级/透明度/深浅色标题栏控制
- 若命令行传入 --web-only，则仅启动本地 HTTP+JSON 服务并打印访问 URL（便于调试与无桌面环境预览）
- 若命令行传入 --self-test，则执行打包完整性与本地 API 冒烟测试后退出 0（供 CI 构建门禁使用）
"""

from __future__ import annotations

import argparse
import ctypes
import json
import os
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
    """封装 Win32 原生窗口置顶/贴桌面层、WS_EX_LAYERED 透明度、DWM 深浅色标题栏与位置记忆。"""

    HWND_TOPMOST = -1
    HWND_NOTOPMOST = -2
    HWND_BOTTOM = 1
    SWP_NOMOVE = 0x0002
    SWP_NOSIZE = 0x0001
    SWP_NOACTIVATE = 0x0010

    GWL_EXSTYLE = -20
    WS_EX_LAYERED = 0x00080000
    LWA_ALPHA = 0x00000002

    DWMWA_USE_IMMERSIVE_DARK_MODE = 20
    DWMWA_CAPTION_COLOR = 35
    DWMWA_TEXT_COLOR = 36

    def __init__(self) -> None:
        self.hwnd: int | None = None
        self.is_win32 = sys.platform == "win32"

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
    def get_work_area() -> tuple[int, int, int, int]:
        if sys.platform != "win32":
            return (0, 0, 1440, 900)
        try:
            class RECT(ctypes.Structure):
                _fields_ = [("left", ctypes.c_long), ("top", ctypes.c_long), ("right", ctypes.c_long), ("bottom", ctypes.c_long)]

            rect = RECT()
            ctypes.windll.user32.SystemParametersInfoW(0x0030, 0, ctypes.byref(rect), 0)  # SPI_GETWORKAREA
            return (rect.left, rect.top, rect.right, rect.bottom)
        except Exception:
            return (0, 0, 1440, 900)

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

    def apply_theme(self, theme: str) -> None:
        if not self.is_win32 or not self.hwnd:
            return
        dark = self.is_system_dark_mode() if theme == "system" else (theme != "light")
        try:
            dwm = ctypes.windll.dwmapi
            val = ctypes.c_int(1 if dark else 0)
            dwm.DwmSetWindowAttribute(self.hwnd, self.DWMWA_USE_IMMERSIVE_DARK_MODE, ctypes.byref(val), ctypes.sizeof(val))
            # 0x00BBGGRR
            cap_col = ctypes.c_int(0x001C1817 if dark else 0x00F7F5F4)
            txt_col = ctypes.c_int(0x00F9F5F1 if dark else 0x002A170F)
            dwm.DwmSetWindowAttribute(self.hwnd, self.DWMWA_CAPTION_COLOR, ctypes.byref(cap_col), ctypes.sizeof(cap_col))
            dwm.DwmSetWindowAttribute(self.hwnd, self.DWMWA_TEXT_COLOR, ctypes.byref(txt_col), ctypes.sizeof(txt_col))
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


def compute_initial_bounds(prefs: dict) -> tuple[int, int, int, int]:
    wl, wt, wr, wb = Win32WindowController.get_work_area()
    work_w = max(800, wr - wl)
    work_h = max(600, wb - wt)

    saved = prefs.get("bounds")
    if isinstance(saved, dict):
        try:
            x = int(saved["x"])
            y = int(saved["y"])
            w = max(360, min(int(saved["width"]), work_w))
            h = max(460, min(int(saved["height"]), work_h))
            if wl <= x < wr - 80 and wt <= y < wb - 80:
                return x, y, w, h
        except Exception:
            pass

    width = min(440, work_w - 24)
    height = min(740, work_h - 32)
    x = wr - width - 16
    y = wt + 16
    return x, y, width, height


def run_self_test() -> int:
    if not UI_DIR_PATH.is_dir() or not (UI_DIR_PATH / "index.html").is_file():
        print(f"SELF_TEST_FAIL: missing UI assets at {UI_DIR_PATH}", file=sys.stderr)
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
        assert health.get("ok") is True
        assert "todos" in boot and "token" in boot and "sync" in boot
        print(f"SELF_TEST_OK platform={health.get('platform')} port={srv.port}")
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

    window_ref: dict[str, object] = {"window": None, "tray": None, "exiting": False, "visible": True}

    def reload_frontend(section: str | None = None) -> None:
        win = window_ref.get("window")
        if win is None:
            return
        try:
            arg = f"'{section}'" if section else "null"
            win.evaluate_js(f"window.__AGYDOCK_RELOAD__ && window.__AGYDOCK_RELOAD__({arg})")  # type: ignore[attr-defined]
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

    service.set_ui_change_callback(lambda: (reload_frontend(), refresh_tray_tooltip()))

    def apply_prefs_to_window(p: dict, focused: bool = True, hovered: bool = False, preview: float | None = None) -> None:
        win32.bind_hwnd("AgyDock")
        win32.apply_theme(str(p.get("theme") or "system"))
        mode = str(p.get("windowMode") or "normal")
        win32.apply_mode(mode, focused=focused)
        if preview is not None:
            win32.apply_opacity(float(preview))
        elif mode == "desktop" and not focused and not hovered:
            win32.apply_opacity(float(p.get("desktopIdleOpacity") or 0.62))
        else:
            win32.apply_opacity(float(p.get("activeOpacity") or 1.0))

    def set_opacity_state(hovered: bool = False, focused: bool = True, preview: float | None = None) -> None:
        p = service.get_prefs()
        apply_prefs_to_window(p, focused=focused, hovered=hovered, preview=preview)

    def minimize_to_tray() -> None:
        win = window_ref.get("window")
        if win is not None:
            try:
                win.hide()  # type: ignore[attr-defined]
                window_ref["visible"] = False
            except Exception:
                pass

    def show_main_window(switch_section: str | None = None) -> None:
        win = window_ref.get("window")
        if win is not None:
            try:
                win.show()  # type: ignore[attr-defined]
                win.restore()  # type: ignore[attr-defined]
                window_ref["visible"] = True
                if switch_section:
                    reload_frontend(switch_section)
                apply_prefs_to_window(service.get_prefs(), focused=True)
            except Exception:
                pass

    server = AgyDockHTTPServer(
        service,
        window_actions={
            "apply_prefs": lambda p: apply_prefs_to_window(p, focused=True),
            "set_opacity_state": set_opacity_state,
            "minimize": minimize_to_tray,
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
            subprocess.Popen([browser, f"--app={server.url}", "--window-size=440,740"])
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
        min_size=(360, 440),
        resizable=True,
        on_top=(prefs.get("windowMode") == "floating"),
    )
    window_ref["window"] = window

    def save_current_bounds() -> None:
        try:
            service.update_prefs(
                {
                    "bounds": {
                        "x": int(window.x),
                        "y": int(window.y),
                        "width": int(window.width),
                        "height": int(window.height),
                    }
                }
            )
        except Exception:
            pass

    def on_closing() -> bool:
        save_current_bounds()
        if window_ref.get("exiting"):
            return True
        # 点关闭按钮时收起到系统托盘，避免误退出
        if window_ref.get("tray") is not None:
            minimize_to_tray()
            return False
        return True

    window.events.closing += on_closing

    def setup_tray() -> None:
        try:
            import pystray  # type: ignore
            from PIL import Image, ImageDraw  # type: ignore
        except Exception:
            return

        ico = app_icon_path()
        if ico:
            image = Image.open(ico)
        else:
            image = Image.new("RGBA", (64, 64), (36, 72, 160, 255))
            draw = ImageDraw.Draw(image)
            draw.rounded_rectangle([6, 6, 58, 58], radius=14, fill=(59, 130, 246, 255))

        def quit_app(icon, _item) -> None:
            window_ref["exiting"] = True
            save_current_bounds()
            icon.stop()
            try:
                window.destroy()
            except Exception:
                pass
            server.stop()

        def set_mode(mode: str):
            def _handler(_icon, _item) -> None:
                p = service.update_prefs({"windowMode": mode})
                apply_prefs_to_window(p, focused=(mode != "desktop"))
                reload_frontend()
            return _handler

        menu = pystray.Menu(
            pystray.MenuItem("显示 / 隐藏 AgyDock", lambda _i, _it: minimize_to_tray() if window_ref.get("visible") else show_main_window(), default=True),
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
        apply_prefs_to_window(service.get_prefs(), focused=True)
        # 后台静默完成初始 Token 扫描与 1 次云同步（零定时轮询）
        def _bg_init() -> None:
            service.ensure_initial_token_scan(force_full=False)
            reload_frontend()
            cfg = agy_sync.load_or_create_sync_config()
            if cfg.get("enabled"):
                service.sync_if_needed(min_interval=0)

        threading.Thread(target=_bg_init, daemon=True).start()

    window.events.shown += on_shown

    try:
        webview.start(debug=False)
    finally:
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
