import AppKit
import Combine
import SwiftUI

/// 弹幕显示设置（沿用 Android 版的档位定义）。
public struct DanmakuSettings: Codable, Equatable {
    public static let speeds: [Double] = [0.7, 1.0, 1.4]
    public static let speedLabels = ["慢", "标准", "快"]
    public static let sizes: [CGFloat] = [18, 22, 28]
    public static let sizeLabels = ["小", "中", "大"]
    public static let alphas: [Double] = [0.25, 0.5, 0.75, 1.0]
    public static let alphaLabels = ["25%", "50%", "75%", "100%"]
    public static let lineOptions: [Int] = [0, 1, 2, 3, 4]
    public static let lineLabels = ["不限", "1 行", "2 行", "3 行", "4 行"]
    public static let placeLabels = ["顶部", "中部", "底部"]

    public var enabled = true
    public var speedIndex = 1
    public var sizeIndex = 1
    public var alphaIndex = 2
    public var lineIndex = 0
    public var placeIndex = 1
    public var maxOnScreen = 32

    public init(enabled: Bool = true, speedIndex: Int = 1, sizeIndex: Int = 1,
                alphaIndex: Int = 2, lineIndex: Int = 0, placeIndex: Int = 1,
                maxOnScreen: Int = 32) {
        self.enabled = enabled
        self.speedIndex = speedIndex
        self.sizeIndex = sizeIndex
        self.alphaIndex = alphaIndex
        self.lineIndex = lineIndex
        self.placeIndex = placeIndex
        self.maxOnScreen = maxOnScreen
    }
}

/// SwiftUI Canvas 弹幕层：按播放时间轴滚屏，支持速度/字号/透明度/行数/位置。
public struct DanmakuOverlay: View {
    public let items: [DanmakuItem]
    public let currentTime: Double
    public let isPlaying: Bool
    public var settings: DanmakuSettings

    /// 记录当前播放时间更新的锚点，供 TimelineView 平滑插值。
    @State private var anchor = Date()

    public init(items: [DanmakuItem], currentTime: Double, isPlaying: Bool,
                settings: DanmakuSettings = DanmakuSettings()) {
        self.items = items
        self.currentTime = currentTime
        self.isPlaying = isPlaying
        self.settings = settings
    }

    public var body: some View {
        Group {
            if settings.enabled && isPlaying && !items.isEmpty {
                // 播放中才驱动 TimelineView，并以 30fps 重绘，降低 CPU/GPU 占用。
                TimelineView(.periodic(from: anchor, by: 1.0 / 30.0)) { timeline in
                    canvasView(now: timeline.date)
                }
            } else {
                // 暂停/关闭弹幕/无弹幕时静态绘制，不保持 60fps 刷新。
                canvasView(now: nil)
            }
        }
        .onChange(of: currentTime) { _ in anchor = Date() }
        .allowsHitTesting(false)
    }

    private func canvasView(now: Date?) -> some View {
        Canvas { ctx, size in
            guard settings.enabled, !items.isEmpty else { return }
            let t = currentTime + ((isPlaying && now != nil) ? now!.timeIntervalSince(anchor) : 0)
            let fontSize = DanmakuSettings.sizes[clamped(settings.sizeIndex, DanmakuSettings.sizes.count)]
            let alpha = DanmakuSettings.alphas[clamped(settings.alphaIndex, DanmakuSettings.alphas.count)]
            let speedFactor = DanmakuSettings.speeds[clamped(settings.speedIndex, DanmakuSettings.speeds.count)]
            let speedPx = 115 * speedFactor * max(size.width, 320) / 900
            let lineCap = settings.lineIndex == 0
                ? max(1, Int((size.height * 0.42) / (fontSize + 10)))
                : DanmakuSettings.lineOptions[clamped(settings.lineIndex, DanmakuSettings.lineOptions.count)]
            let bandTop: CGFloat = {
                switch settings.placeIndex {
                case 0: return size.height * 0.08
                case 2: return size.height * 0.62
                default: return size.height * 0.30
                }
            }()
            let bandHeight = CGFloat(lineCap) * (fontSize + 10)
            let font = Font.system(size: fontSize, weight: .semibold)

            // 只取当前时间附近的一段，避免每帧扫描数千条
            let window = items.filter { item in
                let offset = Double(item.offsetMs) / 1000.0
                return offset <= t + 0.2 && offset >= t - 14
            }
            let visible = window.suffix(settings.maxOnScreen)

            for item in visible {
                let offset = Double(item.offsetMs) / 1000.0
                let elapsed = t - offset
                guard elapsed >= 0 else { continue }
                let text = CommentEmoji.render(item.text)
                let lane = hash_id(item.id, lineCap)
                let y = bandTop + CGFloat(lane) * (fontSize + 10) + fontSize / 2
                guard y <= bandTop + bandHeight else { continue }
                let textWidth = NSString(string: text).size(
                    withAttributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold)]
                ).width
                let x = size.width - elapsed * speedPx
                guard x + textWidth > 0, x < size.width else { continue }
                let life = (size.width + textWidth) / speedPx
                guard elapsed < life else { continue }

                var color = Self.parseColor(item.color ?? "#FFFFFF")
                if item.isMine == true { color = .accentColor }
                let fade = min(1.0, (life - elapsed) / 0.6)
                let opacity = alpha * max(0, fade)
                ctx.draw(Text(text).font(font).foregroundColor(.black.opacity(0.65 * opacity)),
                         at: CGPoint(x: x + 1, y: y + 1), anchor: .leading)
                ctx.draw(Text(text).font(font).foregroundColor(color.opacity(opacity)),
                         at: CGPoint(x: x, y: y), anchor: .leading)
            }
        }
    }

    private func clamped(_ i: Int, _ count: Int) -> Int { max(0, min(i, count - 1)) }
    private func hash_id(_ s: String, _ lanes: Int) -> Int {
        var h = 5381
        for b in s.utf8 { h = ((h << 5) &+ h) &+ Int(b) }
        return abs(h % max(1, lanes))
    }

    private static func parseColor(_ hex: String) -> Color {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return .white }
        return Color(red: Double((v >> 16) & 0xFF) / 255,
                     green: Double((v >> 8) & 0xFF) / 255,
                     blue: Double(v & 0xFF) / 255)
    }
}
