import AppKit
import ApplicationServices

/// 手机遥控器在非播放页面上的方向键焦点导航：用 macOS 辅助功能树找到当前可见窗口里的可操作控件，
/// 用方向键按几何方向移动，OK 执行 AXPress，并画一个稳定的绿色焦点框。
@MainActor
final class RemoteFocusNavigator {
    static let shared = RemoteFocusNavigator()

    private struct Target {
        let el: AXUIElement
        let frame: CGRect
        let label: String
        let inMainContent: Bool
    }

    private var current: AXUIElement?
    private var currentFrame: CGRect?
    private var ring: NSWindow?

    private init() {}

    func move(_ key: String) {
        let targets = collectTargets()
        guard !targets.isEmpty else { clear(); return }
        var idx: Int? = nil
        if let cf = currentFrame {
            // SwiftUI 重绘后 AXUIElement 包装对象会变化，用屏幕坐标匹配当前焦点更稳
            idx = targets.firstIndex { t in
                abs(t.frame.minX - cf.minX) < 6 && abs(t.frame.minY - cf.minY) < 6 &&
                abs(t.frame.width - cf.width) < 6 && abs(t.frame.height - cf.height) < 6
            }
        }
        if idx == nil {
            let content = targets.filter { $0.inMainContent }
            let pool = content.isEmpty ? targets : content
            // 起始点：最靠上、同排最靠左的可操作控件
            let initial = pool.enumerated().min { a, b in
                if abs(a.element.frame.midY - b.element.frame.midY) > 24 {
                    return a.element.frame.midY > b.element.frame.midY
                }
                return a.element.frame.minX < b.element.frame.minX
            }?.offset ?? 0
            idx = targets.firstIndex { CFEqual($0.el, pool[initial].el) } ?? 0
            focus(targets[idx!])
            return
        }
        let cur = targets[idx!]
        let cc = CGPoint(x: cur.frame.midX, y: cur.frame.midY)
        var best: (Int, CGFloat)?
        for (i, t) in targets.enumerated() where i != idx! {
            let c = CGPoint(x: t.frame.midX, y: t.frame.midY)
            let dx = c.x - cc.x, dy = c.y - cc.y
            var primary: CGFloat = 0
            var perp: CGFloat = 0
            switch key {
            case "up": primary = dy; perp = abs(dx)
            case "down": primary = -dy; perp = abs(dx)
            case "left": primary = -dx; perp = abs(dy)
            case "right": primary = dx; perp = abs(dy)
            default: return
            }
            if primary <= 4 { continue }
            let score = primary + perp * 2.4
            if best == nil || score < best!.1 { best = (i, score) }
        }
        guard let next = best?.0 else { return }
        focus(targets[next])
    }

    func activate() {
        guard let cur = current else { return }
        let role = str(cur, kAXRoleAttribute)
        if role == "AXTextField" || role == "AXTextArea" {
            AXUIElementSetAttributeValue(cur, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        } else {
            _ = AXUIElementPerformAction(cur, kAXPressAction as CFString)
        }
        clear()
    }

    func clear() {
        current = nil
        currentFrame = nil
        ring?.orderOut(nil)
    }

    private func focus(_ t: Target) {
        current = t.el
        currentFrame = t.frame
        showRing(t.frame)
    }

    private func showRing(_ f: CGRect) {
        let padded = f.insetBy(dx: -5, dy: -5)
        if ring == nil {
            let w = NSWindow(contentRect: padded, styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
            w.isReleasedWhenClosed = false
            w.contentView = FocusRingView(frame: NSRect(origin: .zero, size: padded.size))
            ring = w
        }
        ring?.ignoresMouseEvents = true
        ring?.setFrame(padded, display: true)
        ring?.contentView?.frame = NSRect(origin: .zero, size: padded.size)
        ring?.orderFrontRegardless()
    }

    private func collectTargets() -> [Target] {
        let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        var wins: [AXUIElement] = []
        if let arr = attr(app, kAXWindowsAttribute) as? [AXUIElement] { wins = arr }
        if let fv = attr(app, kAXFocusedWindowAttribute) {
            let fw = fv as! AXUIElement
            if !wins.contains(where: { CFEqual($0, fw) }) { wins.append(fw) }
        }
        var out: [Target] = []
        for w in wins {
            guard let wf = frame(w), wf.width >= 40, wf.height >= 40 else { continue }
            if let min = boolAttr(w, kAXMinimizedAttribute), min { continue }
            let title = str(w, kAXTitleAttribute)
            if title.contains("独立播放器") { continue }
            let screen = NSScreen.screens.first(where: { $0.frame.intersects(wf) })?.frame ?? NSScreen.main?.frame ?? wf
            let visible = wf.intersection(screen)
            if visible.width < 40 || visible.height < 40 { continue }
            walk(w, window: wf, screen: screen, depth: 0, out: &out)
        }
        // 去掉完全重叠的重复项（同一按钮的包装层）
        var seen = Set<String>()
        return out.filter { t in
            let key = "\(Int(t.frame.minX.rounded())):\(Int(t.frame.minY.rounded())):\(Int(t.frame.width.rounded())):\(Int(t.frame.height.rounded())):\(t.label)"
            if seen.contains(key) { return false }
            seen.insert(key)
            return true
        }
    }

    private func walk(_ el: AXUIElement, window: CGRect, screen: CGRect, depth: Int, out: inout [Target]) {
        if depth > 18 || out.count > 600 { return }
        let role = str(el, kAXRoleAttribute)
        if ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXTextField", "AXTextArea", "AXLink", "AXMenuItem"].contains(role) {
            if boolAttr(el, kAXEnabledAttribute) != false, let f = frame(el), f.width >= 8, f.height >= 8 {
                let c = CGPoint(x: f.midX, y: f.midY)
                let titleBar = c.y > window.maxY - 26
                let label = str(el, kAXTitleAttribute)
                let desc = str(el, kAXDescriptionAttribute)
                let val = str(el, kAXValueAttribute)
                let name = !label.isEmpty ? label : (!desc.isEmpty ? desc : val)
                let usable = !name.isEmpty || role == "AXTextField" || role == "AXTextArea"
                if usable && !titleBar && screen.contains(c) && window.insetBy(dx: -2, dy: -2).intersects(f) {
                    out.append(Target(el: el, frame: f, label: name.isEmpty ? "输入框" : name,
                                      inMainContent: c.x > window.minX + 150 && window.width > 620))
                }
            }
        }
        if let kids = attr(el, kAXChildrenAttribute) as? [AXUIElement] {
            for k in kids { walk(k, window: window, screen: screen, depth: depth + 1, out: &out) }
        }
    }

    private func attr(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, key as CFString, &v) == .success else { return nil }
        return v
    }

    private func str(_ el: AXUIElement, _ key: String) -> String {
        (attr(el, key) as? String) ?? ""
    }

    private func boolAttr(_ el: AXUIElement, _ key: String) -> Bool? {
        guard let v = attr(el, key), CFGetTypeID(v) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue((v as! CFBoolean))
    }

    private func frame(_ el: AXUIElement) -> CGRect? {
        guard let pv = attr(el, kAXPositionAttribute), let sv = attr(el, kAXSizeAttribute),
              CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }
}

private final class FocusRingView: NSView {
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
        NSColor(calibratedRed: 0, green: 0.63, blue: 0.2, alpha: 0.14).setFill()
        path.fill()
        NSColor(calibratedRed: 0, green: 0.72, blue: 0.25, alpha: 0.95).setStroke()
        path.lineWidth = 3
        path.stroke()
    }
}
