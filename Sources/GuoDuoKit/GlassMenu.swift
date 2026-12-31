import SwiftUI

/// 右侧「液态玻璃」竖长条胶囊菜单（对齐原版 GlassMenu.java）：
/// 图标在上、一行小字在下（有当前值显示值），5 秒无操作自动收起，子面板打开期间不收起。
public struct GlassMenu: View {
    public static let autoHideSeconds: TimeInterval = 5

    static func isNarrow(width: CGFloat) -> Bool { width < 480 }

    public struct Configuration {
        public var speed: Float = 1.0
        public var speedLocked: Bool = false
        public var qualityLabel: String = "720P"
        public var danmakuEnabled: Bool = true
        public var favorite: Bool = false
        public var autoplayNext: Bool = true
        public var ambientLevel: Int = 2
        public var clockMode: Int = 1
        public var episodes: [DetailEpisode] = []
        public var currentEpisodeIndex: Int = 0
        public var gears: [Gear] = []
        public var currentGear: Gear?
        public var danmakuSettings = DanmakuSettings()
        public var comments: [CommentItem] = []
        public var commentTotal: Int = 0
        public var isLoggedIn: Bool = false
        public var isOtherSource: Bool = false
        public var skipIntroSeconds: Double = 0
        public var skipOutroSeconds: Double = 0
        public var videoFitMode: Int = 0
        public var videoRotation: Int = 0
        public var mergeEpisodes: Bool = false
        public var lightsOff: Bool = false

        public init() {}
    }

    public enum Sheet: String, Identifiable {
        case episodes, speed, quality, danmaku, comments, skip, more
        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .episodes: return "选集"
            case .speed: return "播放倍速"
            case .quality: return "画质"
            case .danmaku: return "弹幕设置"
            case .comments: return "评论"
            case .skip: return "跳过片头片尾"
            case .more: return "更多"
            }
        }
    }

    @Binding public var isShowing: Bool
    @Binding public var config: Configuration
    @State private var sheet: Sheet?
    @State private var commentDraft = ""
    @State private var danmakuDraft = ""
    @State private var showDanmakuEmoji = false
    @State private var lastPoke = Date()

    public var onSelectEpisode: ((Int) -> Void)?
    public var onSelectSpeed: ((Float) -> Void)?
    public var onSpeedLock: ((Bool) -> Void)?
    public var onSelectGear: ((Gear) -> Void)?
    public var onDanmakuSettings: ((DanmakuSettings) -> Void)?
    public var onToggleFavorite: (() -> Void)?
    public var onToggleAutoplay: ((Bool) -> Void)?
    public var onAmbientLevel: ((Int) -> Void)?
    public var onClockMode: ((Int) -> Void)?
    public var onSendComment: ((String) -> Void)?
    public var onSendDanmaku: ((String) -> Void)?
    public var onShowRemoteQR: (() -> Void)?
    public var onShowDetail: (() -> Void)?
    public var onSkipSettings: ((Double, Double) -> Void)?
    public var onVideoFitMode: ((Int) -> Void)?
    public var onVideoRotation: ((Int) -> Void)?
    public var onToggleMergeEpisodes: ((Bool) -> Void)?
    public var onToggleLightsOff: ((Bool) -> Void)?

    public init(isShowing: Binding<Bool>, config: Binding<Configuration>) {
        self._isShowing = isShowing
        self._config = config
    }

    // MARK: - 链式回调配置

    public func onSelectEpisode(_ action: @escaping (Int) -> Void) -> GlassMenu {
        var v = self; v.onSelectEpisode = action; return v
    }
    public func onSelectSpeed(_ action: @escaping (Float) -> Void) -> GlassMenu {
        var v = self; v.onSelectSpeed = action; return v
    }
    public func onSpeedLock(_ action: @escaping (Bool) -> Void) -> GlassMenu {
        var v = self; v.onSpeedLock = action; return v
    }
    public func onSelectGear(_ action: @escaping (Gear) -> Void) -> GlassMenu {
        var v = self; v.onSelectGear = action; return v
    }
    public func onDanmakuSettings(_ action: @escaping (DanmakuSettings) -> Void) -> GlassMenu {
        var v = self; v.onDanmakuSettings = action; return v
    }
    public func onToggleFavorite(_ action: @escaping () -> Void) -> GlassMenu {
        var v = self; v.onToggleFavorite = action; return v
    }
    public func onToggleAutoplay(_ action: @escaping (Bool) -> Void) -> GlassMenu {
        var v = self; v.onToggleAutoplay = action; return v
    }
    public func onAmbientLevel(_ action: @escaping (Int) -> Void) -> GlassMenu {
        var v = self; v.onAmbientLevel = action; return v
    }
    public func onClockMode(_ action: @escaping (Int) -> Void) -> GlassMenu {
        var v = self; v.onClockMode = action; return v
    }
    public func onSendComment(_ action: @escaping (String) -> Void) -> GlassMenu {
        var v = self; v.onSendComment = action; return v
    }
    public func onSendDanmaku(_ action: @escaping (String) -> Void) -> GlassMenu {
        var v = self; v.onSendDanmaku = action; return v
    }
    public func onShowRemoteQR(_ action: @escaping () -> Void) -> GlassMenu {
        var v = self; v.onShowRemoteQR = action; return v
    }
    public func onShowDetail(_ action: @escaping () -> Void) -> GlassMenu {
        var v = self; v.onShowDetail = action; return v
    }
    public func onSkipSettings(_ action: @escaping (Double, Double) -> Void) -> GlassMenu {
        var v = self; v.onSkipSettings = action; return v
    }
    public func onVideoFitMode(_ action: @escaping (Int) -> Void) -> GlassMenu {
        var v = self; v.onVideoFitMode = action; return v
    }
    public func onVideoRotation(_ action: @escaping (Int) -> Void) -> GlassMenu {
        var v = self; v.onVideoRotation = action; return v
    }
    public func onToggleLightsOff(_ action: @escaping (Bool) -> Void) -> GlassMenu {
        var v = self; v.onToggleLightsOff = action; return v
    }
    public func onToggleMergeEpisodes(_ action: @escaping (Bool) -> Void) -> GlassMenu {
        var v = self; v.onToggleMergeEpisodes = action; return v
    }

    private var items: [(icon: String, label: String, sheet: Sheet?)] {
        let speedText = String(format: "%g", config.speed) + "x" + (config.speedLocked ? " 锁" : "")
        let qualityText = (config.currentGear?.definition ?? "").isEmpty
            ? config.qualityLabel : config.currentGear!.definition.uppercased()
        let qualityIcon = qualityText.uppercased().contains("4K") ? "4k.tv" : "tv"
        return [
            ("list.bullet.rectangle", "选集", .episodes),
            ("play.circle", speedText, .speed),
            (qualityIcon, qualityText, .quality),
            ("bubble.left.and.bubble.right", config.danmakuEnabled ? "弹幕" : "弹幕关", .danmaku),
            (config.favorite ? "heart.fill" : "heart", config.favorite ? "已追" : "收藏", nil),
            ("ellipsis", "更多", .more),
        ]
    }

    public var body: some View {
        GeometryReader { geo in
            let narrow = Self.isNarrow(width: geo.size.width)
            ZStack(alignment: .trailing) {
                if isShowing, !(narrow && sheet != nil) {
                    capsule(narrow: narrow)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                if let sheet, isShowing {
                    sheetPanel(sheet, narrow: narrow, availableWidth: geo.size.width)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
        }
        .environment(\.colorScheme, .dark)
        .task(id: isShowing) {
            guard isShowing else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled || !isShowing { return }
                if sheet == nil, Date().timeIntervalSince(lastPoke) >= Self.autoHideSeconds {
                    isShowing = false
                    return
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("com.guoduo.close.glass.panel"))) { _ in
            withAnimation(.easeOut(duration: 0.16)) { isShowing = false; sheet = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("com.guoduo.open.glass.panel"))) { note in
            guard let raw = note.userInfo?["panel"] as? String,
                  let target = Sheet(rawValue: raw) else { return }
            poke()
            if isShowing && sheet == target {
                // 遥控器「菜单」再次按下：收起当前面板并关闭菜单
                withAnimation(.easeOut(duration: 0.16)) { isShowing = false; sheet = nil }
            } else {
                withAnimation { isShowing = true; sheet = target }
            }
        }
        .onChange(of: isShowing) { showing in
            if showing { lastPoke = Date() }
            else { sheet = nil }
        }
    }

    private func poke() { lastPoke = Date() }

    private func isHighlighted(_ target: Sheet?) -> Bool {
        guard let target, let current = sheet else { return false }
        return target == current
    }

    private func capsuleItem(icon: String, label: String, highlighted: Bool,
                             narrow: Bool = false) -> some View {
        VStack(spacing: narrow ? 2 : 4) {
            Image(systemName: icon)
                .font(.system(size: narrow ? 17 : 20, weight: .medium))
            Text(L10n.t(label))
                .font(.system(size: narrow ? 9 : 10, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(width: narrow ? 54 : 68, height: narrow ? 48 : 58)
        .foregroundStyle(.white)
        .background(highlighted ? Color.white.opacity(0.22) : Color.clear,
                    in: RoundedRectangle(cornerRadius: narrow ? 16 : 22))
    }

    private func capsule(narrow: Bool) -> some View {
        VStack(spacing: narrow ? 2 : 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Button {
                    poke()
                    if let target = item.sheet {
                        withAnimation(.easeOut(duration: 0.16)) {
                            sheet = (sheet == target) ? nil : target
                        }
                    } else {
                        onToggleFavorite?()
                    }
                } label: {
                    capsuleItem(icon: item.icon, label: item.label,
                                highlighted: isHighlighted(item.sheet), narrow: narrow)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(narrow ? 4 : 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 4)
        .padding(.trailing, narrow ? 8 : 18)
        .help("菜单 5 秒后自动收起")
    }

    @ViewBuilder
    private func sheetPanel(_ target: Sheet, narrow: Bool, availableWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.t(target.title)).font(.headline).foregroundStyle(.white)
                Spacer()
                Button { withAnimation(.easeOut(duration: 0.16)) { sheet = nil; poke() } } label: {
                    Image(systemName: "xmark").font(.caption).foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
            switch target {
            case .episodes: episodesPanel
            case .speed: speedPanel
            case .quality: qualityPanel
            case .danmaku: danmakuPanel
            case .comments: commentsPanel
            case .skip: skipPanel
            case .more: morePanel
            }
        }
        .padding(narrow ? 12 : 16)
        .frame(width: narrow ? max(240, availableWidth - 24) : 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.2), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        .padding(.trailing, narrow ? 12 : 104)
    }

    private var episodesPanel: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 8)], spacing: 8) {
                ForEach(Array(config.episodes.enumerated()), id: \.element.id) { idx, ep in
                    Button {
                        onSelectEpisode?(idx)
                        withAnimation { sheet = nil }
                    } label: {
                        Text("\(ep.index)")
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(config.currentEpisodeIndex == idx ? .white : .primary)
                            .background(config.currentEpisodeIndex == idx
                                        ? Color.accentColor
                                        : Color.secondary.opacity(0.16),
                                        in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxHeight: 320)
    }

    private var speedPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            let speeds: [Float] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                ForEach(speeds, id: \.self) { r in
                    Button {
                        onSelectSpeed?(r)
                        poke()
                    } label: {
                        Text("\(String(format: "%g", r))x")
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(abs(config.speed - r) < 0.001
                                        ? Color.accentColor.opacity(0.75)
                                        : Color.secondary.opacity(0.15),
                                        in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(abs(config.speed - r) < 0.001 ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Text("微调").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(
                    get: { Double(config.speed) },
                    set: { v in
                        let r = Float((v * 20).rounded() / 20) // 0.05 步进
                        onSelectSpeed?(r)
                        poke()
                    }
                ), in: 0.25...2.0)
                Text(String(format: "%.2fx", config.speed)).font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
            }
            Toggle("换集保持倍速", isOn: Binding(
                get: { config.speedLocked },
                set: { onSpeedLock?($0); poke() }
            ))
            .font(.subheadline)
        }
    }

    private var qualityPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            let unique = Dictionary(grouping: config.gears, by: { $0.shortSide })
                .compactMap { $0.value.first }
                .sorted { $0.shortSide > $1.shortSide }
            ForEach(unique, id: \.id) { g in
                Button {
                    onSelectGear?(g)
                    withAnimation { sheet = nil }
                } label: {
                    HStack {
                        Text(g.label)
                        Spacer()
                        if g.isProprietary { Text("不支持").font(.caption2).foregroundStyle(.secondary) }
                        if config.currentGear?.id == g.id {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 8)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(g.isProprietary)
            }
            if unique.isEmpty { Text("暂无可用清晰度").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var danmakuPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            var s = config.danmakuSettings
            Toggle("显示弹幕", isOn: Binding(
                get: { s.enabled },
                set: { s.enabled = $0; onDanmakuSettings?(s); poke() }
            ))
            HStack(spacing: 8) {
                Button("😀") { showDanmakuEmoji.toggle() }
                    .buttonStyle(.plain)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                    .disabled(!config.isLoggedIn || config.isOtherSource)
                    .help("插入弹幕表情")
                    .popover(isPresented: $showDanmakuEmoji) {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 32), spacing: 4)], spacing: 4) {
                                ForEach(CommentEmoji.items) { item in
                                    Button(item.emoji) {
                                        danmakuDraft += "[\(item.id)]"
                                        showDanmakuEmoji = false
                                    }
                                    .buttonStyle(.plain)
                                    .frame(width: 32, height: 32)
                                    .help(item.id)
                                }
                            }
                            .padding(8)
                        }
                        .frame(width: 270, height: 220)
                    }
                TextField(config.isOtherSource ? "当前片源暂不支持弹幕" : (config.isLoggedIn ? "发一条弹幕…" : "登录后可发送弹幕…"), text: $danmakuDraft)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!config.isLoggedIn || config.isOtherSource)
                Button("发送") {
                    let txt = danmakuDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !txt.isEmpty else { return }
                    onSendDanmaku?(txt)
                    danmakuDraft = ""
                    poke()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!config.isLoggedIn || config.isOtherSource || danmakuDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            stepperRow("速度", labels: DanmakuSettings.speedLabels, index: Binding(
                get: { s.speedIndex }, set: { s.speedIndex = $0; onDanmakuSettings?(s); poke() }
            ))
            stepperRow("字号", labels: DanmakuSettings.sizeLabels, index: Binding(
                get: { s.sizeIndex }, set: { s.sizeIndex = $0; onDanmakuSettings?(s); poke() }
            ))
            stepperRow("透明度", labels: DanmakuSettings.alphaLabels, index: Binding(
                get: { s.alphaIndex }, set: { s.alphaIndex = $0; onDanmakuSettings?(s); poke() }
            ))
            stepperRow("行数", labels: DanmakuSettings.lineLabels, index: Binding(
                get: { s.lineIndex }, set: { s.lineIndex = $0; onDanmakuSettings?(s); poke() }
            ))
            stepperRow("位置", labels: DanmakuSettings.placeLabels, index: Binding(
                get: { s.placeIndex }, set: { s.placeIndex = $0; onDanmakuSettings?(s); poke() }
            ))
        }
        .font(.subheadline)
    }

    private func stepperRow(_ title: String, labels: [String], index: Binding<Int>) -> some View {
        HStack {
            Text(L10n.t(title)).frame(width: 56, alignment: .leading)
            Spacer()
            Button { index.wrappedValue = max(0, index.wrappedValue - 1) } label: {
                Image(systemName: "minus.circle")
            }.buttonStyle(.plain)
            Text(L10n.t(labels[min(max(0, index.wrappedValue), labels.count - 1)]))
                .frame(minWidth: 56)
            Button { index.wrappedValue = min(labels.count - 1, index.wrappedValue + 1) } label: {
                Image(systemName: "plus.circle")
            }.buttonStyle(.plain)
        }
    }

    private var commentsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(config.comments) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.user ?? "观众").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(c.text ?? "").font(.subheadline)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if config.comments.isEmpty {
                        Text("暂无评论").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxHeight: 240)
            HStack(spacing: 8) {
                TextField(config.isOtherSource ? "当前片源暂不支持评论" : (config.isLoggedIn ? "发一条评论…" : "登录后可发送评论…"), text: $commentDraft)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!config.isLoggedIn || config.isOtherSource)
                Button("发送") {
                    guard !commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    onSendComment?(commentDraft)
                    commentDraft = ""
                    poke()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!config.isLoggedIn || config.isOtherSource || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeOut(duration: 0.16)) { sheet = .comments } } label: {
                HStack {
                    Label("评论", systemImage: "bubble.left.and.bubble.right")
                    Spacer()
                    if !config.comments.isEmpty {
                        Text("\(config.comments.count)").foregroundStyle(.secondary)
                    }
                }
            }.buttonStyle(.plain)
            Divider()
            Toggle("自动连播下一集", isOn: Binding(
                get: { config.autoplayNext },
                set: { onToggleAutoplay?($0); poke() }
            ))
            Toggle("多集合一（连续时间轴）", isOn: Binding(
                get: { config.mergeEpisodes },
                set: { onToggleMergeEpisodes?($0); poke() }
            ))
            Toggle("关灯模式", isOn: Binding(
                get: { config.lightsOff },
                set: { onToggleLightsOff?($0); config.lightsOff = $0; poke() }
            ))
            Picker("环境光强度", selection: Binding(
                get: { config.ambientLevel },
                set: { onAmbientLevel?($0); poke() }
            )) {
                Text("关闭").tag(0); Text("弱").tag(1); Text("中").tag(2); Text("强").tag(3)
            }
            Picker("显示时间", selection: Binding(
                get: { config.clockMode },
                set: { onClockMode?($0); poke() }
            )) {
                ForEach(Array(WatchCare.clockModeLabels.enumerated()), id: \.offset) { idx, label in
                    Text(L10n.t(label)).tag(idx)
                }
            }
            Picker("画面适配", selection: Binding(
                get: { config.videoFitMode },
                set: { onVideoFitMode?($0); config.videoFitMode = $0; poke() }
            )) {
                Text("适应窗口").tag(0)
                Text("铺满裁切").tag(1)
                Text("虚化氛围").tag(2)
            }
            Picker("画面旋转", selection: Binding(
                get: { config.videoRotation },
                set: { onVideoRotation?($0); config.videoRotation = $0; poke() }
            )) {
                Text("0°").tag(0); Text("90°").tag(1); Text("180°").tag(2); Text("270°").tag(3)
            }
            Button {
                withAnimation(.easeOut(duration: 0.16)) { sheet = .skip }
            } label: {
                HStack {
                    Label("跳过片头片尾", systemImage: "forward.end")
                    Spacer()
                    Text("片头 \(Int(config.skipIntroSeconds))s · 片尾 \(Int(config.skipOutroSeconds))s")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.buttonStyle(.plain)
            Divider()
            Button {
                onShowRemoteQR?()
                withAnimation { sheet = nil; isShowing = false }
            } label: {
                Label("手机遥控", systemImage: "qrcode")
            }.buttonStyle(.plain)
            Button {
                onShowDetail?()
                withAnimation { sheet = nil; isShowing = false }
            } label: {
                Label("查看剧集详情", systemImage: "info.circle")
            }.buttonStyle(.plain)
        }
        .font(.subheadline)
    }

    private var skipPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("按当前剧集记忆，切换剧集自动复用。")
                .font(.caption).foregroundStyle(.secondary)
            skipStepperRow("片头", value: config.skipIntroSeconds) { next in
                config.skipIntroSeconds = next
                onSkipSettings?(next, config.skipOutroSeconds)
            }
            skipStepperRow("片尾", value: config.skipOutroSeconds) { next in
                config.skipOutroSeconds = next
                onSkipSettings?(config.skipIntroSeconds, next)
            }
            HStack {
                Spacer()
                Button("重置为 0") {
                    config.skipIntroSeconds = 0
                    config.skipOutroSeconds = 0
                    onSkipSettings?(0, 0)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
    }

    private func skipStepperRow(_ title: String, value: Double, onChange: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(L10n.t(title)).frame(width: 40, alignment: .leading)
            Spacer()
            Button { onChange(max(0, value - 5)); poke() } label: {
                Image(systemName: "minus.circle")
            }.buttonStyle(.plain)
            Text("\(Int(value)) 秒").frame(minWidth: 64).monospacedDigit()
            Button { onChange(min(180, value + 5)); poke() } label: {
                Image(systemName: "plus.circle")
            }.buttonStyle(.plain)
        }
    }
}
