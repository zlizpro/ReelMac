import AppKit
import Foundation
import GuoDuoKit

extension AppState {
    // MARK: - 多集合一（连续时间轴）

    public var mergedTotalDuration: Double { mergedPlan?.totalDuration ?? 0 }

    public var mergedCurrentTime: Double {
        guard prefs.mergeEpisodes, let plan = mergedPlan else { return engine.currentTime }
        let idx = engine.meta.episodeIndex
        guard idx >= 0, idx < plan.offsets.count else { return engine.currentTime }
        return plan.offsets[idx] + engine.currentTime
    }

    public var mergedEpisodeCount: Int { mergedPlan?.episodeNumbers.count ?? 0 }

    public func setMergeEpisodes(_ on: Bool) {
        updatePrefs { $0.mergeEpisodes = on }
        if on {
            rebuildMergedPlan()
            if let plan = mergedPlan, plan.totalDuration > 0 {
                showNotice("已开启多集合一：共 \(plan.episodeNumbers.count) 集，进度条可跨集拖动", seconds: 2.6)
            } else {
                showNotice("本剧缺少分集时长，暂时无法合并时间轴", seconds: 2.6)
            }
        } else {
            mergedPlan = nil
            showNotice("已关闭多集合一")
        }
        syncMenuConfig()
    }

    func rebuildMergedPlan() {
        guard prefs.mergeEpisodes, let d = playbackDetail ?? detail, !d.episodes.isEmpty else {
            if mergedPlan != nil { mergedPlan = nil }
            return
        }
        var offsets: [Double] = []
        var durations: [Double] = []
        var total = 0.0
        for ep in d.episodes {
            var dur = Double(ep.duration ?? 0)
            if dur <= 0 { dur = mergedKnownDurations[ep.vid] ?? 0 }
            if dur < 0 { dur = 0 }
            offsets.append(total)
            durations.append(dur)
            total += dur
        }
        let plan = MergedPlaylistPlan(
            seriesId: d.id,
            episodeVids: d.episodes.map(\.vid),
            episodeNumbers: d.episodes.map(\.index),
            offsets: offsets, durations: durations, totalDuration: total
        )
        if mergedPlan != plan { mergedPlan = plan }
    }

     func noteMergedDuration(_ dur: Double) {
        guard prefs.mergeEpisodes, dur > 0 else { return }
        let idx = engine.meta.episodeIndex
        guard let d = playbackDetail ?? detail, idx >= 0, idx < d.episodes.count else { return }
        let vid = d.episodes[idx].vid
        if let old = mergedKnownDurations[vid], abs(old - dur) < 0.05 { return }
        if let old = mergedKnownDurations[vid], abs(old - dur) >= 0.05 {
            mergedKnownDurations[vid] = dur
            rebuildMergedPlan()
            return
        }
        mergedKnownDurations[vid] = dur
        if let existing = mergedPlan, existing.seriesId == d.id {
            // 只有详情里缺少时长时才需要重建
            let idxInPlan = idx < existing.durations.count ? idx : 0
            if idx < d.episodes.count, (d.episodes[idx].duration ?? 0) <= 0, existing.durations[idxInPlan] != dur {
                rebuildMergedPlan()
            }
        }
    }

    public func seekMerged(to global: Double) {
        guard prefs.mergeEpisodes, let plan = mergedPlan, let d = playbackDetail ?? detail,
              plan.seriesId == d.id, plan.totalDuration > 0 else {
            engine.seek(to: global)
            return
        }
        let target = max(0, min(global, plan.totalDuration))
        var targetIdx = 0
        for i in 0..<plan.offsets.count {
            let start = plan.offsets[i]
            let end = i + 1 < plan.offsets.count ? plan.offsets[i + 1] : plan.totalDuration
            if target >= start && target < max(end, start + 0.05) {
                targetIdx = i
                break
            }
            if i == plan.offsets.count - 1 { targetIdx = i }
        }
        let local = max(0, target - plan.offsets[targetIdx])
        if targetIdx == engine.meta.episodeIndex {
            engine.seek(to: local)
        } else {
            playEpisode(targetIdx, startAtMs: Int64(local * 1000), usePlaybackContext: true)
        }
    }
}
