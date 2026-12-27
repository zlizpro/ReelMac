import SwiftUI

/// 竖屏剧两侧环境光：封面小图模糊、压暗后铺底，播放中不取帧、不换图（与 Android 版一致）。
public struct AmbientLightView: View {
    public static let labels = ["关闭", "亮", "中", "暗"]
    private static let gains: [Double] = [0, 0.5, 0.38, 0.26]

    public let coverURL: String?
    public let level: Int

    public init(coverURL: String?, level: Int = 2) {
        self.coverURL = coverURL
        self.level = level
    }

    public var body: some View {
        let gain = Self.gains[max(0, min(level, Self.gains.count - 1))]
        Group {
            if gain > 0, let url = coverURL.flatMap({ URL(string: $0) }) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(1.35)
                            .blur(radius: 48)
                            .saturation(1.15)
                            .opacity(gain)
                            .clipped()
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.22), value: level)
    }
}
