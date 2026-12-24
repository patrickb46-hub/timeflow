import AppKit
import Foundation

// 生成 1024×1024 应用图标：渐变底 + 白色日历卡片 + 完成勾
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let size: CGFloat = 1024

let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else { exit(1) }

// 圆角底 + 蓝紫渐变
let bgRect = CGRect(x: 48, y: 48, width: 928, height: 928)
let bgPath = CGPath(roundedRect: bgRect, cornerWidth: 210, cornerHeight: 210, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()
let c1 = NSColor(calibratedRed: 0.30, green: 0.44, blue: 0.98, alpha: 1).cgColor
let c2 = NSColor(calibratedRed: 0.62, green: 0.36, blue: 0.95, alpha: 1).cgColor
if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                         colors: [c1, c2] as CFArray,
                         locations: [0, 1]) {
    ctx.drawLinearGradient(grad,
                           start: CGPoint(x: 48, y: 976),
                           end: CGPoint(x: 976, y: 48),
                           options: [])
}
ctx.restoreGState()

// 日历卡片
let card = CGRect(x: 216, y: 250, width: 592, height: 540)
let cardPath = CGPath(roundedRect: card, cornerWidth: 72, cornerHeight: 72, transform: nil)
ctx.setFillColor(NSColor.white.withAlphaComponent(0.97).cgColor)
ctx.addPath(cardPath)
ctx.fillPath()

// 顶部色条
ctx.saveGState()
ctx.addPath(cardPath)
ctx.clip()
ctx.setFillColor(NSColor(calibratedRed: 0.34, green: 0.47, blue: 0.98, alpha: 1).cgColor)
ctx.fill(CGRect(x: 216, y: 700, width: 592, height: 90))
ctx.restoreGState()

// 三行任务条
let widths: [CGFloat] = [420, 480, 350]
for i in 0..<3 {
    let y = 600 - CGFloat(i) * 108
    let dot = CGRect(x: 268, y: y, width: 34, height: 34)
    ctx.setFillColor(NSColor(calibratedRed: 0.34, green: 0.47, blue: 0.98, alpha: 0.9).cgColor)
    ctx.addPath(CGPath(roundedRect: dot, cornerWidth: 10, cornerHeight: 10, transform: nil))
    ctx.fillPath()

    let line = CGRect(x: 326, y: y, width: widths[i], height: 34)
    ctx.setFillColor(NSColor(calibratedRed: 0.34, green: 0.47, blue: 0.98, alpha: 0.22).cgColor)
    ctx.addPath(CGPath(roundedRect: line, cornerWidth: 17, cornerHeight: 17, transform: nil))
    ctx.fillPath()
}

// 右下角完成勾
let badgeCenter = CGPoint(x: 800, y: 258)
ctx.setFillColor(NSColor(calibratedRed: 0.18, green: 0.75, blue: 0.44, alpha: 1).cgColor)
ctx.fillEllipse(in: CGRect(x: badgeCenter.x - 128, y: badgeCenter.y - 128, width: 256, height: 256))
ctx.setStrokeColor(NSColor.white.cgColor)
ctx.setLineWidth(42)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: 740, y: 252))
ctx.addLine(to: CGPoint(x: 788, y: 204))
ctx.addLine(to: CGPoint(x: 866, y: 292))
ctx.strokePath()

img.unlockFocus()

guard let tiff = img.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    exit(1)
}
try? png.write(to: URL(fileURLWithPath: outPath))
print("写好了 \(outPath)")
