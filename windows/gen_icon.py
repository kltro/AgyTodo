#!/usr/bin/env python3
"""生成 AgyDock Windows 多分辨率 app.ico 图标文件。"""

from __future__ import annotations

import sys
from pathlib import Path
from PIL import Image, ImageDraw


def draw_agydock_icon(size: int = 256) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    pad = int(size * 0.06)
    r = int(size * 0.22)
    # 渐变感深蓝紫圆角底
    draw.rounded_rectangle([pad, pad, size - pad, size - pad], radius=r, fill=(32, 62, 138, 255))
    inner_pad = int(size * 0.09)
    draw.rounded_rectangle([inner_pad, inner_pad, size - inner_pad, size - inner_pad], radius=int(r * 0.85), fill=(41, 84, 178, 255))

    # 左侧待办勾选符号
    lw = max(2, int(size * 0.075))
    p1 = (int(size * 0.22), int(size * 0.54))
    p2 = (int(size * 0.34), int(size * 0.67))
    p3 = (int(size * 0.49), int(size * 0.38))
    draw.line([p1, p2, p3], fill=(92, 214, 133, 255), width=lw, joint="curve")

    # 右侧递增 Token 柱状图
    bars = [
        (0.55, 0.56, 0.76, (125, 211, 252, 255)),
        (0.65, 0.42, 0.76, (94, 168, 255, 255)),
        (0.75, 0.28, 0.76, (255, 255, 255, 255)),
    ]
    bw = max(2, int(size * 0.075))
    br = max(1, int(bw * 0.4))
    for rx, ry_top, ry_bot, color in bars:
        x0 = int(size * rx)
        y0 = int(size * ry_top)
        y1 = int(size * ry_bot)
        draw.rounded_rectangle([x0, y0, x0 + bw, y1], radius=br, fill=color)

    return img


def main() -> int:
    out_path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent / "app.ico"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    base = draw_agydock_icon(256)
    base.save(
        out_path,
        format="ICO",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )
    print(f"Generated icon: {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
