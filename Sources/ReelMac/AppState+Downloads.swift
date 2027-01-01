import AppKit
import AVFoundation
import Combine
import Foundation
import GuoDuoKit
import MediaPlayer

extension AppState {
    // MARK: - 离线下载（Phase 3）

    public func refreshDownloads() { downloads.refresh() }
    public func addDownload(detail: Detail, episodes: [DetailEpisode]) {
        downloads.addDownload(detail: detail, episodes: episodes, quality: prefs.quality)
    }
    public func downloadAction(id: String, action: String) { downloads.action(id: id, action: action) }
    public func deleteDownload(id: String) { downloads.delete(id: id) }
    public func deleteCompletedDownloads() { downloads.deleteCompleted(removeFile: true) }
    public func mergeDownloadSeries(seriesId: String, seriesTitle: String) {
        downloads.mergeSeries(seriesId: seriesId, seriesTitle: seriesTitle)
    }
    public func exportDownloadSidecars(seriesId: String, seriesTitle: String) {
        downloads.exportSeriesSidecars(seriesId: seriesId, seriesTitle: seriesTitle)
    }
    public func auditDownloadSeries(seriesId: String, seriesTitle: String) {
        downloads.auditSeries(seriesId: seriesId, seriesTitle: seriesTitle)
    }
    public func relinkDownloadSeries(seriesId: String, seriesTitle: String) {
        downloads.relinkSeries(seriesId: seriesId, seriesTitle: seriesTitle)
    }
    public func auditAllDownloads() { downloads.auditAllSeries() }
    public func openDownloadFolder(id: String) { downloads.openFolder(id: id) }
    public func updateDownloadSettings(_ next: DownloadSettings) { downloads.updateSettings(next) }
    public func mutateDownloadSettings(_ mutate: (inout DownloadSettings) -> Void) {
        downloads.mutateSettings(mutate)
    }
}
