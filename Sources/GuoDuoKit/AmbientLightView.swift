import SwiftUI

/// 竖屏剧两侧环境光：封面小图模糊、压暗后铺底，播放中不取帧、不换图（与 Android 版一致）。
/// 必须严格用 GeometryReader 固定为播放器可用尺寸；resizable + scaleEffect 若不钉住尺寸，
/// 会把上层 ZStack 撑大，导致视频放大、控制条和菜单被挤出可视区域。
public struct AmbientLightView: View {
    public static let labels = ["关闭", "弱", "中", "强"]
    /// 0 关闭 / 1 弱 / 2 中 / 3 强，指数和 UI 文案方向一致（越大越亮）
    private static let gains: [Double] = [0, 0.26, 0.38, 0.5]

    public let coverURL: String?
    public let level: Int

    public init(coverURL: String?, level: Int = 2) {
        self.coverURL = coverURL
        self.level = level
    }

    public var body: some View {
        let gain = Self.gains[max(0, min(level, Self.gains.count - 1))]
        GeometryReader { proxy in
            if gain > 0, let url = coverURL.flatMap({ URL(string: $0) }),
               proxy.size.width > 0, proxy.size.height > 0 {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .scaleEffect(1.35)
                            .blur(radius: 48)
                            .saturation(1.15)
                            .opacity(gain)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                    } else {
                        Color.clear
                    }
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.22), value: level)
    }
}
