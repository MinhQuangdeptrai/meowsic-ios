import AVFoundation
import Foundation
import MediaPlayer
import SwiftUI
import UIKit

enum SleepTimerMode: Equatable {
    case off
    case countdown(endsAt: Date)
    case endOfTrack
}

@MainActor
final class PlayerController: ObservableObject {
    @Published private(set) var currentTrack: Track?
    @Published private(set) var queue: [Track] = []
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var positionMs: Int64 = 0
    @Published private(set) var durationMs: Int64 = 0
    @Published var shuffleMode: ShuffleMode = .off
    @Published var repeatMode: RepeatMode = .off
    @Published var playbackRate: Double = 1.0
    @Published var volume: Double = 1.0
    @Published var isMuted: Bool = false
    @Published var dynamicAccentColor: Color = Color(red: 0.204, green: 0.780, blue: 0.482)
    @Published var dynamicAccentHex: String = "#34c77b"
    @Published var lyricsState: LyricsUiState = LyricsUiState()
    @Published private(set) var sleepTimerMode: SleepTimerMode = .off
    @Published private(set) var sleepRemainingText: String = ""
    @Published var isCinemaVideoEnabled: Bool = false
    @Published private(set) var isCinemaVideoLoading: Bool = false
    @Published var isCinemaOverlayVisible: Bool = false
    @Published var queueSourceFilter: QueueSourceFilter = .all
    @Published var errorMessage: String?

    var isShuffleEnabled: Bool { shuffleMode != .off }
    var canPlayCinemaVideo: Bool {
        guard let t = currentTrack else { return false }
        if t.source == .youtube { return true }
        if t.source == .tiktok && !t.sourceId.hasPrefix("sc:") { return true }
        return false
    }
    var filteredQueue: [(index: Int, track: Track)] {
        queue.enumerated().compactMap { idx, t in
            queueSourceFilter.matches(t) ? (idx, t) : nil
        }
    }

    var onTrackCommitted: ((Track) -> Void)?
    var onStatusBroadcast: (() -> Void)?

    private let storage: LocalStorageStore
    private let offlineManager: OfflineDownloadManager
    private let mediaCache: MediaCacheManager

    private let player = AVPlayer()
    let videoPlayer = AVPlayer()
    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var videoStatusObservation: NSKeyValueObservation?
    private var itemEndObserver: NSObjectProtocol?
    private var itemFailObserver: NSObjectProtocol?
    private var sleepTickTimer: Timer?

    private var originalQueue: [Track] = []
    private var activeCandidates: [ResolvedAudioStream] = []
    private var activeCandidateIndex: Int = 0
    private var activeVideoTrackId: String = ""
    private var hasForcedRefreshForTrack: Bool = false
    private var playSessionToken: Int = 0
    private var currentTrackIdForHistory: String = ""
    private var currentTrackListenedMs: Int64 = 0
    private var hasCachedCurrentStream: Bool = false
    private var activeOnlineStreamForCache: ResolvedAudioStream? = nil

    private var artworkCache: [String: UIImage] = [:]
    private var currentArtwork: UIImage?
    private var extractedSongAccent: (color: Color, hex: String)?

    init(storage: LocalStorageStore, offlineManager: OfflineDownloadManager, mediaCache: MediaCacheManager) {
        self.storage = storage
        self.offlineManager = offlineManager
        self.mediaCache = mediaCache
        self.playbackRate = storage.settings.playbackRate
        self.volume = storage.settings.volume
        self.queueSourceFilter = storage.settings.queueSourceFilter

        self.videoPlayer.isMuted = true
        self.videoPlayer.actionAtItemEnd = .none

        configureAudioSession()
        configureRemoteCommands()
        observeSystemAudioNotifications()
        attachTimeObserver()
        applyAudioVolume()
        refreshAccentForCurrentTrack()
        restoreLastSnapshotIfAvailable()
    }

    deinit {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
        if let itemEndObserver { NotificationCenter.default.removeObserver(itemEndObserver) }
        if let itemFailObserver { NotificationCenter.default.removeObserver(itemFailObserver) }
    }

    // MARK: - Public Controls

    func playTrack(_ track: Track, inQueue newQueue: [Track]? = nil) {
        commitCurrentListeningSignal(wasRepeat: currentTrack?.id == track.id)
        storage.saveTrack(track)
        if let newQueue, !newQueue.isEmpty {
            for t in newQueue { storage.saveTrack(t) }
            originalQueue = newQueue
            queue = newQueue
            if let idx = newQueue.firstIndex(where: { $0.id == track.id }) {
                currentIndex = idx
            } else {
                queue.insert(track, at: 0)
                originalQueue.insert(track, at: 0)
                currentIndex = 0
            }
        } else if let existingIdx = queue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = existingIdx
        } else {
            queue.append(track)
            originalQueue.append(track)
            currentIndex = queue.count - 1
        }
        startPlayback(of: track, startAtMs: 0, autoPlay: true)
    }

    func playNext(_ track: Track) {
        storage.saveTrack(track)
        if currentTrack == nil || queue.isEmpty {
            playTrack(track, inQueue: [track])
            return
        }
        queue.removeAll { $0.id == track.id && queue.firstIndex(of: $0) != currentIndex }
        let insertIdx = min(queue.count, max(0, currentIndex + 1))
        queue.insert(track, at: insertIdx)
        persistPlaybackSnapshot()
    }

    func addToQueue(_ track: Track) {
        storage.saveTrack(track)
        if currentTrack == nil || queue.isEmpty {
            playTrack(track, inQueue: [track])
            return
        }
        if !queue.contains(where: { $0.id == track.id }) {
            queue.append(track)
            persistPlaybackSnapshot()
        }
    }

    func removeFromQueue(at offsets: IndexSet) {
        let removingCurrent = currentIndex >= 0 && offsets.contains(currentIndex)
        queue.remove(atOffsets: offsets)
        if queue.isEmpty {
            stopPlayback()
            return
        }
        if removingCurrent {
            let nextIdx = min(max(0, currentIndex), queue.count - 1)
            currentIndex = nextIdx
            startPlayback(of: queue[nextIdx], startAtMs: 0, autoPlay: true)
        } else if let cur = currentTrack, let newIdx = queue.firstIndex(where: { $0.id == cur.id }) {
            currentIndex = newIdx
            persistPlaybackSnapshot()
        }
    }

    func moveQueueItem(from source: IndexSet, to destination: Int) {
        let currentId = currentTrack?.id
        queue.move(fromOffsets: source, toOffset: destination)
        if let currentId, let newIdx = queue.firstIndex(where: { $0.id == currentId }) {
            currentIndex = newIdx
        }
        persistPlaybackSnapshot()
    }

    func clearQueue() {
        stopPlayback()
    }

    func setQueueSourceFilter(_ filter: QueueSourceFilter) {
        queueSourceFilter = filter
        storage.updateSettings { $0.queueSourceFilter = filter }
    }

    func togglePlayPause() {
        guard let cur = currentTrack else {
            if let first = queue.first { playTrack(first, inQueue: queue) }
            return
        }
        if player.currentItem == nil {
            startPlayback(of: cur, startAtMs: positionMs, autoPlay: true)
            return
        }
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        player.pause()
        videoPlayer.pause()
        isPlaying = false
        updateNowPlayingInfo()
        persistPlaybackSnapshot()
        onStatusBroadcast?()
    }

    func resume() {
        if player.currentItem == nil, let cur = currentTrack {
            startPlayback(of: cur, startAtMs: positionMs, autoPlay: true)
            return
        }
        configureAudioSession()
        applyAudioVolume()
        player.play()
        player.rate = Float(playbackRate)
        if isCinemaVideoEnabled && canPlayCinemaVideo {
            syncCinemaVideoTime(force: true)
            videoPlayer.play()
            videoPlayer.rate = Float(playbackRate)
        }
        isPlaying = true
        updateNowPlayingInfo()
        onStatusBroadcast?()
    }

    func seek(toMs targetMs: Int64) {
        let clamped = max(0, min(targetMs, max(durationMs, targetMs)))
        let cmTime = CMTime(value: clamped, timescale: 1000)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.positionMs = clamped
                self?.syncCinemaVideoTime(force: true)
                self?.updateNowPlayingInfo()
                self?.onStatusBroadcast?()
            }
        }
    }

    func nextTrack() {
        guard !queue.isEmpty else { return }
        if repeatMode == .one, let cur = currentTrack {
            commitCurrentListeningSignal(wasRepeat: true)
            seek(toMs: 0)
            if !isPlaying { resume() }
            else { startPlayback(of: cur, startAtMs: 0, autoPlay: true) }
            return
        }

        if shuffleMode == .queue && queue.count > 1 {
            let currentArtist = currentTrack?.artist.lowercased() ?? ""
            let candidates = queue.indices.filter { $0 != currentIndex && queueSourceFilter.matches(queue[$0]) }
            let diffArtist = candidates.filter { queue[$0].artist.lowercased() != currentArtist }
            if let chosen = (diffArtist.isEmpty ? candidates : diffArtist).randomElement() {
                commitCurrentListeningSignal(wasRepeat: false)
                currentIndex = chosen
                startPlayback(of: queue[chosen], startAtMs: 0, autoPlay: true)
                return
            }
        }

        var nextIdx: Int? = nil
        for i in (currentIndex + 1)..<queue.count {
            if queueSourceFilter.matches(queue[i]) {
                nextIdx = i
                break
            }
        }

        if let nextIdx {
            commitCurrentListeningSignal(wasRepeat: false)
            currentIndex = nextIdx
            startPlayback(of: queue[nextIdx], startAtMs: 0, autoPlay: true)
        } else if repeatMode == .all, let firstMatch = queue.indices.first(where: { queueSourceFilter.matches(queue[$0]) }) {
            commitCurrentListeningSignal(wasRepeat: false)
            currentIndex = firstMatch
            startPlayback(of: queue[firstMatch], startAtMs: 0, autoPlay: true)
        } else if storage.settings.autoPlayRelated, let cur = currentTrack, cur.source != .local {
            Task {
                let related = await CompositeSourceService.shared.fetchRelatedTracks(
                    for: cur,
                    customScClientId: storage.settings.customSoundCloudClientId
                )
                let existingIds = Set(queue.map(\.id))
                let fresh = related.filter { !existingIds.contains($0.id) && queueSourceFilter.matches($0) }
                if let first = fresh.first {
                    commitCurrentListeningSignal(wasRepeat: false)
                    for t in fresh.prefix(15) { storage.saveTrack(t) }
                    queue.append(contentsOf: fresh.prefix(15))
                    originalQueue.append(contentsOf: fresh.prefix(15))
                    currentIndex = queue.firstIndex(where: { $0.id == first.id }) ?? (currentIndex + 1)
                    startPlayback(of: first, startAtMs: 0, autoPlay: true)
                } else {
                    pause()
                    seek(toMs: 0)
                }
            }
        } else {
            pause()
            seek(toMs: 0)
        }
    }

    func previousTrack() {
        guard !queue.isEmpty else { return }
        if positionMs > 3000 {
            seek(toMs: 0)
            return
        }
        var prevIdx: Int? = nil
        for i in stride(from: currentIndex - 1, through: 0, by: -1) {
            if queueSourceFilter.matches(queue[i]) {
                prevIdx = i
                break
            }
        }
        if let prevIdx {
            commitCurrentListeningSignal(wasRepeat: false)
            currentIndex = prevIdx
            startPlayback(of: queue[prevIdx], startAtMs: 0, autoPlay: true)
        } else if repeatMode == .all, let lastMatch = queue.indices.reversed().first(where: { queueSourceFilter.matches(queue[$0]) }) {
            commitCurrentListeningSignal(wasRepeat: false)
            currentIndex = lastMatch
            startPlayback(of: queue[lastMatch], startAtMs: 0, autoPlay: true)
        } else {
            seek(toMs: 0)
        }
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    func toggleQueueShuffle() {
        if shuffleMode != .off {
            shuffleMode = .off
            if !originalQueue.isEmpty, let cur = currentTrack {
                queue = originalQueue
                currentIndex = max(0, queue.firstIndex(where: { $0.id == cur.id }) ?? 0)
            }
        } else {
            shuffleMode = .queue
            if queue.count > 1, let cur = currentTrack {
                if originalQueue.isEmpty { originalQueue = queue }
                let rest = queue.filter { $0.id != cur.id }.shuffled()
                queue = [cur] + rest
                currentIndex = 0
            }
        }
        persistPlaybackSnapshot()
    }

    func triggerSmartShuffle(mode: ShuffleMode, tasteProfile: TasteProfile) async -> String? {
        if mode == .off {
            shuffleMode = .off
            return "Đã tắt trộn bài"
        }
        if mode == .queue {
            if shuffleMode != .queue { toggleQueueShuffle() }
            return "Đã bật trộn hàng đợi"
        }
        shuffleMode = mode

        let seed = Int.random(in: 0...999)
        let customSc = storage.settings.customSoundCloudClientId
        let playedIds = Set(storage.activeHistoryTracks.map(\.id))
        let likedIds = storage.activeLikedIds

        if mode == .artist, let cur = currentTrack {
            let artists = RecommendationService.splitArtists(title: cur.title, artist: cur.artist)
            let artistName = artists.first?.name ?? cur.artist
            guard !artistName.isEmpty else { return "Không xác định được tác giả của bài này." }
            async let searchTask = CompositeSourceService.shared.search(query: artistName, filter: .all, customScClientId: customSc)
            async let relTask = CompositeSourceService.shared.fetchRelatedTracks(for: cur, customScClientId: customSc)
            let searched = (try? await searchTask)?.tracks ?? []
            let related = await relTask
            let mix = RecommendationService.rankAndMixRecommendations(
                candidates: searched + related,
                profile: tasteProfile,
                playedIds: playedIds,
                likedIds: likedIds,
                maxDurationMs: RecommendationService.maxSingleTrackDurationMs,
                limit: 20,
                seedTrack: cur
            )
            if let first = mix.first {
                playTrack(first, inQueue: mix)
                return "Trộn theo tác giả \(artistName) (\(mix.count) bài)"
            }
            return "Chưa tìm thấy bài phù hợp dưới 6 phút."
        }

        // Taste smart shuffle
        let queries = RecommendationService.buildDiscoveryQueries(profile: tasteProfile, seed: seed)
        var collected: [Track] = []
        await withTaskGroup(of: [Track].self) { group in
            for q in queries.prefix(3) {
                group.addTask {
                    (try? await CompositeSourceService.shared.search(query: q, filter: .all, customScClientId: customSc))?.tracks ?? []
                }
            }
            if let cur = currentTrack, cur.source != .local {
                group.addTask {
                    await CompositeSourceService.shared.fetchRelatedTracks(for: cur, customScClientId: customSc)
                }
            }
            for await batch in group {
                collected.append(contentsOf: batch)
            }
        }
        let mix = RecommendationService.rankAndMixRecommendations(
            candidates: collected,
            profile: tasteProfile,
            playedIds: playedIds,
            likedIds: likedIds,
            maxDurationMs: RecommendationService.maxSingleTrackDurationMs,
            limit: 22,
            seedTrack: currentTrack
        )
        if let first = mix.first {
            playTrack(first, inQueue: mix)
            return "Đã bật trộn theo gu (\(mix.count) bài dưới 6 phút)"
        }
        return "Chưa tìm thấy bài phù hợp dưới 6 phút."
    }

    func setPlaybackRate(_ rate: Double) {
        let clamped = max(0.5, min(2.0, rate))
        playbackRate = clamped
        storage.updateSettings { $0.playbackRate = clamped }
        if isPlaying {
            player.rate = Float(clamped)
            if isCinemaVideoEnabled && canPlayCinemaVideo {
                videoPlayer.rate = Float(clamped)
            }
        }
        updateNowPlayingInfo()
    }

    func setVolume(_ vol: Double) {
        let clamped = max(0.0, min(1.0, vol))
        volume = clamped
        if clamped > 0 { isMuted = false }
        storage.updateSettings { $0.volume = clamped }
        applyAudioVolume()
    }

    func toggleMute() {
        isMuted.toggle()
        applyAudioVolume()
    }

    func toggleCinemaVideo(force: Bool? = nil) {
        let next = force ?? !isCinemaVideoEnabled
        if !canPlayCinemaVideo {
            isCinemaVideoEnabled = false
            stopCinemaVideo()
            return
        }
        isCinemaVideoEnabled = next
        syncCinemaVideoState()
    }

    // MARK: - Sleep Timer (Presets + Custom Hours/Minutes + Smooth Fade)

    func setSleepTimer(minutes: Int?) {
        setSleepTimer(hours: 0, minutes: minutes ?? 0)
    }

    func setSleepTimer(hours: Int, minutes: Int) {
        sleepTickTimer?.invalidate()
        sleepTickTimer = nil
        let totalMinutes = min(480, max(0, hours * 60 + minutes))
        guard totalMinutes > 0 else {
            sleepTimerMode = .off
            sleepRemainingText = ""
            applyAudioVolume()
            return
        }
        let endDate = Date().addingTimeInterval(TimeInterval(totalMinutes * 60))
        sleepTimerMode = .countdown(endsAt: endDate)
        updateSleepText()
        sleepTickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickSleepTimer()
            }
        }
    }

    func setSleepTimerEndOfTrack() {
        sleepTickTimer?.invalidate()
        sleepTickTimer = nil
        sleepTimerMode = .endOfTrack
        sleepRemainingText = "Hết bài"
    }

    func cancelSleepTimer() {
        setSleepTimer(hours: 0, minutes: 0)
    }

    // MARK: - Lyrics & Accent

    func activeLyricLineIndex() -> Int {
        guard !lyricsState.syncedLines.isEmpty else { return -1 }
        let tid = currentTrack?.id ?? ""
        let offset = Int64(storage.lyricOffsetMs(for: tid))
        return LrcParser.findActiveLineIndex(lines: lyricsState.syncedLines, positionMs: positionMs + offset)
    }

    func reloadLyrics(forceAlternate: Bool = false, forceWebFallback: Bool = false) {
        guard let track = currentTrack else { return }
        let rejectKeys = (forceAlternate && !lyricsState.candidateKey.isEmpty) ? [lyricsState.candidateKey] : []
        let rejectHashes = (forceAlternate && !lyricsState.contentHash.isEmpty) ? [lyricsState.contentHash] : []
        loadLyrics(
            for: track,
            forceRefresh: forceAlternate,
            forceWebFallback: forceWebFallback,
            excludeKeys: rejectKeys,
            excludeHashes: rejectHashes
        )
    }

    func refreshAccentForCurrentTrack() {
        let custom = storage.settings.uiCustom
        if custom.accentMode.uppercased() == "CUSTOM" {
            let hex = custom.customAccentHex
            dynamicAccentHex = hex
            dynamicAccentColor = Self.colorFromHex(hex) ?? Color(red: 0.204, green: 0.780, blue: 0.482)
            return
        }
        if storage.settings.dynamicAccent, let extracted = extractedSongAccent {
            dynamicAccentColor = extracted.color
            dynamicAccentHex = extracted.hex
        } else {
            dynamicAccentHex = "#34c77b"
            dynamicAccentColor = Color(red: 0.204, green: 0.780, blue: 0.482)
        }
    }

    func stopPlayback() {
        commitCurrentListeningSignal(wasRepeat: false)
        playSessionToken += 1
        statusObservation?.invalidate()
        statusObservation = nil
        stopCinemaVideo()
        isCinemaVideoEnabled = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentTrack = nil
        queue = []
        originalQueue = []
        currentIndex = -1
        isPlaying = false
        isBuffering = false
        positionMs = 0
        durationMs = 0
        lyricsState = LyricsUiState()
        storage.savePlaybackSnapshot(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        onStatusBroadcast?()
    }

    // MARK: - Playback Engine Internals

    private func startPlayback(of track: Track, startAtMs: Int64, autoPlay: Bool) {
        playSessionToken += 1
        let token = playSessionToken

        currentTrack = track
        positionMs = startAtMs
        durationMs = track.durationMs
        isBuffering = autoPlay
        isPlaying = false
        errorMessage = nil
        activeCandidates = []
        activeCandidateIndex = 0
        hasForcedRefreshForTrack = false
        currentTrackListenedMs = 0
        hasCachedCurrentStream = false
        activeOnlineStreamForCache = nil

        if autoPlay {
            configureAudioSession()
        }
        loadArtworkAndAccent(for: track)
        loadLyrics(for: track, forceRefresh: false, forceWebFallback: false, excludeKeys: [], excludeHashes: [])
        updateNowPlayingInfo()
        persistPlaybackSnapshot()
        onStatusBroadcast?()

        if autoPlay && currentTrackIdForHistory != track.id {
            currentTrackIdForHistory = track.id
            storage.recordHistory(track)
            onTrackCommitted?(track)
        }

        if !canPlayCinemaVideo {
            isCinemaVideoEnabled = false
        }
        syncCinemaVideoState()

        guard autoPlay else { return }

        // 1. Offline Downloaded File
        if let offlineUrl = offlineManager.localAudioURL(for: track.id) {
            let localStream = ResolvedAudioStream(
                trackId: track.id,
                streamUrl: offlineUrl.absoluteString,
                mimeType: "audio/mp4",
                codec: "offline",
                bitrateKbps: 256,
                expiresAtEpochMs: Int64.max,
                isLocalFile: true,
                isHls: false,
                requestUserAgent: nil,
                clientName: "OFFLINE"
            )
            activeCandidates = [localStream]
            activeCandidateIndex = 0
            playResolvedStream(localStream, startAtMs: startAtMs, expectedToken: token)
            return
        }

        // 2. 400 MB LRU Audio Cache Hit
        if let cachedUrl = mediaCache.cachedFileURL(for: track.id) {
            let cachedStream = ResolvedAudioStream(
                trackId: track.id,
                streamUrl: cachedUrl.absoluteString,
                mimeType: "audio/mp4",
                codec: "cache",
                bitrateKbps: 256,
                expiresAtEpochMs: Int64.max,
                isLocalFile: true,
                isHls: false,
                requestUserAgent: nil,
                clientName: "LRU_CACHE"
            )
            hasCachedCurrentStream = true
            activeCandidates = [cachedStream]
            activeCandidateIndex = 0
            playResolvedStream(cachedStream, startAtMs: startAtMs, expectedToken: token)
            return
        }

        // 3. Resolve Online or Local File Stream
        Task {
            do {
                let candidates = try await CompositeSourceService.shared.resolveStreamCandidates(
                    for: track,
                    quality: storage.effectiveAudioQuality,
                    customScClientId: storage.settings.customSoundCloudClientId,
                    forceRefresh: false
                )
                guard token == self.playSessionToken else { return }
                self.activeCandidates = candidates
                self.activeCandidateIndex = 0
                if let first = candidates.first {
                    self.activeOnlineStreamForCache = first
                    self.playResolvedStream(first, startAtMs: startAtMs, expectedToken: token)
                }
            } catch {
                guard token == self.playSessionToken else { return }
                self.isBuffering = false
                self.isPlaying = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func playResolvedStream(_ stream: ResolvedAudioStream, startAtMs: Int64, expectedToken: Int) {
        guard expectedToken == playSessionToken, let url = URL(string: stream.streamUrl) else { return }

        statusObservation?.invalidate()
        statusObservation = nil
        if let itemEndObserver { NotificationCenter.default.removeObserver(itemEndObserver) }
        if let itemFailObserver { NotificationCenter.default.removeObserver(itemFailObserver) }

        var options: [String: Any]? = nil
        if !stream.isLocalFile, let ua = stream.requestUserAgent, !ua.isEmpty {
            options = ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": ua]]
        }

        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor in
                guard let self, expectedToken == self.playSessionToken else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isBuffering = false
                    let durSec = CMTimeGetSeconds(observedItem.duration)
                    if durSec.isFinite && durSec > 0 {
                        self.durationMs = Int64(durSec * 1000)
                    }
                    if startAtMs > 0 {
                        await self.player.seek(to: CMTime(value: startAtMs, timescale: 1000))
                    }
                    self.applyAudioVolume()
                    self.player.play()
                    self.player.rate = Float(self.playbackRate)
                    self.isPlaying = true
                    if self.isCinemaVideoEnabled && self.canPlayCinemaVideo {
                        self.syncCinemaVideoTime(force: true)
                        self.videoPlayer.play()
                        self.videoPlayer.rate = Float(self.playbackRate)
                    }
                    self.updateNowPlayingInfo()
                    self.onStatusBroadcast?()

                case .failed:
                    self.handleStreamFailure(expectedToken: expectedToken, error: observedItem.error)

                default:
                    break
                }
            }
        }

        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, expectedToken == self.playSessionToken else { return }
                if self.sleepTimerMode == .endOfTrack {
                    self.cancelSleepTimer()
                    self.pause()
                    self.seek(toMs: 0)
                    return
                }
                self.nextTrack()
            }
        }

        itemFailObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self, expectedToken == self.playSessionToken else { return }
                let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self.handleStreamFailure(expectedToken: expectedToken, error: err)
            }
        }

        player.replaceCurrentItem(with: item)
    }

    private func handleStreamFailure(expectedToken: Int, error: Error?) {
        guard expectedToken == playSessionToken else { return }
        if activeCandidateIndex + 1 < activeCandidates.count {
            activeCandidateIndex += 1
            let nextStream = activeCandidates[activeCandidateIndex]
            activeOnlineStreamForCache = nextStream
            playResolvedStream(nextStream, startAtMs: 0, expectedToken: expectedToken)
            return
        }

        if !hasForcedRefreshForTrack, let track = currentTrack, track.source != .local {
            hasForcedRefreshForTrack = true
            Task {
                await CompositeSourceService.shared.invalidateStream(for: track)
                do {
                    let fresh = try await CompositeSourceService.shared.resolveStreamCandidates(
                        for: track,
                        quality: storage.effectiveAudioQuality,
                        customScClientId: storage.settings.customSoundCloudClientId,
                        forceRefresh: true
                    )
                    guard expectedToken == self.playSessionToken else { return }
                    self.activeCandidates = fresh
                    self.activeCandidateIndex = 0
                    if let first = fresh.first {
                        self.activeOnlineStreamForCache = first
                        self.playResolvedStream(first, startAtMs: 0, expectedToken: expectedToken)
                        return
                    }
                } catch {}
                guard expectedToken == self.playSessionToken else { return }
                self.isBuffering = false
                self.isPlaying = false
                self.errorMessage = error?.localizedDescription ?? "Không phát được bài hát này. Thử bài khác nhé."
            }
            return
        }

        isBuffering = false
        isPlaying = false
        errorMessage = error?.localizedDescription ?? "Không phát được luồng âm thanh."
    }

    // MARK: - Synced Cinema Video Engine

    private func syncCinemaVideoState() {
        let shouldShow = isCinemaVideoEnabled && canPlayCinemaVideo
        guard shouldShow, let track = currentTrack else {
            stopCinemaVideo()
            return
        }

        if activeVideoTrackId == track.id && videoPlayer.currentItem != nil {
            syncCinemaVideoTime(force: false)
            if isPlaying {
                videoPlayer.play()
                videoPlayer.rate = Float(playbackRate)
            } else {
                videoPlayer.pause()
            }
            return
        }

        activeVideoTrackId = track.id
        isCinemaVideoLoading = true
        let expectedTid = track.id
        Task {
            do {
                let candidates = try await CompositeSourceService.shared.resolveVideoCandidates(
                    for: track,
                    quality: storage.effectiveAudioQuality
                )
                guard self.currentTrack?.id == expectedTid, self.isCinemaVideoEnabled else { return }
                guard let chosen = candidates.first, let url = URL(string: chosen.streamUrl) else {
                    self.isCinemaVideoLoading = false
                    self.isCinemaVideoEnabled = false
                    self.errorMessage = "Video MP4 chưa khả dụng cho bài này."
                    return
                }
                var opts: [String: Any]? = nil
                if let ua = chosen.requestUserAgent, !ua.isEmpty {
                    opts = ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": ua]]
                }
                let item = AVPlayerItem(asset: AVURLAsset(url: url, options: opts))
                self.videoStatusObservation?.invalidate()
                self.videoStatusObservation = item.observe(\.status, options: [.new]) { [weak self] obs, _ in
                    Task { @MainActor in
                        guard let self, self.currentTrack?.id == expectedTid else { return }
                        if obs.status == .readyToPlay {
                            self.isCinemaVideoLoading = false
                            self.syncCinemaVideoTime(force: true)
                            if self.isPlaying {
                                self.videoPlayer.play()
                                self.videoPlayer.rate = Float(self.playbackRate)
                            }
                        } else if obs.status == .failed {
                            self.isCinemaVideoLoading = false
                        }
                    }
                }
                self.videoPlayer.replaceCurrentItem(with: item)
            } catch {
                guard self.currentTrack?.id == expectedTid else { return }
                self.isCinemaVideoLoading = false
                self.isCinemaVideoEnabled = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func syncCinemaVideoTime(force: Bool) {
        guard isCinemaVideoEnabled && canPlayCinemaVideo, videoPlayer.currentItem != nil else { return }
        let audioSec = Double(positionMs) / 1000.0
        let videoSec = CMTimeGetSeconds(videoPlayer.currentTime())
        if force || !videoSec.isFinite || abs(videoSec - audioSec) > 0.45 {
            videoPlayer.seek(to: CMTime(seconds: max(0, audioSec), preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func stopCinemaVideo() {
        videoStatusObservation?.invalidate()
        videoStatusObservation = nil
        videoPlayer.pause()
        videoPlayer.replaceCurrentItem(with: nil)
        activeVideoTrackId = ""
        isCinemaVideoLoading = false
    }

    private func attachTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let sec = CMTimeGetSeconds(time)
                if sec.isFinite && sec >= 0 {
                    self.positionMs = Int64(sec * 1000)
                }
                if let item = self.player.currentItem {
                    let dSec = CMTimeGetSeconds(item.duration)
                    if dSec.isFinite && dSec > 0 {
                        self.durationMs = Int64(dSec * 1000)
                    }
                }
                if self.isPlaying {
                    self.currentTrackListenedMs += 250
                    if !self.hasCachedCurrentStream,
                       self.currentTrackListenedMs >= 4000,
                       let track = self.currentTrack,
                       let stream = self.activeOnlineStreamForCache {
                        self.hasCachedCurrentStream = true
                        self.mediaCache.cacheStreamInBackground(trackId: track.id, stream: stream)
                    }
                    if self.isCinemaVideoEnabled && self.canPlayCinemaVideo {
                        self.syncCinemaVideoTime(force: false)
                    }
                }
            }
        }
    }

    private func commitCurrentListeningSignal(wasRepeat: Bool) {
        guard let cur = currentTrack, currentTrackListenedMs >= 2000 else { return }
        storage.recordListenOutcome(track: cur, listenedMs: currentTrackListenedMs, wasRepeat: wasRepeat)
        currentTrackListenedMs = 0
    }

    private func persistPlaybackSnapshot() {
        guard let cur = currentTrack else {
            storage.savePlaybackSnapshot(nil)
            return
        }
        storage.savePlaybackSnapshot(LastPlaybackSnapshot(
            currentTrack: cur,
            queue: Array(queue.prefix(60)),
            currentIndex: max(0, currentIndex),
            positionMs: positionMs,
            savedAt: TimeFormatters.nowMs()
        ))
    }

    private func restoreLastSnapshotIfAvailable() {
        guard let snap = storage.state.lastPlayback else { return }
        currentTrack = snap.currentTrack
        queue = snap.queue.isEmpty ? [snap.currentTrack] : snap.queue
        originalQueue = queue
        currentIndex = min(max(0, snap.currentIndex), max(0, queue.count - 1))
        positionMs = max(0, snap.positionMs)
        durationMs = snap.currentTrack.durationMs
        loadArtworkAndAccent(for: snap.currentTrack)
        loadLyrics(for: snap.currentTrack, forceRefresh: false, forceWebFallback: false, excludeKeys: [], excludeHashes: [])
        updateNowPlayingInfo()
    }

    private func loadLyrics(
        for track: Track,
        forceRefresh: Bool,
        forceWebFallback: Bool,
        excludeKeys: [String],
        excludeHashes: [String]
    ) {
        let tid = track.id
        lyricsState = LyricsUiState(trackId: tid, isLoading: true)
        let cached = storage.getLyricsCache(for: tid)
        let cseKey = storage.settings.googleCseApiKey
        let cseCx = storage.settings.googleCseCx
        Task {
            let res = await LrclibService.shared.getLyrics(
                for: track,
                cachedEntry: cached,
                forceRefresh: forceRefresh,
                forceWebFallback: forceWebFallback,
                googleCseApiKey: cseKey,
                googleCseCx: cseCx,
                excludeKeys: excludeKeys,
                excludeHashes: excludeHashes
            )
            if let toSave = res.cacheToSave {
                self.storage.setLyricsCache(toSave)
            }
            guard self.currentTrack?.id == tid else { return }
            self.lyricsState = res.state
        }
    }

    // MARK: - Audio Session, Remote Controls & Artwork

    private func applyAudioVolume() {
        player.volume = isMuted ? 0.0 : Float(volume)
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextTrack() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousTrack() }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(toMs: Int64(posEvent.positionTime * 1000)) }
            return .success
        }
    }

    private func observeSystemAudioNotifications() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
            Task { @MainActor in
                guard let self else { return }
                if type == .began {
                    self.pause()
                } else if type == .ended {
                    let optRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    if AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
                        self.resume()
                    }
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let reasonRaw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
                  reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                self?.pause()
            }
        }
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: Double(max(0, durationMs)) / 1000.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(max(0, positionMs)) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0.0
        ]
        if let art = currentArtwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtworkAndAccent(for track: Track) {
        currentArtwork = nil
        extractedSongAccent = nil
        refreshAccentForCurrentTrack()

        if let offlineCover = offlineManager.localCoverURL(for: track.id),
           let img = UIImage(contentsOfFile: offlineCover.path) {
            currentArtwork = img
            extractedSongAccent = Self.extractAccent(from: img)
            refreshAccentForCurrentTrack()
            updateNowPlayingInfo()
            return
        }

        let urlStr = track.thumbnailUrl
        guard !urlStr.isEmpty, let url = URL(string: urlStr) else { return }
        if let cached = artworkCache[urlStr] {
            currentArtwork = cached
            extractedSongAccent = Self.extractAccent(from: cached)
            refreshAccentForCurrentTrack()
            updateNowPlayingInfo()
            return
        }

        let tid = track.id
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else { return }
            if self.artworkCache.count > 80 { self.artworkCache.removeAll() }
            self.artworkCache[urlStr] = image
            guard self.currentTrack?.id == tid else { return }
            self.currentArtwork = image
            self.extractedSongAccent = Self.extractAccent(from: image)
            self.refreshAccentForCurrentTrack()
            self.updateNowPlayingInfo()
            self.onStatusBroadcast?()
        }
    }

    private func tickSleepTimer() {
        guard case .countdown(let endsAt) = sleepTimerMode else { return }
        let rem = endsAt.timeIntervalSinceNow
        if rem <= 0 {
            cancelSleepTimer()
            pause()
            errorMessage = "Hẹn giờ ngủ đã kết thúc — đã tạm dừng nhạc."
        } else {
            if rem <= 5.0 && !isMuted {
                player.volume = Float(volume * max(0.05, rem / 5.0))
            }
            updateSleepText()
        }
    }

    private func updateSleepText() {
        guard case .countdown(let endsAt) = sleepTimerMode else { return }
        let rem = max(0, Int(endsAt.timeIntervalSinceNow))
        let h = rem / 3600
        let m = (rem % 3600) / 60
        let s = rem % 60
        sleepRemainingText = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    static func colorFromHex(_ raw: String) -> Color? {
        let hex = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard hex.count == 6, let val = UInt64(hex, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xff) / 255.0
        let g = Double((val >> 8) & 0xff) / 255.0
        let b = Double(val & 0xff) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    private static func extractAccent(from image: UIImage) -> (color: Color, hex: String)? {
        let size = CGSize(width: 24, height: 24)
        UIGraphicsBeginImageContextWithOptions(size, true, 1)
        image.draw(in: CGRect(origin: .zero, size: size))
        let scaled = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        guard let cg = scaled?.cgImage,
              let provider = cg.dataProvider,
              let data = provider.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }

        let bpp = cg.bitsPerPixel / 8
        let bpr = cg.bytesPerRow
        var bestWeight = 0.0
        var bestR = 0.20, bestG = 0.78, bestB = 0.48

        for y in 0..<cg.height {
            for x in 0..<cg.width {
                let idx = y * bpr + x * bpp
                let r = Double(bytes[idx]) / 255.0
                let g = Double(bytes[idx + 1]) / 255.0
                let b = Double(bytes[idx + 2]) / 255.0
                let maxC = max(r, g, b)
                let minC = min(r, g, b)
                let sat = maxC > 0 ? (maxC - minC) / maxC : 0
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                if lum < 0.16 || lum > 0.88 { continue }
                let weight = sat * (1.0 - abs(lum - 0.52))
                if weight > bestWeight {
                    bestWeight = weight
                    bestR = r; bestG = g; bestB = b
                }
            }
        }
        guard bestWeight > 0.08 else { return nil }
        let cr = max(bestR, 0.22), cg2 = max(bestG, 0.22), cb = max(bestB, 0.22)
        let hex = String(format: "#%02x%02x%02x", Int(cr * 255), Int(cg2 * 255), Int(cb * 255))
        return (Color(red: cr, green: cg2, blue: cb), hex)
    }
}
