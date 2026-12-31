import AppKit
import CryptoKit
import ImageIO
import SwiftUI

/// 主程序 AppIcon（侧边栏品牌区使用真实应用图标，而不是文字占位 Logo）。
enum RMAppIcon {
    static var image: NSImage {
        if let icon = NSApp.applicationIconImage, icon.size.width > 0 {
            return icon
        }
        if let url = Bundle.main.url(forResource: "app-icon", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSImage()
    }
}

/// 原生侧边栏材质（NSVisualEffectView .sidebar）。
struct RMSidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .withinWindow
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .sidebar
        nsView.state = .active
    }
}

/// 桌面草图对应的语义色：浅色为 macOS 资料库质感，深色沿用原 ReelMac 深色观感。
extension Color {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    static let rmCanvas = dynamic(
        light: NSColor(calibratedRed: 0.980, green: 0.976, blue: 0.969, alpha: 1),
        dark: NSColor(calibratedRed: 0.063, green: 0.063, blue: 0.067, alpha: 1))
    static let rmSidebar = dynamic(
        light: NSColor(calibratedRed: 0.941, green: 0.933, blue: 0.922, alpha: 1),
        dark: NSColor(calibratedRed: 0.082, green: 0.082, blue: 0.090, alpha: 1))
    static let rmSurface = dynamic(
        light: NSColor(calibratedWhite: 1, alpha: 1),
        dark: NSColor(calibratedRed: 0.110, green: 0.110, blue: 0.122, alpha: 1))
    static let rmSurface2 = dynamic(
        light: NSColor(calibratedRed: 0.965, green: 0.957, blue: 0.945, alpha: 1),
        dark: NSColor(calibratedRed: 0.137, green: 0.137, blue: 0.149, alpha: 1))
    static let rmText = dynamic(
        light: NSColor(calibratedRed: 0.145, green: 0.145, blue: 0.137, alpha: 1),
        dark: NSColor(calibratedRed: 0.961, green: 0.961, blue: 0.957, alpha: 1))
    static let rmSecondary = dynamic(
        light: NSColor(calibratedRed: 0.408, green: 0.400, blue: 0.380, alpha: 1),
        dark: NSColor(calibratedRed: 0.682, green: 0.667, blue: 0.639, alpha: 1))
    static let rmMuted = dynamic(
        light: NSColor(calibratedRed: 0.569, green: 0.553, blue: 0.525, alpha: 1),
        dark: NSColor(calibratedRed: 0.490, green: 0.478, blue: 0.455, alpha: 1))
    static let rmBorder = dynamic(
        light: NSColor(calibratedRed: 0.894, green: 0.882, blue: 0.863, alpha: 1),
        dark: NSColor(calibratedRed: 0.180, green: 0.180, blue: 0.196, alpha: 1))
    static let rmAccent = dynamic(
        light: NSColor(calibratedRed: 0.0, green: 0.627, blue: 0.200, alpha: 1),
        dark: NSColor(calibratedRed: 0.212, green: 0.816, blue: 0.416, alpha: 1))
    static let rmAccentStrong = dynamic(
        light: NSColor(calibratedRed: 0.0, green: 0.478, blue: 0.153, alpha: 1),
        dark: NSColor(calibratedRed: 0.212, green: 0.816, blue: 0.416, alpha: 1))
    static let rmAccentSoft = dynamic(
        light: NSColor(calibratedRed: 0.906, green: 0.957, blue: 0.918, alpha: 1),
        dark: NSColor(calibratedRed: 0.212, green: 0.816, blue: 0.416, alpha: 0.14))
}

/// 自动换行的流式标签布局（分类页筛选项 / 通用 chips）。
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            widest = max(widest, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > bounds.width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                      proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// 没有封面时的稳定渐变占位（按标题取色，避免随机闪烁）。
struct RMPlaceholderPoster: View {
    let title: String
    private static let palettes: [[Color]] = [
        [Color(red: 0.21, green: 0.31, blue: 0.41), Color(red: 0.11, green: 0.15, blue: 0.22), Color(red: 0.55, green: 0.36, blue: 0.26)],
        [Color(red: 0.36, green: 0.24, blue: 0.32), Color(red: 0.17, green: 0.11, blue: 0.21), Color(red: 0.76, green: 0.49, blue: 0.40)],
        [Color(red: 0.18, green: 0.34, blue: 0.38), Color(red: 0.09, green: 0.18, blue: 0.22), Color(red: 0.44, green: 0.60, blue: 0.52)],
        [Color(red: 0.45, green: 0.31, blue: 0.19), Color(red: 0.18, green: 0.12, blue: 0.11), Color(red: 0.79, green: 0.60, blue: 0.34)],
        [Color(red: 0.22, green: 0.32, blue: 0.43), Color(red: 0.11, green: 0.16, blue: 0.23), Color(red: 0.57, green: 0.66, blue: 0.72)],
        [Color(red: 0.40, green: 0.26, blue: 0.29), Color(red: 0.20, green: 0.13, blue: 0.16), Color(red: 0.74, green: 0.55, blue: 0.47)],
        [Color(red: 0.27, green: 0.36, blue: 0.24), Color(red: 0.12, green: 0.18, blue: 0.13), Color(red: 0.69, green: 0.65, blue: 0.46)],
        [Color(red: 0.31, green: 0.25, blue: 0.42), Color(red: 0.14, green: 0.11, blue: 0.24), Color(red: 0.61, green: 0.53, blue: 0.78)]
    ]

    private var palette: [Color] {
        let sum = title.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return Self.palettes[abs(sum) % Self.palettes.count]
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// 跨 Task 边界传已解码图片的盒子：NSImage 在 macOS 14 前未标 Sendable，这里由主线程独占读写。
private struct RMImageBox: @unchecked Sendable { let image: NSImage }

/// 封面图加载器：下载后按显示尺寸降采样，并用 NSCache 限制解码图内存（避免全尺寸海报解码占数百 MB）。
@MainActor
final class RMImageLoader {
    static let shared = RMImageLoader()
    private let cache = NSCache<NSString, NSImage>()
    private var inflight: [String: Task<RMImageBox?, Never>] = [:]
    nonisolated private static let diskLimit: Int64 = 300 << 20
    nonisolated private static let trimLock = NSLock()
    nonisolated(unsafe) private static var lastTrimAt: TimeInterval = 0
    nonisolated private static let diskDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("reelmac-covers", isDirectory: true)
    }()

    private init() {
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 160
        try? FileManager.default.createDirectory(at: Self.diskDirectory, withIntermediateDirectories: true)
    }

    func clearAll() {
        cache.removeAllObjects()
        inflight.removeAll()
        let fm = FileManager.default
        try? fm.removeItem(at: Self.diskDirectory)
        try? fm.createDirectory(at: Self.diskDirectory, withIntermediateDirectories: true)
    }

    nonisolated private static func diskFile(for urlString: String) -> URL {
        let digest = SHA256.hash(data: Data(urlString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(digest)
    }

    nonisolated private static func trimDiskIfNeeded() {
        trimLock.lock()
        let now = Date.timeIntervalSinceReferenceDate
        if now - lastTrimAt < 60 { trimLock.unlock(); return }
        lastTrimAt = now
        trimLock.unlock()
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? fm.contentsOfDirectory(at: diskDirectory,
                                                     includingPropertiesForKeys: keys) else { return }
        struct Entry { let url: URL; let date: Date; let size: Int64 }
        var entries: [Entry] = []
        var total: Int64 = 0
        for u in urls {
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
            let size = Int64(v.fileSize ?? 0)
            total += size
            entries.append(Entry(url: u, date: v.contentModificationDate ?? .distantPast, size: size))
        }
        guard total > diskLimit else { return }
        let target = Int64(Double(diskLimit) * 0.8)
        for e in entries.sorted(by: { $0.date < $1.date }) {
            if total <= target { break }
            try? fm.removeItem(at: e.url)
            total -= e.size
        }
    }

    func cached(url: String, maxPixel: Int) -> NSImage? {
        cache.object(forKey: "\(url)#\(maxPixel)" as NSString)
    }

    func load(urlString: String, maxPixel: Int) async -> NSImage? {
        let key = "\(urlString)#\(maxPixel)"
        if let img = cache.object(forKey: key as NSString) { return img }
        if let running = inflight[key] { return await running.value?.image }
        let task = Task.detached(priority: .utility) { () -> RMImageBox? in
            guard let url = URL(string: urlString) else { return nil }
            let file = Self.diskFile(for: urlString)
            var bytes: Data?
            if !url.isFileURL,
               let cached = try? Data(contentsOf: file), !cached.isEmpty {
                try? FileManager.default.setAttributes([.modificationDate: Date()],
                                                       ofItemAtPath: file.path)
                bytes = cached
            }
            if bytes == nil {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode), !data.isEmpty else { return nil }
                bytes = data
                if !url.isFileURL {
                    try? FileManager.default.createDirectory(at: Self.diskDirectory,
                                                             withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                    Self.trimDiskIfNeeded()
                }
            }
            guard let bytes, let image = Self.downsample(data: bytes, maxPixel: maxPixel) else { return nil }
            return RMImageBox(image: image)
        }
        inflight[key] = task
        let image = await task.value?.image
        inflight[key] = nil
        if let image {
            let cost = Int(min(image.size.width * image.size.height * 4, 32 * 1024 * 1024))
            cache.setObject(image, forKey: key as NSString, cost: cost)
            StartupTrace.mark("firstImageLoaded")
        }
        return image
    }

    nonisolated private static func downsample(data: Data, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// 降采样封面视图：按目标尺寸解码并缓存，替代 AsyncImage 全尺寸解码。
struct RMThumbImage: View {
    let urlString: String?
    let title: String
    var maxPixel: Int = 480
    var cornerRadius: CGFloat = 0
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RMPlaceholderPoster(title: title)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: urlString) {
            image = nil
            guard let urlString, !urlString.isEmpty else { return }
            if let cached = RMImageLoader.shared.cached(url: urlString, maxPixel: maxPixel) {
                image = cached
                return
            }
            let loaded = await RMImageLoader.shared.load(urlString: urlString, maxPixel: maxPixel)
            if !Task.isCancelled { image = loaded }
        }
    }
}

/// 封面图 + 渐变占位，统一 10px 圆角与裁切。
struct RMCover: View {
    let urlString: String?
    let title: String
    var cornerRadius: CGFloat = 10

    var body: some View {
        RMThumbImage(urlString: urlString, title: title, maxPixel: 480, cornerRadius: cornerRadius)
    }
}

/// 首页 hero 背景：首图加载完成或 1.2s 兜底后淡入，避免先闪空底。
struct RMHeroBackdrop: View {
    let urlString: String?
    let title: String
    var maxPixel: Int = 1400
    @State private var image: NSImage?
    @State private var revealed = false

    var body: some View {
        ZStack {
            RMPlaceholderPoster(title: title)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
                    .opacity(revealed ? 1 : 0)
            }
        }
        .clipped()
        .task(id: urlString) {
            image = nil
            revealed = false
            let fallback = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if !Task.isCancelled, !revealed {
                    withAnimation(.easeOut(duration: 0.2)) { revealed = true }
                }
            }
            defer { fallback.cancel() }
            guard let urlString, !urlString.isEmpty else { return }
            if let cached = RMImageLoader.shared.cached(url: urlString, maxPixel: maxPixel) {
                image = cached
                revealed = true
                StartupTrace.mark("heroImageLoaded")
                return
            }
            let loaded = await RMImageLoader.shared.load(urlString: urlString, maxPixel: maxPixel)
            if Task.isCancelled { return }
            if let loaded {
                image = loaded
                StartupTrace.mark("heroImageLoaded")
            }
            withAnimation(.easeOut(duration: 0.25)) { revealed = true }
        }
    }
}

/// 首屏骨架占位组件：网络未返回时先撑出完整布局，不出现空白/转圈。
struct RMPosterSkeleton: View {
    var width: CGFloat = 168
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.rmSurface2)
                .frame(width: width, height: width * 4 / 3)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.rmSurface2)
                .frame(width: width * 0.78, height: 11)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.rmSurface2.opacity(0.65))
                .frame(width: width * 0.5, height: 9)
        }
    }
}

struct RMCardRowSkeleton: View {
    var count: Int = 5
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(0..<count, id: \.self) { _ in
                    RMPosterSkeleton()
                }
            }
            .padding(.horizontal, 2).padding(.vertical, 2)
        }
    }
}

struct RMHeroSkeleton: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.rmSurface)
            .frame(height: 318)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.rmSurface2).frame(width: 86, height: 16)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.rmSurface2).frame(width: 360, height: 34)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.rmSurface2.opacity(0.8)).frame(width: 260, height: 12)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.rmSurface2.opacity(0.7)).frame(width: 400, height: 12)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.rmSurface2.opacity(0.7)).frame(width: 300, height: 12)
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.rmSurface2).frame(width: 84, height: 32)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.rmSurface2).frame(width: 64, height: 32)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 40)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// 通用分段选择器（预约页 / 设置页）
struct RMSegmentedControl: View {
    let labels: [String]
    @Binding var index: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                Button { index = i } label: {
                    Text(label)
                        .font(.system(size: 11, weight: i == index ? .semibold : .regular))
                        .foregroundStyle(i == index ? Color.rmText : Color.rmSecondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(i == index ? Color.rmSurface : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .shadow(color: i == index ? Color.black.opacity(0.10) : .clear, radius: 2, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// 主按钮 / 次按钮 / 胶囊风格，供各页统一使用。
struct RMPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Color.rmAccent.opacity(configuration.isPressed ? 0.8 : 1),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct RMGhostButtonStyle: ButtonStyle {
    var onDark: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(onDark ? .white : Color.rmText)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(onDark ? Color.white.opacity(configuration.isPressed ? 0.2 : 0.1) : Color.rmSurface,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(onDark ? Color.white.opacity(0.3) : Color.rmBorder, lineWidth: 1))
    }
}

struct RMPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}
