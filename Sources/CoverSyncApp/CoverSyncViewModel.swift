import AppKit
import CoverSyncCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers
@preconcurrency import UserNotifications

enum TrackFilter: String, CaseIterable, Identifiable {
    case all = "全部曲目"
    case matched = "已匹配"
    case needsReview = "待确认"
    case applied = "已应用"
    case failed = "失败"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .all: return "music.note.list"
        case .matched: return "checkmark.seal.fill"
        case .needsReview: return "questionmark.circle.fill"
        case .applied: return "arrow.down.doc.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
}

enum BatchMode: Equatable {
    case idle
    case scanning
    case matching
    case applying
}

@MainActor
@Observable
final class CoverSyncViewModel {
    var selectedFolderURL: URL?
    var tracks: [AudioTrack] = []
    var selectedTrackID: UUID?
    var filter: TrackFilter = .all
    var searchText: String = ""

    var batchMode: BatchMode = .idle
    var isPaused: Bool = false
    var completedCount: Int = 0
    var totalCount: Int = 0
    var statusBanner: String?
    var showSettings: Bool = false

    var config: AppConfiguration {
        didSet { saveConfig() }
    }

    private let scanner = FileScanner()
    private let processor = BatchProcessor()
    private var activeTask: Task<Void, Never>?

    private static let configDefaultsKey = "CoverSync.AppConfiguration.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(AppConfiguration.self, from: data) {
            self.config = decoded
        } else {
            self.config = AppConfiguration()
        }
    }

    // MARK: - Computed Properties

    var filteredTracks: [AudioTrack] {
        tracks.filter { track in
            let matchesFilter: Bool
            switch filter {
            case .all: matchesFilter = true
            case .matched: matchesFilter = track.status == .matched
            case .needsReview: matchesFilter = track.status == .needsReview
            case .applied: matchesFilter = track.status == .applied
            case .failed:
                if case .failed = track.status { matchesFilter = true } else { matchesFilter = false }
            }

            guard matchesFilter else { return false }
            guard !searchText.isEmpty else { return true }
            let q = searchText.lowercased()
            return track.fileName.lowercased().contains(q)
                || track.displayTitle.lowercased().contains(q)
                || track.displayArtist.lowercased().contains(q)
                || track.displayAlbum.lowercased().contains(q)
        }
    }

    var selectedTrack: AudioTrack? {
        guard let id = selectedTrackID else { return nil }
        return tracks.first { $0.id == id }
    }

    var progress: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    var matchedReadyCount: Int {
        tracks.filter { $0.status == .matched || $0.status == .needsReview }.count
    }

    func count(for filter: TrackFilter) -> Int {
        switch filter {
        case .all: return tracks.count
        case .matched: return tracks.filter { $0.status == .matched }.count
        case .needsReview: return tracks.filter { $0.status == .needsReview }.count
        case .applied: return tracks.filter { $0.status == .applied }.count
        case .failed:
            return tracks.filter {
                if case .failed = $0.status { return true }
                return false
            }.count
        }
    }

    // MARK: - Folder & File Selection / Scanning

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择 MP3 文件或音乐文件夹"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.mp3, .folder]

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let urls = panel.urls
            let isSingleFolder = urls.count == 1 && isDirectory(urls[0])
            importURLs(urls, replaceExisting: isSingleFolder)
        }
    }

    func scanFolder(_ url: URL) {
        importURLs([url], replaceExisting: true)
    }

    /// Imports dropped or selected MP3 files and/or folders.
    /// When `replaceExisting` is false, newly scanned tracks are merged without duplicates.
    func importURLs(_ urls: [URL], replaceExisting: Bool) {
        guard !urls.isEmpty else { return }
        cancelCurrentBatch()

        if replaceExisting {
            selectedFolderURL = isDirectory(urls[0]) ? urls[0] : urls[0].deletingLastPathComponent()
            tracks = []
            selectedTrackID = nil
        } else if selectedFolderURL == nil, let first = urls.first {
            selectedFolderURL = isDirectory(first) ? first : first.deletingLastPathComponent()
        }

        batchMode = .scanning
        completedCount = 0
        totalCount = 0
        statusBanner = "正在扫描导入的音频文件..."

        activeTask = Task {
            let scanned = await scanner.scanURLs(urls) { [weak self] count, _ in
                Task { @MainActor in
                    self?.completedCount = count
                }
            }
            guard !Task.isCancelled else { return }

            if replaceExisting {
                self.tracks = scanned
                self.selectedTrackID = scanned.first?.id
                self.statusBanner = scanned.isEmpty
                    ? "未在所选位置找到 MP3 文件"
                    : "扫描完成，共发现 \(scanned.count) 首 MP3 曲目"
            } else {
                let existingPaths = Set(self.tracks.map { $0.fileURL.standardizedFileURL.path })
                let newlyAdded = scanned.filter { !existingPaths.contains($0.fileURL.standardizedFileURL.path) }
                self.tracks.append(contentsOf: newlyAdded)
                if let firstNew = newlyAdded.first {
                    self.selectedTrackID = firstNew.id
                } else if self.selectedTrackID == nil {
                    self.selectedTrackID = self.tracks.first?.id
                }
                if newlyAdded.isEmpty {
                    self.statusBanner = scanned.isEmpty
                        ? "拖入的项目中未找到 MP3 文件"
                        : "所选 MP3 已存在于当前列表中"
                } else {
                    self.statusBanner = "已添加 \(newlyAdded.count) 首 MP3，共 \(self.tracks.count) 首曲目"
                }
            }
            self.batchMode = .idle
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    // MARK: - Batch Matching

    func startBatchMatch() {
        guard !tracks.isEmpty else { return }
        cancelCurrentBatch()

        let targets = tracks.filter { track in
            if !config.overwriteExistingCover && track.metadata.embeddedCoverData != nil {
                return false
            }
            return track.status != .applied
        }
        guard !targets.isEmpty else {
            statusBanner = "没有需要匹配的曲目"
            return
        }

        batchMode = .matching
        isPaused = false
        completedCount = 0
        totalCount = targets.count
        statusBanner = "正在多源智能匹配封面..."
        let currentConfig = config

        activeTask = Task {
            await processor.pauseGate.resume()
            await processor.matchTracks(
                targets,
                config: currentConfig,
                onTrackStarted: { [weak self] id in
                    await MainActor.run {
                        self?.updateTrack(id) { $0.status = .searching }
                    }
                },
                onTrackFinished: { [weak self] id, result in
                    await MainActor.run {
                        guard let self else { return }
                        self.completedCount += 1
                        self.updateTrack(id) { track in
                            track.candidates = result.candidates
                            track.selectedCandidateID = result.candidates.first?.id
                            if let cover = result.bestProcessedCover {
                                track.matchedCoverData = cover.jpegData
                                track.matchedCoverDimensions = "\(cover.width)×\(cover.height)"
                                track.status = result.isHighConfidence ? .matched : .needsReview
                            } else if !result.candidates.isEmpty {
                                track.status = .needsReview
                            } else {
                                track.status = .failed("未找到符合规范的封面")
                            }
                        }
                    }
                }
            )

            guard !Task.isCancelled else { return }
            self.batchMode = .idle
            self.isPaused = false
            let matched = self.count(for: .matched)
            self.statusBanner = "匹配完成：\(matched) 首高置信度匹配，\(self.count(for: .needsReview)) 首待确认"
            self.sendCompletionNotification(
                title: "CoverSync 匹配完成",
                body: "已为 \(matched) 首曲目找到高清封面，点击即可一键写入 ID3 标签。"
            )
        }
    }

    // MARK: - Batch Apply to ID3

    func applyAllMatched() {
        let targets = tracks.filter {
            ($0.status == .matched || $0.status == .needsReview) && $0.selectedCandidate != nil
        }
        guard !targets.isEmpty else {
            statusBanner = "当前没有可写入的已匹配封面"
            return
        }

        cancelCurrentBatch()
        batchMode = .applying
        isPaused = false
        completedCount = 0
        totalCount = targets.count
        statusBanner = "正在写入 MP3 ID3 封面标签..."
        let currentConfig = config

        activeTask = Task {
            await processor.pauseGate.resume()
            var successCount = 0
            var failCount = 0

            await processor.applyCovers(
                targets,
                config: currentConfig,
                onTrackStarted: { [weak self] id in
                    await MainActor.run {
                        self?.updateTrack(id) { $0.status = .applying }
                    }
                },
                onTrackApplied: { [weak self] id, result in
                    await MainActor.run {
                        guard let self else { return }
                        self.completedCount += 1
                        switch result {
                        case .success(let jpegData):
                            successCount += 1
                            self.updateTrack(id) { track in
                                track.metadata.embeddedCoverData = jpegData
                                track.metadata.embeddedCoverMimeType = "image/jpeg"
                                track.status = .applied
                            }
                        case .failure(let error):
                            failCount += 1
                            self.updateTrack(id) { track in
                                track.status = .failed(error.localizedDescription)
                            }
                        }
                    }
                }
            )

            await processor.clearImageCache()
            guard !Task.isCancelled else { return }
            self.batchMode = .idle
            self.isPaused = false
            self.statusBanner = "写入完成：成功 \(successCount) 首" + (failCount > 0 ? "，失败 \(failCount) 首" : "")
            self.sendCompletionNotification(
                title: "CoverSync 写入完成",
                body: "成功将高清封面写入 \(successCount) 个 MP3 文件的 ID3 标签。"
            )
        }
    }

    func applySingleTrack(_ trackID: UUID) {
        guard let track = tracks.first(where: { $0.id == trackID }),
              track.selectedCandidate != nil else { return }
        let currentConfig = config

        Task {
            updateTrack(trackID) { $0.status = .applying }
            await processor.applyCovers(
                [track],
                config: currentConfig,
                onTrackStarted: { _ in },
                onTrackApplied: { [weak self] id, result in
                    await MainActor.run {
                        switch result {
                        case .success(let jpegData):
                            self?.updateTrack(id) { t in
                                t.metadata.embeddedCoverData = jpegData
                                t.metadata.embeddedCoverMimeType = "image/jpeg"
                                t.status = .applied
                            }
                            self?.statusBanner = "已将封面写入 \(track.fileName)"
                        case .failure(let err):
                            self?.updateTrack(id) { $0.status = .failed(err.localizedDescription) }
                        }
                    }
                }
            )
        }
    }

    func selectCandidate(_ candidate: CoverCandidate, for trackID: UUID) {
        updateTrack(trackID) { track in
            track.selectedCandidateID = candidate.id
        }
        let currentConfig = config
        Task {
            if let processed = try? await processor.fetchCandidateCover(candidate, config: currentConfig) {
                updateTrack(trackID) { track in
                    track.matchedCoverData = processed.jpegData
                    track.matchedCoverDimensions = "\(processed.width)×\(processed.height)"
                    if track.status != .applied {
                        track.status = .matched
                    }
                }
            }
        }
    }

    // MARK: - Pause / Resume / Cancel

    func togglePause() {
        guard batchMode == .matching || batchMode == .applying else { return }
        isPaused.toggle()
        let paused = isPaused
        Task {
            if paused {
                await processor.pauseGate.pause()
            } else {
                await processor.pauseGate.resume()
            }
        }
        statusBanner = paused ? "批处理已暂停" : "已恢复批处理..."
    }

    func cancelCurrentBatch() {
        activeTask?.cancel()
        activeTask = nil
        if batchMode != .idle {
            batchMode = .idle
            isPaused = false
            Task { await processor.pauseGate.resume() }
            statusBanner = "已取消当前任务"
        }
    }

    func toggleSource(_ source: CoverSource) {
        if let idx = config.enabledSources.firstIndex(of: source) {
            if config.enabledSources.count > 1 {
                config.enabledSources.remove(at: idx)
            }
        } else {
            config.enabledSources.append(source)
        }
    }

    // MARK: - Helpers

    private func updateTrack(_ id: UUID, mutate: (inout AudioTrack) -> Void) {
        guard let idx = tracks.firstIndex(where: { $0.id == id }) else { return }
        mutate(&tracks[idx])
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
        }
    }

    private func sendCompletionNotification(title: String, body: String) {
        // UNUserNotificationCenter requires a bundled .app with bundleIdentifier
        guard Bundle.main.bundleIdentifier != nil else {
            NSSound.beep()
            return
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(req)
        }
    }
}
