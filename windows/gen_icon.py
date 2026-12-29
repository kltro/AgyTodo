#!/usr/bin/env python3
"""生成 AgyDock Windows 多分辨率 app.ico 图标与 UI 品牌小图标（基于 Option B 主视觉）。"""

from __future__ import annotations

import sys
from pathlib import Path
from PIL import Image, ImageDraw


def _center_square(im: Image.Image) -> Image.Image:
    im = im.convert("RGBA")
    w, h = im.size
    side = min(w, h)
    left = (w - side) // 2
    top = (h - side) // 2
    return im.crop((left, top, left + side, top + side))


def _draw_vector_fallback(size: int) -> Image.Image:
    img = Image.new("RGBA", (size, size), (18, 22, 31, 255))
    draw = ImageDraw.Draw(img)
    cx = size * 0.5
    lw = max(3, int(round(size * 0.095)))
    draw.line(
        [(cx - size * 0.24, size * 0.64), (cx, size * 0.25), (cx + size * 0.24, size * 0.64)],
        fill=(240, 244, 249, 255),
        width=lw,
        joint="miter",
    )
    bar_x0 = int(round(cx - size * 0.26))
    bar_x1 = int(round(cx + size * 0.26))
    bar_y0 = int(round(size * 0.72))
    bar_y1 = int(round(size * 0.80))
    draw.rounded_rectangle([bar_x0, bar_y0, bar_x1, bar_y1], radius=max(2, (bar_y1 - bar_y0) // 2), fill=(56, 189, 248, 255))
    return img


def build_rounded_icon(master_path: Path | None, out_size: int = 256, margin_ratio: float = 0.06) -> Image.Image:
    ss = out_size * 4
    margin = int(round(ss * margin_ratio))
    body_size = ss - margin * 2
    radius = int(round(body_size * 0.22))

    if master_path and master_path.is_file():
        src = _center_square(Image.open(master_path)).resize((body_size, body_size), Image.Resampling.LANCZOS)
    else:
        src = _draw_vector_fallback(body_size)

    mask = Image.new("L", (body_size, body_size), 0)
    mdraw = ImageDraw.Draw(mask)
    mdraw.rounded_rectangle([0, 0, body_size - 1, body_size - 1], radius=radius, fill=255)

    clipped = Image.new("RGBA", (body_size, body_size), (0, 0, 0, 0))
    clipped.paste(src, (0, 0), mask)

    # 细微内高光描边（无模糊大投影，保持 16px / 24px 任务栏与托盘锐利）
    rim = Image.new("RGBA", (body_size, body_size), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim)
    stroke_w = max(4, int(round(ss / 256.0 * 1.4)))
    rdraw.rounded_rectangle(
        [stroke_w // 2, stroke_w // 2, body_size - 1 - stroke_w // 2, body_size - 1 - stroke_w // 2],
        radius=max(1, radius - stroke_w // 2),
        outline=(255, 255, 255, 48),
        width=stroke_w,
    )
    rim_masked = Image.new("RGBA", (body_size, body_size), (0, 0, 0, 0))
    rim_masked.paste(rim, (0, 0), mask)
    clipped = Image.alpha_composite(clipped, rim_masked)

    canvas = Image.new("RGBA", (ss, ss), (0, 0, 0, 0))
    canvas.paste(clipped, (margin, margin), clipped)
    return canvas.resize((out_size, out_size), Image.Resampling.LANCZOS)


def main() -> int:
    win_dir = Path(__file__).resolve().parent
    repo_root = win_dir.parent
    default_master = repo_root / "resources" / "AppIconMaster.png"
    master_path = Path(sys.argv[2]) if len(sys.argv) > 2 else default_master
    out_path = Path(sys.argv[1]) if len(sys.argv) > 1 else (win_dir / "app.ico")
    out_path.parent.mkdir(parents=True, exist_ok=True)

    base = build_rounded_icon(master_path if master_path.is_file() else None, out_size=256, margin_ratio=0.06)
    ico_sizes = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    try:
        base.save(out_path, format="ICO", sizes=ico_sizes, bitmap_format="bmp")
    except TypeError:
        base.save(out_path, format="ICO", sizes=ico_sizes)

    ui_brand_path = win_dir / "ui" / "brand-icon.png"
    ui_brand_path.parent.mkdir(parents=True, exist_ok=True)
    ui_icon = build_rounded_icon(master_path if master_path.is_file() else None, out_size=64, margin_ratio=0.04)
    ui_icon.save(ui_brand_path, format="PNG", optimize=True)

    print(f"Generated icon: {out_path} and {ui_brand_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())