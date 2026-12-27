import GuoDuoKit
import SwiftUI

/// Step 3 可视化验证壳：跑通「取详情 → 取流 → AVPlayer 播放 → 弹幕/环境光」。
@main
struct GuoDuoPlayerDemoApp: App {
    @StateObject private var model = DemoModel()

    var body: some Scene {
        WindowGroup("GuoDuoMac · 播放验证") {
            DemoRootView(model: model)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 620, height: 820)
    }
}

private struct DemoRootView: View {
    @ObservedObject var model: DemoModel

    var body: some View {
        Group {
            if let err = model.error {
                VStack(spacing: 12) {
                    Text("加载失败").font(.title2)
                    Text(err).font(.caption).foregroundStyle(.secondary)
                    Button("重试") { model.reload() }
                }
                .padding(40)
            } else if let detail = model.detail {
                PlayerView(
                    engine: model.engine,
                    title: "\(detail.title) · 第 \(model.episodeIndex) 集",
                    coverURL: detail.cover,
                    danmakuItems: model.danmaku,
                    gears: model.gears,
                    ambientLevel: 2,
                    onSelectGear: { model.selectGear($0) },
                    onPrev: { model.switchEpisode(-1) },
                    onNext: { model.switchEpisode(1) }
                )
            } else {
                ProgressView("正在连接核心…").padding(40)
            }
        }
        .frame(minWidth: 560, minHeight: 720)
        .task { model.reload() }
    }
}

@MainActor
final class DemoModel: ObservableObject {
    @Published var detail: Detail?
    @Published var gears: [Gear] = []
    @Published var danmaku: [DanmakuItem] = []
    @Published var episodeIndex = 1
    @Published var error: String?
    let engine = PlaybackEngine()

    private var catalog: CatalogService?
    private var media: MediaService?

    init() {
        engine.onEpisodeEnd = { [weak self] in self?.switchEpisode(1) }
    }

    func reload() {
        error = nil
        do {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let dataDir = support.appendingPathComponent("GuoDuoMac", isDirectory: true).path
            try FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
            let catalog = try CatalogService(dataDir: dataDir)
            self.catalog = catalog
            self.media = MediaService(catalog: catalog)
            try loadEpisode(1)
        } catch {
            self.error = "\(error)"
        }
    }

    func selectGear(_ gear: Gear) {
        UserDefaults.standard.set(gear.definition, forKey: "preferDefinition")
    }

    func switchEpisode(_ delta: Int) {
        guard let detail, let media else { return }
        let target = max(1, min(detail.episodes.count, episodeIndex + delta))
        episodeIndex = target
        try? loadEpisode(target)
    }

    private func loadEpisode(_ index: Int) throws {
        guard let catalog, let media else { return }
        let detail = try catalog.detail(id: self.detail?.id ?? "7722558818290256921")
        self.detail = detail
        let ep = detail.episodes[max(0, min(detail.episodes.count - 1, index - 1))]
        let gears = try media.gears(for: ep.vid)
        self.gears = gears
        engine.fallbackGearProvider = { side in
            media.pickGear(gears, maxShortSide: media.nextLowerQuality(currentShortSide: side))
        }
        let prefer = UserDefaults.standard.string(forKey: "preferDefinition")
        guard let gear = media.pickGear(gears, prefer: prefer) else { return }
        engine.load(gear: gear, startAt: 0, autoPlay: true)
        self.danmaku = (try? catalog.danmaku(id: detail.id, vid: ep.vid, durationSec: ep.duration ?? 0).items) ?? []
    }
}
