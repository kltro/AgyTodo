import AppKit
import SwiftUI

enum BrandIcon {
    /// 绘制与 Option B「几何 A-Dock」一致的菜单栏模板小图标（16pt / 14pt 下锐利清晰，自动适配深浅色状态栏）
    static func menuBarTemplateImage(pointSize: CGFloat = 14) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: false) { rect in
            let w = rect.width
            let h = rect.height
            let cx = rect.midX

            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            // 上半部对称几何 A 尖峰折线
            let chevron = NSBezierPath()
            chevron.lineWidth = max(1.6, w * 0.145)
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            chevron.move(to: NSPoint(x: cx - w * 0.30, y: rect.minY + h * 0.34))
            chevron.line(to: NSPoint(x: cx, y: rect.minY + h * 0.85))
            chevron.line(to: NSPoint(x: cx + w * 0.30, y: rect.minY + h * 0.34))
            chevron.stroke()

            // 底部圆角 Dock 胶囊横条
            let barHeight = max(1.8, h * 0.15)
            let barRect = NSRect(
                x: cx - w * 0.34,
                y: rect.minY + h * 0.12,
                width: w * 0.68,
                height: barHeight
            )
            let bar = NSBezierPath(roundedRect: barRect, xRadius: barHeight / 2, yRadius: barHeight / 2)
            bar.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct BrandGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        let cx = rect.midX
        p.move(to: CGPoint(x: cx - w * 0.28, y: rect.minY + h * 0.64))
        p.addLine(to: CGPoint(x: cx, y: rect.minY + h * 0.16))
        p.addLine(to: CGPoint(x: cx + w * 0.28, y: rect.minY + h * 0.64))
        return p
    }
}

struct BrandAppIconBadge: View {
    var size: CGFloat = 22

    var body: some View {
        Group {
            if let appImg = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage {
                Image(nsImage: appImg)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.13, green: 0.15, blue: 0.21), Color(red: 0.06, green: 0.08, blue: 0.11)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    VStack(spacing: max(1, size * 0.08)) {
                        BrandGlyphShape()
                            .stroke(
                                Color.white.opacity(0.94),
                                style: StrokeStyle(lineWidth: max(1.5, size * 0.11), lineCap: .round, lineJoin: .round)
                            )
                            .frame(width: size * 0.62, height: size * 0.44)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.22, green: 0.74, blue: 0.97), Color(red: 0.39, green: 0.40, blue: 0.95)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: size * 0.56, height: max(2, size * 0.10))
                    }
                }
                .frame(width: size, height: size)
            }
        }
    }
}
