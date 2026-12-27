#!/usr/bin/env swift
// 幕客 · ReelMac 抽象图标概念预览（纯 CoreGraphics 矢量）
// 用法: swift scripts/preview_icon_concepts.swift
// 输出: dist/ReelMac-icon-concepts.png
import AppKit
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    NSColor(calibratedRed: r, green: g, blue: b, alpha: 1).cgColor
}
let bg = rgb(0.106, 0.086, 0.188)       // #1B1630 夜场紫
let frame = rgb(0.949, 0.722, 0.424)    // #F2B86C 暖琥珀
let light = rgb(1.000, 0.890, 0.722)    // #FFE3B8 亮暖金

// kind: 0=幕隙, 1=卷光, 2=折幕M
func drawConcept(_ cg: CGContext, size: CGFloat, kind: Int) {
    let s = size / 1024.0
    cg.saveGState()
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.translateBy(x: 0, y: size)
    cg.scaleBy(x: s, y: -s)
    cg.setFillColor(bg)
    cg.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))

    if kind == 0 {
        // A · 幕隙：两道弧幕拉开，中央一枚播放负形
        let left = CGMutablePath()
        left.move(to: CGPoint(x: 170, y: 170))
        left.addLine(to: CGPoint(x: 330, y: 170))
        left.addCurve(to: CGPoint(x: 410, y: 854),
                      control1: CGPoint(x: 300, y: 420),
                      control2: CGPoint(x: 320, y: 660))
        left.addLine(to: CGPoint(x: 250, y: 854))
        left.addCurve(to: CGPoint(x: 170, y: 170),
                      control1: CGPoint(x: 170, y: 660),
                      control2: CGPoint(x: 150, y: 420))
        left.closeSubpath()
        cg.setFillColor(frame)
        cg.addPath(left)
        cg.fillPath()

        let right = CGMutablePath()
        right.move(to: CGPoint(x: 854, y: 170))
        right.addLine(to: CGPoint(x: 694, y: 170))
        right.addCurve(to: CGPoint(x: 614, y: 854),
                       control1: CGPoint(x: 724, y: 420),
                       control2: CGPoint(x: 704, y: 660))
        right.addLine(to: CGPoint(x: 774, y: 854))
        right.addCurve(to: CGPoint(x: 854, y: 170),
                       control1: CGPoint(x: 854, y: 660),
                       control2: CGPoint(x: 874, y: 420))
        right.closeSubpath()
        cg.setFillColor(frame)
        cg.addPath(right)
        cg.fillPath()

        let tri = CGMutablePath()
        tri.move(to: CGPoint(x: 442, y: 366))
        tri.addLine(to: CGPoint(x: 442, y: 658))
        tri.addLine(to: CGPoint(x: 686, y: 512))
        tri.closeSubpath()
        cg.setFillColor(light)
        cg.setStrokeColor(light)
        cg.setLineWidth(18)
        cg.setLineJoin(.round)
        cg.addPath(tri)
        cg.drawPath(using: .fillStroke)
    } else if kind == 1 {
        // B · 卷光：开口圆环（胶片卷 / Reel）+ 中央光点三角
        cg.setStrokeColor(frame)
        cg.setLineWidth(96)
        cg.setLineCap(.round)
        cg.addArc(center: CGPoint(x: 512, y: 512), radius: 268,
                  startAngle: .pi * 0.22, endAngle: .pi * 1.78, clockwise: false)
        cg.strokePath()

        let tri = CGMutablePath()
        tri.move(to: CGPoint(x: 452, y: 416))
        tri.addLine(to: CGPoint(x: 452, y: 608))
        tri.addLine(to: CGPoint(x: 612, y: 512))
        tri.closeSubpath()
        cg.setFillColor(light)
        cg.setStrokeColor(light)
        cg.setLineWidth(14)
        cg.setLineJoin(.round)
        cg.addPath(tri)
        cg.drawPath(using: .fillStroke)
    } else {
        // C · 折幕 M：两笔粗折线暗示「幕」与 M，去掉设备外框
        cg.setStrokeColor(light)
        cg.setLineWidth(104)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        let m = CGMutablePath()
        m.move(to: CGPoint(x: 236, y: 748))
        m.addLine(to: CGPoint(x: 236, y: 288))
        m.addLine(to: CGPoint(x: 512, y: 604))
        m.addLine(to: CGPoint(x: 788, y: 288))
        m.addLine(to: CGPoint(x: 788, y: 748))
        cg.addPath(m)
        cg.strokePath()

        cg.setStrokeColor(frame)
        cg.setLineWidth(36)
        cg.setLineCap(.round)
        cg.move(to: CGPoint(x: 404, y: 856))
        cg.addLine(to: CGPoint(x: 620, y: 856))
        cg.strokePath()
    }
    cg.restoreGState()
}

func pngData(_ size: Int, kind: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    drawConcept(ctx.cgContext, size: CGFloat(size), kind: kind)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let W: CGFloat = 1400, H: CGFloat = 640
let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                           pixelsWide: Int(W), pixelsHigh: Int(H),
                           bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let pctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = pctx
let cg = pctx.cgContext
cg.setAllowsAntialiasing(true)
cg.setShouldAntialias(true)
cg.setFillColor(rgb(0.945, 0.949, 0.960))
cg.fill(CGRect(x: 0, y: 0, width: W, height: H))

let title = NSAttributedString(string: "幕客 · ReelMac  |  抽象方向对比",
                               attributes: [.font: NSFont.systemFont(ofSize: 30, weight: .semibold),
                                            .foregroundColor: NSColor(calibratedRed: 0.12, green: 0.125, blue: 0.15, alpha: 1)])
title.draw(at: NSPoint(x: 60, y: H - 82))

func drawRounded(_ px: Int, kind: Int, at x: CGFloat, topY: CGFloat, display: CGFloat) {
    let img = NSImage(data: pngData(px, kind: kind))!
    cg.saveGState()
    let rect = CGRect(x: x, y: H - topY - display, width: display, height: display)
    let clip = CGPath(roundedRect: rect, cornerWidth: display * 0.223,
                      cornerHeight: display * 0.223, transform: nil)
    cg.addPath(clip)
    cg.clip()
    img.draw(in: rect)
    cg.restoreGState()
}

let names = ["A · 幕隙", "B · 卷光", "C · 折幕 M"]
let subs = ["双弧拉开 + 播放负形", "开口圆环 + 中央光", "两笔折线暗示 M"]
for i in 0..<3 {
    let x: CGFloat = 60 + CGFloat(i) * 440
    drawRounded(1024, kind: i, at: x, topY: 140, display: 340)
    NSAttributedString(string: names[i],
                       attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .medium),
                                    .foregroundColor: NSColor(calibratedRed: 0.12, green: 0.125, blue: 0.15, alpha: 1)])
        .draw(at: NSPoint(x: x + 8, y: H - 510))
    NSAttributedString(string: subs[i],
                       attributes: [.font: NSFont.systemFont(ofSize: 15),
                                    .foregroundColor: NSColor(calibratedRed: 0.32, green: 0.33, blue: 0.38, alpha: 1)])
        .draw(at: NSPoint(x: x + 8, y: H - 538))
    drawRounded(64, kind: i, at: x + 8, topY: 560, display: 48)
    NSAttributedString(string: "48px 缩略",
                       attributes: [.font: NSFont.systemFont(ofSize: 13),
                                    .foregroundColor: NSColor(calibratedRed: 0.40, green: 0.41, blue: 0.46, alpha: 1)])
        .draw(at: NSPoint(x: x + 68, y: H - 588))
}
NSGraphicsContext.restoreGraphicsState()

let out = root.appendingPathComponent("dist/ReelMac-icon-concepts.png")
try? FileManager.default.createDirectory(at: root.appendingPathComponent("dist"), withIntermediateDirectories: true)
try rep.representation(using: .png, properties: [:])!.write(to: out)
print("CONCEPTS: \(out.path)")
