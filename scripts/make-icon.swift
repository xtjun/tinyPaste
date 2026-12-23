#!/usr/bin/env swift
import AppKit
import CoreGraphics

// 生成 TinyPaste 的 App 图标（AppIcon.icns）。
// 用法：swift scripts/make-icon.swift [输出路径，默认 Resources/AppIcon.icns]

let projectRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let outputURL: URL
if CommandLine.arguments.count > 1 {
    outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
} else {
    outputURL = projectRoot.appendingPathComponent("Resources/AppIcon.icns")
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func roundedPath(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fillLinearGradient(_ ctx: CGContext, path: CGPath, colors: [CGColor], locations: [CGFloat], start: CGPoint, end: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations)!
    ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func drawIcon(in ctx: CGContext) {
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS 图标网格：1024 画布中主体约 824×824，四周留透明边距给阴影。
    let tileRect = CGRect(x: 96, y: 96, width: 832, height: 832)
    let tilePath = roundedPath(tileRect, 188)

    // 整体底部投影
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 32, color: color(0.02, 0.08, 0.24, 0.30))
    ctx.setFillColor(color(0.16, 0.42, 0.92))
    ctx.addPath(tilePath)
    ctx.fillPath()
    ctx.restoreGState()

    // 蓝色渐变底
    fillLinearGradient(
        ctx,
        path: tilePath,
        colors: [color(0.42, 0.76, 1.0), color(0.25, 0.55, 0.98), color(0.13, 0.33, 0.86)],
        locations: [0, 0.48, 1],
        start: CGPoint(x: 230, y: 900),
        end: CGPoint(x: 800, y: 130)
    )

    // 顶部柔和高光
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let highlight = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [color(1, 1, 1, 0.26), color(1, 1, 1, 0.0)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawRadialGradient(
        highlight,
        startCenter: CGPoint(x: 330, y: 870),
        startRadius: 0,
        endCenter: CGPoint(x: 330, y: 870),
        endRadius: 640,
        options: []
    )
    ctx.restoreGState()

    // 内侧细描边
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.setStrokeColor(color(1, 1, 1, 0.22))
    ctx.setLineWidth(5)
    ctx.strokePath()
    ctx.restoreGState()

    // 剪贴板主体
    let bodyRect = CGRect(x: 286, y: 192, width: 452, height: 566)
    let bodyPath = roundedPath(bodyRect, 56)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 28, color: color(0.02, 0.12, 0.36, 0.30))
    ctx.setFillColor(color(0.99, 0.995, 1.0))
    ctx.addPath(bodyPath)
    ctx.fillPath()
    ctx.restoreGState()

    // 纸面顶部非常淡的冷色渐变，增加层次
    fillLinearGradient(
        ctx,
        path: bodyPath,
        colors: [color(0.92, 0.96, 1.0), color(1.0, 1.0, 1.0), color(1.0, 1.0, 1.0)],
        locations: [0, 0.35, 1],
        start: CGPoint(x: 512, y: 758),
        end: CGPoint(x: 512, y: 380)
    )

    // 纸上的文本行
    let lines: [(CGRect, CGColor)] = [
        (CGRect(x: 356, y: 538, width: 312, height: 40), color(0.29, 0.56, 0.98)),
        (CGRect(x: 342, y: 470, width: 340, height: 34), color(0.74, 0.84, 0.98)),
        (CGRect(x: 342, y: 404, width: 286, height: 34), color(0.74, 0.84, 0.98)),
        (CGRect(x: 342, y: 338, width: 212, height: 34), color(0.80, 0.88, 0.99))
    ]
    for (rect, fill) in lines {
        ctx.addPath(roundedPath(rect, rect.height / 2))
        ctx.setFillColor(fill)
        ctx.fillPath()
    }

    // 夹子
    let clipRect = CGRect(x: 388, y: 700, width: 248, height: 126)
    let clipPath = roundedPath(clipRect, 44)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: color(0.45, 0.24, 0.0, 0.28))
    ctx.addPath(clipPath)
    ctx.setFillColor(color(1.0, 0.72, 0.25))
    ctx.fillPath()
    ctx.restoreGState()

    fillLinearGradient(
        ctx,
        path: clipPath,
        colors: [color(1.0, 0.82, 0.42), color(1.0, 0.66, 0.16)],
        locations: [0, 1],
        start: CGPoint(x: 512, y: 826),
        end: CGPoint(x: 512, y: 700)
    )

    // 夹子上的小凹槽
    let gripRect = CGRect(x: 462, y: 792, width: 100, height: 24)
    ctx.addPath(roundedPath(gripRect, 12))
    ctx.setFillColor(color(0.78, 0.42, 0.02, 0.36))
    ctx.fillPath()

    // 右下角小闪光，呼应“轻量、即时”
    drawSparkle(in: ctx, center: CGPoint(x: 760, y: 246), radius: 44, color: color(1, 1, 1, 0.92))
}

func drawSparkle(in ctx: CGContext, center: CGPoint, radius: CGFloat, color: CGColor) {
    let path = CGMutablePath()
    let inner = radius * 0.24
    path.move(to: CGPoint(x: center.x, y: center.y + radius))
    path.addQuadCurve(to: CGPoint(x: center.x + radius, y: center.y), control: CGPoint(x: center.x + inner, y: center.y + inner))
    path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - radius), control: CGPoint(x: center.x + inner, y: center.y - inner))
    path.addQuadCurve(to: CGPoint(x: center.x - radius, y: center.y), control: CGPoint(x: center.x - inner, y: center.y - inner))
    path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + radius), control: CGPoint(x: center.x - inner, y: center.y + inner))
    path.closeSubpath()
    ctx.addPath(path)
    ctx.setFillColor(color)
    ctx.fillPath()
}

func renderPNG(pixelSize: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    cg.scaleBy(x: CGFloat(pixelSize) / 1024.0, y: CGFloat(pixelSize) / 1024.0)
    drawIcon(in: cg)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconsetURL = fm.temporaryDirectory.appendingPathComponent("TinyPaste-\(UUID().uuidString).iconset", isDirectory: true)
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconsetURL) }

let variants: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]
for (name, size) in variants {
    try renderPNG(pixelSize: size).write(to: iconsetURL.appendingPathComponent(name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fputs("iconutil 失败，退出码 \(process.terminationStatus)\n", stderr)
    exit(1)
}
print("已生成 \(outputURL.path)")
