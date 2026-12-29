import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift gen_icon.swift <output-iconset-dir> [master-png-path]\n", stderr)
    exit(1)
}

let iconsetPath = CommandLine.arguments[1]
let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let defaultMasterURL = scriptDir.deletingLastPathComponent().appendingPathComponent("resources/AppIconMaster.png")
let masterURL: URL = CommandLine.arguments.count >= 3
    ? URL(fileURLWithPath: CommandLine.arguments[2])
    : defaultMasterURL

let masterImage: NSImage? = FileManager.default.fileExists(atPath: masterURL.path)
    ? NSImage(contentsOf: masterURL)
    : nil

try? FileManager.default.removeItem(atPath: iconsetPath)
try FileManager.default.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

func drawVectorOptionBFallback(in rect: NSRect) {
    let grad = NSGradient(
        colors: [
            NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.18, alpha: 1.0),
            NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.10, alpha: 1.0),
        ]
    )!
    grad.draw(in: rect, angle: -90)

    let w = rect.width
    let h = rect.height
    let cx = rect.midX

    // 对称几何 A 字折线
    let aPath = NSBezierPath()
    let strokeW = max(1.5, w * 0.095)
    aPath.lineWidth = strokeW
    aPath.lineCapStyle = .round
    aPath.lineJoinStyle = .miter
    aPath.move(to: NSPoint(x: cx - w * 0.24, y: rect.minY + h * 0.36))
    aPath.line(to: NSPoint(x: cx, y: rect.minY + h * 0.75))
    aPath.line(to: NSPoint(x: cx + w * 0.24, y: rect.minY + h * 0.36))
    NSColor(calibratedWhite: 0.94, alpha: 1.0).setStroke()
    aPath.stroke()

    // 底部荧光青蓝 Dock 胶囊条
    let barRect = NSRect(
        x: cx - w * 0.26,
        y: rect.minY + h * 0.20,
        width: w * 0.52,
        height: max(2.0, h * 0.085)
    )
    let barPath = NSBezierPath(roundedRect: barRect, xRadius: barRect.height / 2, yRadius: barRect.height / 2)
    let barGrad = NSGradient(
        starting: NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.39, green: 0.40, blue: 0.95, alpha: 1.0)
    )!
    barGrad.draw(in: barPath, angle: 0)
}

func renderIcon(size: Int, scale: Int, filename: String) {
    let px = size * scale
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    ctx.imageInterpolation = .high
    NSGraphicsContext.current = ctx

    let canvas = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = CGFloat(px) * 0.08
    let bgRect = canvas.insetBy(dx: inset, dy: inset)
    let radius = bgRect.width * 0.225
    let squirclePath = NSBezierPath(roundedRect: bgRect, xRadius: radius, yRadius: radius)

    // macOS 标准轻柔投影
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: px >= 64 ? 0.34 : 0.24)
    shadow.shadowOffset = NSSize(width: 0, height: -CGFloat(px) * 0.015)
    shadow.shadowBlurRadius = CGFloat(px) * 0.025
    shadow.set()
    NSColor.black.setFill()
    squirclePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // 裁切至 Squircle 并绘制 Master 底图
    NSGraphicsContext.saveGraphicsState()
    squirclePath.addClip()
    if let img = masterImage {
        img.draw(
            in: bgRect,
            from: NSRect(origin: .zero, size: img.size),
            operation: .copy,
            fraction: 1.0
        )
    } else {
        drawVectorOptionBFallback(in: bgRect)
    }
    NSGraphicsContext.restoreGraphicsState()

    // 细微内高光描边（增强深色主题 Dock 边缘立体感）
    if px >= 32 {
        let rimWidth = max(1.0, CGFloat(px) / 512.0 * 1.5)
        let rimRect = bgRect.insetBy(dx: rimWidth * 0.5, dy: rimWidth * 0.5)
        let rimPath = NSBezierPath(
            roundedRect: rimRect,
            xRadius: max(1, radius - rimWidth * 0.5),
            yRadius: max(1, radius - rimWidth * 0.5)
        )
        let rimGrad = NSGradient(
            colors: [
                NSColor(calibratedWhite: 1.0, alpha: 0.22),
                NSColor(calibratedWhite: 1.0, alpha: 0.05),
            ]
        )!
        // 描边轮廓裁剪
        NSGraphicsContext.saveGraphicsState()
        rimPath.lineWidth = rimWidth
        NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
        rimPath.stroke()
        _ = rimGrad
        NSGraphicsContext.restoreGraphicsState()
    }

    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: "\(iconsetPath)/\(filename)"))
}

let specs: [(Int, Int, String)] = [
    (16, 1, "icon_16x16.png"),
    (16, 2, "icon_16x16@2x.png"),
    (32, 1, "icon_32x32.png"),
    (32, 2, "icon_32x32@2x.png"),
    (128, 1, "icon_128x128.png"),
    (128, 2, "icon_128x128@2x.png"),
    (256, 1, "icon_256x256.png"),
    (256, 2, "icon_256x256@2x.png"),
    (512, 1, "icon_512x512.png"),
    (512, 2, "icon_512x512@2x.png"),
]

for (s, sc, f) in specs {
    renderIcon(size: s, scale: sc, filename: f)
}