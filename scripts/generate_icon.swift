#!/usr/bin/env swift
// 幕客 · ReelMac 图标生成器（纯矢量 CoreGraphics，无第三方依赖）
// 用法: swift scripts/generate_icon.swift
// 输出: Resources/AppIcon.iconset/*.png, Resources/AppIcon.icns,
//       Resources/app-icon.png (手机遥控 PWA), dist/ReelMac-icon-preview.png
import AppKit
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    NSColor(calibratedRed: r, green: g, blue: b, alpha: 1).cgColor
}

let bg = rgb(0.106, 0.086, 0.188)       // #1B1630 夜场紫
let frame = rgb(0.949, 0.722, 0.424)    // #F2B86C 暖琥珀
let light = rgb(1.000, 0.890, 0.722)    // #FFE3B8 亮暖金

func roundRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
           cornerWidth: r, cornerHeight: r, transform: nil)
}

// 以 1024 基准坐标绘制图标（top-left 原点）
// 方案 3「幕中 Mac」：描边 Mac 窗口 + 顶部三小点 + 窗内大 M（幕客首字母）+ 底座
func drawIcon(_ cg: CGContext, size: CGFloat) {
    let s = size / 1024.0
    cg.saveGState()
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.translateBy(x: 0, y: size)
    cg.scaleBy(x: s, y: -s)

    // 背景铺满（圆角由 macOS 系统裁切，母版不留圆角）
    cg.setFillColor(bg)
    cg.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))

    // Mac 窗口描边（实心厚线，16px 下仍清晰）
    cg.setStrokeColor(frame)
    cg.setLineWidth(32)
    cg.setLineJoin(.round)
    cg.addPath(roundRect(166, 206, 692, 516, 56))
    cg.strokePath()

    // 顶部三个 Mac 窗口点（在上边框上以负形挖出，避免与粗边框同色融合）
    cg.setFillColor(bg)
    for cx in [242.0, 282.0, 322.0] {
        cg.addPath(CGPath(ellipseIn: CGRect(x: cx - 10, y: 196, width: 20, height: 20), transform: nil))
        cg.fillPath()
    }

    // 窗内大 M（「幕客 / Muke」首字母，与 Mac 构成 M-in-Mac）
    let m = CGMutablePath()
    m.move(to: CGPoint(x: 286, y: 616))
    m.addLine(to: CGPoint(x: 286, y: 308))
    m.addLine(to: CGPoint(x: 356, y: 308))
    m.addLine(to: CGPoint(x: 512, y: 508))
    m.addLine(to: CGPoint(x: 668, y: 308))
    m.addLine(to: CGPoint(x: 738, y: 308))
    m.addLine(to: CGPoint(x: 738, y: 616))
    m.addLine(to: CGPoint(x: 672, y: 616))
    m.addLine(to: CGPoint(x: 672, y: 424))
    m.addLine(to: CGPoint(x: 540, y: 598))
    m.addLine(to: CGPoint(x: 484, y: 598))
    m.addLine(to: CGPoint(x: 352, y: 424))
    m.addLine(to: CGPoint(x: 352, y: 616))
    m.closeSubpath()
    cg.setFillColor(light)
    cg.setStrokeColor(light)
    cg.setLineWidth(16)
    cg.setLineJoin(.round)
    cg.addPath(m)
    cg.drawPath(using: .fillStroke)

    // Mac 支架与底座
    cg.setFillColor(frame)
    cg.addPath(roundRect(458, 738, 108, 54, 8))
    cg.fillPath()
    cg.addPath(roundRect(382, 792, 260, 40, 18))
    cg.fillPath()

    cg.restoreGState()
}

func pngData(_ size: Int, draw: (CGContext, CGFloat) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    draw(ctx.cgContext, CGFloat(size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// 1. iconset + icns
let iconset = root.appendingPathComponent("Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let entries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]
for (name, px) in entries {
    try pngData(px, draw: { cg, sz in drawIcon(cg, size: sz) }).write(to: iconset.appendingPathComponent(name))
}
let icns = root.appendingPathComponent("Resources/AppIcon.icns")
try? FileManager.default.removeItem(at: icns)
let task = Process()
task.launchPath = "/usr/bin/iconutil"
task.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try task.run()
task.waitUntilExit()
guard task.terminationStatus == 0 else { fatalError("iconutil failed") }

// 2. 手机遥控 PWA 图标（同时供 /guoduo-icon.png 与 /app-icon.png 路由使用）
try pngData(256, draw: { cg, sz in drawIcon(cg, size: sz) })
    .write(to: root.appendingPathComponent("Resources/app-icon.png"))

// 3. 实际效果预览图：macOS 圆角裁切 + 多尺寸 + Dock 场景
let W: CGFloat = 1400, H: CGFloat = 900
let previewRep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                  pixelsWide: Int(W), pixelsHigh: Int(H),
                                  bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB,
                                  bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let pctx = NSGraphicsContext(bitmapImageRep: previewRep)!
NSGraphicsContext.current = pctx
let cg = pctx.cgContext
cg.setAllowsAntialiasing(true)
cg.setShouldAntialias(true)

// 浅色桌面背景
cg.setFillColor(rgb(0.945, 0.949, 0.960))
cg.fill(CGRect(x: 0, y: 0, width: W, height: H))

// macOS 系统圆角裁切（约 22% 边长）
func drawRounded(_ px: Int, at x: CGFloat, y: CGFloat, display: CGFloat) {
    let img = NSImage(data: pngData(px, draw: { cg, sz in drawIcon(cg, size: sz) }))!
    cg.saveGState()
    let rect = CGRect(x: x, y: H - y - display, width: display, height: display)
    let clip = CGPath(roundedRect: rect, cornerWidth: display * 0.223,
                      cornerHeight: display * 0.223, transform: nil)
    cg.addPath(clip)
    cg.clip()
    img.draw(in: rect)
    cg.restoreGState()
}

// 顶部大图 + 说明
cg.saveGState()
cg.setFillColor(rgb(0.120, 0.125, 0.150))
let title = NSAttributedString(string: "幕客 · ReelMac  |  macOS 图标实际效果",
                               attributes: [.font: NSFont.systemFont(ofSize: 30, weight: .semibold),
                                            .foregroundColor: NSColor(calibratedRed: 0.12, green: 0.125, blue: 0.15, alpha: 1)])
title.draw(at: NSPoint(x: 60, y: H - 82))
cg.restoreGState()

drawRounded(1024, at: 60, y: 140, display: 430)

// 右侧：实际尺寸对比（在 mac 上 1:1 像素）
let labelAttr: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 16, weight: .medium),
    .foregroundColor: NSColor(calibratedRed: 0.32, green: 0.33, blue: 0.38, alpha: 1)
]
func label(_ text: String, _ x: CGFloat, _ y: CGFloat) {
    NSAttributedString(string: text, attributes: labelAttr)
        .draw(at: NSPoint(x: x, y: H - y))
}
label("Finder / Dock 实际尺寸（1:1）", 570, 150)
let sizes: [(Int, CGFloat)] = [(128, 128), (64, 64), (32, 32), (16, 16)]
var cy: CGFloat = 230
for (px, disp) in sizes {
    drawRounded(px, at: 570, y: cy, display: disp)
    let attr: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 15),
        .foregroundColor: NSColor(calibratedRed: 0.32, green: 0.33, blue: 0.38, alpha: 1)
    ]
    let pt = NSPoint(x: 570 + disp + 22, y: H - (cy + disp / 2 + 7))
    NSAttributedString(string: "\(px) × \(px) px", attributes: attr).draw(at: pt)
    cy += disp + 38
}

// 底部 Dock 模拟
let dockY: CGFloat = 60 // bottom-left 原点，对应距顶 730
let dock = CGPath(roundedRect: CGRect(x: 60, y: dockY, width: W - 120, height: 110),
                  cornerWidth: 28, cornerHeight: 28, transform: nil)
cg.saveGState()
cg.setFillColor(rgb(0.980, 0.982, 0.990))
cg.addPath(dock)
cg.fillPath()
cg.setStrokeColor(rgb(0.860, 0.870, 0.895))
cg.setLineWidth(1.5)
cg.addPath(dock)
cg.strokePath()
cg.restoreGState()
drawRounded(128, at: 96, y: 739, display: 92)
label("Dock 中的「幕客」", 210, 762)

NSGraphicsContext.restoreGraphicsState()
let previewURL = root.appendingPathComponent("dist/ReelMac-icon-preview.png")
try? FileManager.default.createDirectory(at: root.appendingPathComponent("dist"), withIntermediateDirectories: true)
try previewRep.representation(using: .png, properties: [:])!.write(to: previewURL)

print("ICON OK: \(icns.path)")
print("PWA ICON: \(root.appendingPathComponent("Resources/app-icon.png").path)")
print("PREVIEW: \(previewURL.path)")
