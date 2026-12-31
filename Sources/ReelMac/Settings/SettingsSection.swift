import Foundation
import GuoDuoKit

// MARK: - 设置分区定义


enum SettingsSection: String, CaseIterable, Identifiable {
    case playback, appearance, care, remote, downloads, sources, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .playback: return "播放"
        case .appearance: return "外观与弹幕"
        case .care: return "关怀与定时"
        case .remote: return "遥控与投屏"
        case .downloads: return "下载"
        case .sources: return "片源与更新"
        case .about: return "关于与高级"
        }
    }

    var subtitle: String {
        switch self {
        case .playback: return "画质、连播与播放器行为"
        case .appearance: return "主题、环境光与弹幕样式"
        case .care: return "久看提醒、定时停止与休息时段"
        case .remote: return "手机遥控、DLNA 投屏接收与连接"
        case .downloads: return "保存位置与下载任务规则"
        case .sources: return "片源策略、软件更新与内核更新"
        case .about: return "版本信息、诊断与高级维护"
        }
    }

    var icon: String {
        switch self {
        case .playback: return "play.circle"
        case .appearance: return "paintpalette"
        case .care: return "heart"
        case .remote: return "antenna.radiowaves.left.and.right"
        case .downloads: return "arrow.down.circle"
        case .sources: return "shippingbox"
        case .about: return "gearshape"
        }
    }

    var keywords: String {
        switch self {
        case .playback: return "播放 清晰度 画质 倍速 连播 循环 无缝 快捷键 首页预览"
        case .appearance: return "主题 外观 环境光 弹幕 行数 不透明度 速度 字号"
        case .care: return "关怀 久看提醒 整点报时 定时停止 休息 夜间"
        case .remote: return "遥控 手机 投屏 DLNA 局域网 端口 密码 二维码 设备名称 配对"
        case .downloads: return "下载 保存 目录 磁盘 空间 画质 并发 限速 重试 提醒"
        case .sources: return "片源 来源 西饭 河马 策略 软件更新 内核 核心 热更"
        case .about: return "关于 版本 诊断 快捷键 重置 高级 维护"
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return L10n.t(title).localizedCaseInsensitiveContains(q)
            || L10n.t(subtitle).localizedCaseInsensitiveContains(q)
            || keywords.localizedCaseInsensitiveContains(q)
    }
}
