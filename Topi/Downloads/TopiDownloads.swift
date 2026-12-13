//
//  TopiDownloads.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Network
import Observation
import SwiftyTube

enum DownloadStatus: Equatable {
    case none, finished
    case waiting(String), downloading(Double), failed(String)

    /// Toward a batch's progress: a saved or failed one counts as done
    var progress: Double {
        switch self {
        case .finished, .failed: 1
        case .downloading(let fraction): fraction
        case .none, .waiting: 0
        }
    }
}

/// What the download toast shows: one video's progress, or a batch's
struct DownloadToast: Equatable {
    enum State: Equatable {
        case active, waiting, finished, failed
    }

    let id: UUID
    let title: String
    let detail: String
    let fraction: Double
    let state: State
}

/// Downloads videos to Documents/Downloads two at a time, at the connection's quality, keeping the list in step with the folder, which the Files app can change
@MainActor
@Observable
final class TopiDownloads {
    static let shared = TopiDownloads()

    private static let maxConcurrent = 2

    /// Newest first: saved videos and the ones still to fetch
    private(set) var items: [DownloadItem] = []
    /// Progress of the ones fetching now
    private(set) var fractions: [String: Double] = [:]
    private(set) var isOnline = true
    private(set) var isMetered = false
    /// The batch or video the toast follows
    private struct ToastTarget {
        let id = UUID()
        let ids: [String]
        let title: String
    }

    private var toastTarget: ToastTarget?

    /// The meter tells a run from a later one of the same video
    @ObservationIgnored private var running: [String: (task: Task<Void, Never>, meter: DownloadMeter)] = [:]
    /// Runs told to stop, which a restart waits for so two never write the same parts
    @ObservationIgnored private var stopping: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let background = DownloadBackgroundActivity()
    /// The background time ran out: wait for Topi to come back before going on
    @ObservationIgnored private var isHeldUntilActive = false
    @ObservationIgnored private weak var session: YouTubeAccountSession?

    private init() {
        TopiDownloadStore.ensureDirectories()
        items = TopiDownloadStore.loadIndex().sorted(by: DownloadItem.listedBefore)
        reconcile()
        background.onExpire = { [weak self] in self?.holdUntilActive() }
        monitor.pathUpdateHandler = { @Sendable path in
            let online = path.status == .satisfied
            let metered = path.isExpensive || path.usesInterfaceType(.cellular)
            Task { @MainActor in TopiDownloads.shared.networkChanged(online: online, metered: metered) }
        }
        monitor.start(queue: DispatchQueue(label: "com.topi.downloads-network"))
    }

    /// Signed in, downloads use the account (members-only and age-restricted videos)
    func attach(session: YouTubeAccountSession) {
        self.session = session
        pump()
    }

    // MARK: Reading

    func status(for videoId: String) -> DownloadStatus {
        guard let item = items.first(where: { $0.id == videoId }) else { return .none }
        if item.isFinished { return .finished }
        if let failure = item.failure { return .failed(failure) }
        if let fraction = fractions[videoId] { return .downloading(fraction) }
        return .waiting(waitingReason)
    }

    /// Why the waiting ones aren't moving
    var waitingReason: String {
        if !isOnline { return "Waiting for a connection" }
        if isWaitingForWiFi { return "Waiting for Wi‑Fi" }
        return "Waiting"
    }

    var finishedItems: [DownloadItem] { items.filter(\.isFinished) }
    var pendingItems: [DownloadItem] { items.filter { !$0.isFinished } }

    /// "3 videos, 1.2 GB": the saved ones and the space they take
    var summary: String {
        let count = finishedItems.count
        let bytes = finishedItems.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        return "\(count == 1 ? "1 video" : "\(count) videos"), \(bytes.formatted(.byteCount(style: .file)))"
    }

    /// The saved file, which the player opens instead of streaming
    func playableFile(for videoId: String) -> DownloadItem? {
        guard let item = items.first(where: { $0.id == videoId }), let file = item.fileURL,
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        return item
    }

    /// The video with its saved thumbnail, which shows without a connection
    func displayVideo(for item: DownloadItem) -> YouTubeVideo {
        var video = item.video
        let thumbnail = TopiDownloadStore.thumbnailURL(for: item.id)
        if FileManager.default.fileExists(atPath: thumbnail.path) { video.thumbnailURL = thumbnail.absoluteString }
        return video
    }

    // MARK: Starting

    /// Queues a video at the quality for the connection, or its sound alone; `options` override the settings for it
    func download(_ video: YouTubeVideo, audioOnly: Bool = false, options: DownloadOptions? = nil) {
        guard !video.isLive else {
            ToastCenter.shared.show("Live streams can’t be downloaded", systemImage: "exclamationmark.circle")
            return
        }
        if let index = items.firstIndex(where: { $0.id == video.videoId }) {
            if items[index].failure != nil {
                items[index].failure = nil
                items[index].options = options ?? items[index].options
            }
        } else {
            items.insert(DownloadItem(video: video, audioOnly: audioOnly, addedAt: .now, options: options), at: 0)
        }
        save()
        toastTarget = ToastTarget(ids: [video.videoId], title: video.title)
        pump()
    }

    /// Queues a playlist's videos in order; the toast counts them all, including ones already saved
    func download(_ videos: [YouTubeVideo], audioOnly: Bool, title: String) {
        var seen = Set<String>()
        let wanted = videos.filter { !$0.isLive && seen.insert($0.videoId).inserted }
        guard !wanted.isEmpty else { return }
        let now = Date.now
        for (offset, video) in wanted.enumerated() {
            if let index = items.firstIndex(where: { $0.id == video.videoId }) {
                items[index].failure = nil
            } else {
                items.append(DownloadItem(video: video, audioOnly: audioOnly, addedAt: now, position: offset))
            }
        }
        items.sort(by: DownloadItem.listedBefore)
        save()
        toastTarget = ToastTarget(ids: wanted.map(\.videoId), title: title)
        pump()
    }

    /// Tries a failed download again, or every failed one
    func retry(_ videoId: String? = nil) {
        for index in items.indices where videoId == nil || items[index].id == videoId {
            items[index].failure = nil
        }
        save()
        pump()
    }

    /// Download Liked Videos: a video you like in Topi joins the downloads, unless it's there already
    func likedVideo(_ video: YouTubeVideo) {
        guard TopiSettings.shared.downloadLikedVideos, !video.isLive, status(for: video.videoId) == .none else { return }
        download(video)
    }

    // MARK: Removing

    /// Stops downloads or deletes saved ones, with their files
    func remove(_ ids: [String]) {
        let doomed = Set(ids)
        guard !doomed.isEmpty else { return }
        var files = items.filter { doomed.contains($0.id) }.compactMap(\.fileURL)
        for id in doomed {
            stop(id)
            files += [TopiDownloadStore.partsDirectory(for: id), TopiDownloadStore.thumbnailURL(for: id), TopiDownloadStore.captionsURL(for: id)]
        }
        files.forEach { try? FileManager.default.removeItem(at: $0) }
        items.removeAll { doomed.contains($0.id) }
        save()
        pump()
    }

    /// Saved videos watched to the end (or nearly)
    var watchedItems: [DownloadItem] { finishedItems.filter(isWatched) }

    func isWatched(_ item: DownloadItem) -> Bool {
        (PlaybackProgressStore.shared.watchedFraction(for: item.id, durationSeconds: item.video.durationSeconds) ?? 0) >= 0.9
    }

    func deleteWatched() {
        let watched = watchedItems.map(\.id)
        remove(watched)
        ToastCenter.shared.show(watched.count == 1 ? "Deleted 1 video" : "Deleted \(watched.count) videos", systemImage: "trash")
    }

    /// Delete When Watched: a saved video played to the end (or nearly) goes once playback moves on from it
    func playbackLeft(_ videoId: String?) {
        guard let videoId, TopiSettings.shared.deleteWatchedDownloads,
              let item = finishedItems.first(where: { $0.id == videoId }),
              isWatched(item) else { return }
        remove([videoId])
        ToastCenter.shared.show("Deleted the watched download", systemImage: "trash")
    }

    // MARK: Toast

    var toast: DownloadToast? {
        guard let target = toastTarget else { return nil }
        func make(_ title: String, _ detail: String, _ fraction: Double, _ state: DownloadToast.State) -> DownloadToast {
            DownloadToast(id: target.id, title: title, detail: detail, fraction: fraction, state: state)
        }
        let statuses = target.ids.map(status(for:))
        if statuses.count == 1 {
            switch statuses[0] {
            case .none: return nil
            case .finished: return make("Downloaded", target.title, 1, .finished)
            case .failed(let message): return make("Download failed", message, 0, .failed)
            case .waiting(let reason): return make(reason, target.title, 0, .waiting)
            case .downloading(let fraction): return make("Downloading", target.title, fraction, .active)
            }
        }
        let count = statuses.count
        let failed = statuses.count(where: { if case .failed = $0 { true } else { false } })
        let settled = statuses.count(where: { $0 == .finished }) + failed
        let fraction = statuses.reduce(0) { $0 + $1.progress } / Double(count)
        if settled == count {
            let title = failed == 0 ? "Downloaded \(count) videos" : "\(failed) of \(count) couldn’t be downloaded"
            return make(title, target.title, 1, failed == 0 ? .finished : .failed)
        }
        let isMoving = statuses.contains { if case .downloading = $0 { true } else { false } }
        if !isMoving, !isOnline || isWaitingForWiFi { return make(waitingReason, target.title, fraction, .waiting) }
        return make("Downloading \(min(settled + 1, count)) of \(count)", target.title, fraction, .active)
    }

    func dismissToast(_ id: UUID) {
        if toastTarget?.id == id { toastTarget = nil }
    }

    // MARK: Queue

    private var isWaitingForWiFi: Bool { isMetered && TopiSettings.shared.downloadWifiOnly }

    /// Starts waiting downloads, oldest first, up to two at a time
    private func pump() {
        if isOnline, !isWaitingForWiFi, !isHeldUntilActive {
            let waiting = items.filter { $0.isQueued && running[$0.id] == nil }.sorted(by: DownloadItem.queuedBefore)
            for item in waiting where running.count < Self.maxConcurrent {
                start(item, request: request(for: item))
            }
        }
        updateBackground()
    }

    /// A download's quality for the connection, track and captions: as picked by holding the Download button, else the settings
    private func request(for item: DownloadItem) -> DownloadRequest {
        let settings = TopiSettings.shared
        let quality: TopiDownloadQuality = item.audioOnly ? .audio
            : isMetered ? settings.downloadCellularQuality : settings.downloadWifiQuality
        let audioTrack = item.options?.audioTrackId.map(AudioTrackPreference.track)
            ?? settings.downloadAudioLanguage.map(AudioTrackPreference.language) ?? .original
        let captions: CaptionRequest? = switch item.options?.captions {
        case .off: nil
        case .track(let language, let isAutoGenerated): CaptionRequest(language: language, isAutoGenerated: isAutoGenerated)
        case nil: settings.downloadCaptions ? CaptionRequest(language: settings.effectiveDownloadCaptionLanguage, isAutoGenerated: nil) : nil
        }
        return DownloadRequest(quality: quality, audioTrack: audioTrack, captions: captions)
    }

    private func start(_ item: DownloadItem, request: DownloadRequest) {
        let id = item.id
        let meter = DownloadMeter()
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        let previous = stopping.removeValue(forKey: id)
        let task = Task { [weak self] in
            await previous?.value
            do {
                try Task.checkCancellation()
                let saved = try await DownloadJob.run(item, request: request, client: client, meter: meter)
                self?.finish(saved, meter: meter)
            } catch {
                self?.ended(id, meter: meter, error: error is CancellationError || Task.isCancelled ? nil : error)
            }
        }
        running[id] = (task, meter)
        fractions[id] = 0
        startTicker()
    }

    private func finish(_ saved: DownloadItem, meter: DownloadMeter) {
        let id = saved.id
        if running[id]?.meter === meter { clearRunning(id) }
        guard let index = items.firstIndex(where: { $0.id == id }), !items[index].isFinished else {
            // Deleted while it finished
            if let file = saved.fileURL { try? FileManager.default.removeItem(at: file) }
            pump()
            return
        }
        // What it was queued as stays, in case it was removed and added again as this run ended
        var updated = saved
        updated.video = items[index].video
        updated.audioOnly = items[index].audioOnly
        updated.addedAt = items[index].addedAt
        updated.position = items[index].position
        updated.options = items[index].options
        items[index] = updated
        save()
        pump()
    }

    /// Failed, or stopped (paused or removed) with its parts kept for the next try
    private func ended(_ id: String, meter: DownloadMeter, error: Error?) {
        guard running[id]?.meter === meter else { return }
        clearRunning(id)
        if let error {
            TopiLog.downloads.error("Download of \(id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            if let index = items.firstIndex(where: { $0.id == id }) {
                items[index].failure = error.localizedDescription
                save()
            }
        }
        pump()
    }

    private func clearRunning(_ id: String) {
        running[id] = nil
        fractions[id] = nil
    }

    private func stop(_ id: String) {
        if let task = running[id]?.task {
            task.cancel()
            stopping[id] = task
        }
        clearRunning(id)
    }

    /// Stops what's fetching but keeps it queued, to carry on later from where it got to
    private func pauseRunning() {
        for id in running.keys { stop(id) }
    }

    /// Reads the meters into `fractions` four times a second while anything runs
    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                for (id, run) in running { fractions[id] = run.meter.fraction }
                updateBackground()
            } while self?.running.isEmpty == false
            self?.ticker = nil
        }
    }

    private func updateBackground() {
        guard !running.isEmpty else { return background.finish() }
        let queued = items.filter(\.isQueued)
        background.update(
            fraction: fractions.values.reduce(0, +) / Double(max(queued.count, 1)),
            title: queued.count == 1 ? "Downloading 1 video" : "Downloading \(queued.count) videos",
            subtitle: items.first { running[$0.id] != nil }?.video.title ?? ""
        )
    }

    // MARK: Conditions

    private func networkChanged(online: Bool, metered: Bool) {
        guard online != isOnline || metered != isMetered else { return }
        isOnline = online
        isMetered = metered
        settingsChanged()
    }

    /// Wi‑Fi Only on mobile data, or the connection gone: pause, and carry on once it's back
    func settingsChanged() {
        if !isOnline || isWaitingForWiFi { pauseRunning() }
        pump()
    }

    private func holdUntilActive() {
        isHeldUntilActive = true
        pauseRunning()
    }

    /// Topi is back: carry on, and pick up files added or deleted in the Files app
    func becameActive() {
        isHeldUntilActive = false
        reconcile()
        pump()
    }

    // MARK: Folder

    /// Drops saved videos whose file is gone and lists files the index doesn't know, matched by their "[id]"
    func reconcile() {
        let manager = FileManager.default
        let before = items
        let files = (try? manager.contentsOfDirectory(
            at: TopiDownloadStore.downloadsDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey]
        )) ?? []
        let onDisk = Dictionary(files.compactMap { file in TopiDownloadStore.videoId(in: file).map { ($0, file) } }) { $1 }

        items = items.compactMap { item in
            guard let file = item.fileURL, !manager.fileExists(atPath: file.path) else { return item }
            guard let renamed = onDisk[item.id] else {
                try? manager.removeItem(at: TopiDownloadStore.thumbnailURL(for: item.id))
                return nil
            }
            var moved = item
            moved.fileName = renamed.lastPathComponent
            return moved
        }
        let known = Set(items.map(\.id))
        items += onDisk.filter { !known.contains($0.key) }.values.compactMap(TopiDownloadStore.item(forFile:))

        // Parts of downloads no longer queued
        let waiting = Set(pendingItems.map(\.id))
        let partFolders = (try? manager.contentsOfDirectory(at: TopiDownloadStore.partsRoot, includingPropertiesForKeys: nil)) ?? []
        for folder in partFolders where !waiting.contains(folder.lastPathComponent) {
            try? manager.removeItem(at: folder)
        }

        if items != before {
            items.sort(by: DownloadItem.listedBefore)
            save()
        }
    }

    private func save() {
        TopiDownloadStore.saveIndex(items)
    }
}
