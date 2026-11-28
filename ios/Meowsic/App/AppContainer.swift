import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppContainer: ObservableObject {
    let storage: LocalStorageStore
    let offlineManager: OfflineDownloadManager
    let mediaCache: MediaCacheManager
    let player: PlayerController
    let syncService: FirebaseSyncService
    let obsServer: ObsOverlayServer

    @Published var selectedTab: Int = 0
    @Published var isNowPlayingPresented: Bool = false
    @Published var isPasteLinkPresented: Bool = false
    @Published var showSplash: Bool = true
    @Published var toastMessage: String?
    @Published var discoverTracks: [Track] = []
    @Published var tasteProfile: TasteProfile = TasteProfile()
    @Published var isLoadingDiscover: Bool = false
    @Published var pendingImportPlaylist: SharedPlaylistPayload?
    @Published var pendingFriendPayload: SharedFriendPayload?
    @Published var playlistPickerTrack: Track?
    @Published var activeRadioPreview: RadioMix?

    private var toastDismissTask: Task<Void, Never>?
    private var recoSeed: Int = 0

    private static let radioColors = ["#f4a27e", "#c3a6ff", "#f69ec4", "#88dfb8", "#8cc6fc"]

    init() {
        let storage = LocalStorageStore()
        let offline = OfflineDownloadManager(storage: storage)
        let cache = MediaCacheManager()
        let player = PlayerController(storage: storage, offlineManager: offline, mediaCache: cache)
        let sync = FirebaseSyncService(storage: storage)
        let obs = ObsOverlayServer()

        self.storage = storage
        self.offlineManager = offline
        self.mediaCache = cache
        self.player = player
        self.syncService = sync
        self.obsServer = obs

        obs.stateProvider = { [weak self] in
            guard let self else { return [:] }
            let cur = self.player.currentTrack
            let s = self.storage.settings
            let style = s.obsStyle == "SYNC" ? s.uiThemeStyle.rawValue : s.obsStyle
            return [
                "isPlaying": self.player.isPlaying,
                "title": cur?.title ?? "Chưa phát bài hát",
                "artist": cur?.artist ?? "Meowsic iOS",
                "thumbnailUrl": cur?.thumbnailUrl ?? "",
                "positionMs": self.player.positionMs,
                "durationMs": self.player.durationMs,
                "accentHex": self.player.dynamicAccentHex,
                "style": style,
                "hideWhenPaused": s.obsHideWhenPaused,
                "showRemainingTime": s.obsShowRemainingTime
            ]
        }

        player.onTrackCommitted = { [weak self, weak sync] _ in
            sync?.notifyLocalChange()
            self?.rebuildTasteProfile()
        }
        player.onStatusBroadcast = { [weak self] in
            self?.syncObsServer()
        }

        rebuildTasteProfile()
        syncObsServer()

        Task {
            try? await Task.sleep(nanoseconds: 950_000_000)
            self.showSplash = false
        }
        Task {
            await refreshLocalTracks()
            await loadDiscoverIfNeeded()
        }
    }

    func showToast(_ message: String) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                self.toastMessage = nil
            }
        }
    }

    func syncObsServer() {
        let enabled = storage.settings.obsEnabled && PremiumService.isPremiumActive(storage.settings)
        obsServer.syncRunningState(enabled: enabled)
    }

    func rebuildTasteProfile() {
        tasteProfile = RecommendationService.buildTasteProfile(
            likedTracks: storage.activeLikedTracks,
            historyTracks: storage.activeHistoryTracks,
            playlists: storage.activePlaylists,
            playlistTracksProvider: { storage.tracks(inPlaylist: $0) },
            signals: storage.activeSignals,
            transitions: storage.activeTransitions
        )
    }

    func refreshLocalTracks() async {
        let scanned = await LocalFilesService.scanLocalTracks()
        storage.replaceLocalTracks(scanned)
    }

    func importLocalFiles(urls: [URL]) async {
        let imported = await LocalFilesService.importAudioFiles(from: urls)
        await refreshLocalTracks()
        if imported.isEmpty {
            showToast("Không có file nhạc hợp lệ được nhập.")
        } else {
            showToast("Đã nhập \(imported.count) bài nhạc vào máy.")
        }
    }

    func loadDiscoverIfNeeded(force: Bool = false) async {
        if !force && !discoverTracks.isEmpty { return }
        if isLoadingDiscover { return }
        isLoadingDiscover = true
        defer { isLoadingDiscover = false }

        rebuildTasteProfile()
        recoSeed += 1
        let queries = RecommendationService.buildDiscoveryQueries(profile: tasteProfile, seed: recoSeed)
        let customSc = storage.settings.customSoundCloudClientId

        var collected: [Track] = []
        await withTaskGroup(of: [Track].self) { group in
            for q in queries.prefix(3) {
                group.addTask {
                    (try? await CompositeSourceService.shared.search(
                        query: q,
                        filter: .all,
                        pageToken: nil,
                        localTracks: [],
                        customScClientId: customSc
                    ))?.tracks ?? []
                }
            }
            for seed in tasteProfile.seedTracks.prefix(2) {
                group.addTask {
                    await CompositeSourceService.shared.fetchRelatedTracks(for: seed, customScClientId: customSc)
                }
            }
            for await batch in group {
                collected.append(contentsOf: batch)
            }
        }

        let ranked = RecommendationService.rankAndMixRecommendations(
            candidates: collected,
            profile: tasteProfile,
            playedIds: Set(storage.activeHistoryTracks.map(\.id)),
            likedIds: storage.activeLikedIds,
            maxDurationMs: RecommendationService.maxSingleTrackDurationMs,
            limit: 24
        )
        if !ranked.isEmpty {
            discoverTracks = ranked
        } else if !collected.isEmpty {
            discoverTracks = Array(collected.prefix(20))
        }
    }

    func toggleLike(_ track: Track) {
        let liked = storage.toggleLike(track)
        syncService.notifyLocalChange()
        rebuildTasteProfile()
        showToast(liked ? "Đã thêm vào Yêu thích" : "Đã bỏ khỏi Yêu thích")
    }

    func createPlaylist(name: String, initialTrack: Track? = nil) {
        let pl = storage.createPlaylist(name: name)
        if let initialTrack {
            storage.addTrack(initialTrack, toPlaylist: pl.id)
        }
        syncService.notifyLocalChange()
        showToast("Đã tạo playlist \"\(pl.name)\"")
    }

    func renamePlaylist(id: String, name: String) {
        storage.renamePlaylist(id: id, name: name)
        syncService.notifyLocalChange()
    }

    func deletePlaylist(id: String) {
        storage.deletePlaylist(id: id)
        syncService.notifyLocalChange()
        showToast("Đã xóa playlist")
    }

    func addTrack(_ track: Track, toPlaylist playlistId: String) {
        storage.addTrack(track, toPlaylist: playlistId)
        syncService.notifyLocalChange()
        showToast("Đã thêm vào playlist")
    }

    func removePlaylistEntry(entryId: String) {
        storage.removePlaylistEntry(entryId: entryId)
        syncService.notifyLocalChange()
    }

    func movePlaylistTrack(playlistId: String, fromOffsets: IndexSet, toOffset: Int) {
        storage.movePlaylistTrack(playlistId: playlistId, fromOffsets: fromOffsets, toOffset: toOffset)
        syncService.notifyLocalChange()
    }

    func buildRadioMixes() -> [RadioMix] {
        let pool = storage.activeLikedTracks + storage.activeHistoryTracks + discoverTracks
        var seenSeeds = Set<String>()
        var seeds: [Track] = []
        for t in pool where t.source != .local {
            if seenSeeds.insert(t.id).inserted {
                seeds.append(t)
                if seeds.count >= 6 { break }
            }
        }
        let thumbsPool = pool.map(\.thumbnailUrl).filter { !$0.isEmpty }
        return seeds.enumerated().map { idx, seed in
            let artists = RecommendationService.splitArtists(title: seed.title, artist: seed.artist)
            let artistName = artists.first?.name ?? seed.artist
            let title = idx == 0 ? "Mix theo gu của bạn" : "Đài phát \(artistName)"
            let t0 = seed.thumbnailUrl
            let t1 = thumbsPool.indices.contains((idx + 1) % max(1, thumbsPool.count)) ? thumbsPool[(idx + 1) % max(1, thumbsPool.count)] : t0
            let t2 = thumbsPool.indices.contains((idx + 2) % max(1, thumbsPool.count)) ? thumbsPool[(idx + 2) % max(1, thumbsPool.count)] : t0
            return RadioMix(
                id: "radio_\(seed.id)",
                title: title,
                subtitle: seed.title,
                seedTrack: seed,
                query: "\(artistName) nhạc hay",
                tracks: [seed],
                thumbs: [t0, t1, t2],
                bgHex: Self.radioColors[idx % Self.radioColors.count]
            )
        }
    }

    func startRadioMix(_ mix: RadioMix, shuffled: Bool = false) {
        showToast("Đang tạo danh sách Radio...")
        Task {
            let related = await CompositeSourceService.shared.fetchRelatedTracks(
                for: mix.seedTrack,
                customScClientId: storage.settings.customSoundCloudClientId
            )
            let searched = (try? await CompositeSourceService.shared.search(
                query: mix.query,
                filter: .all,
                customScClientId: storage.settings.customSoundCloudClientId
            ))?.tracks ?? []
            var queue = RecommendationService.rankAndMixRecommendations(
                candidates: [mix.seedTrack] + related + searched,
                profile: tasteProfile,
                playedIds: [],
                likedIds: storage.activeLikedIds,
                maxDurationMs: RecommendationService.maxSingleTrackDurationMs,
                limit: 22,
                seedTrack: mix.seedTrack
            )
            if !queue.contains(where: { $0.id == mix.seedTrack.id }) {
                queue.insert(mix.seedTrack, at: 0)
            }
            if shuffled {
                queue.shuffle()
            }
            if let first = queue.first {
                player.playTrack(first, inQueue: queue)
                isNowPlayingPresented = true
            }
        }
    }

    func startDailyMix(_ cluster: DailyMixCluster) {
        showToast("Đang tạo \(cluster.title)...")
        Task {
            var candidates: [Track] = []
            if let seed = cluster.seedTrack {
                candidates.append(contentsOf: await CompositeSourceService.shared.fetchRelatedTracks(
                    for: seed,
                    customScClientId: storage.settings.customSoundCloudClientId
                ))
            }
            let searched = (try? await CompositeSourceService.shared.search(
                query: cluster.query,
                filter: .all,
                customScClientId: storage.settings.customSoundCloudClientId
            ))?.tracks ?? []
            candidates.append(contentsOf: searched)
            let mix = RecommendationService.rankAndMixRecommendations(
                candidates: candidates,
                profile: tasteProfile,
                playedIds: [],
                likedIds: storage.activeLikedIds,
                maxDurationMs: RecommendationService.maxSingleTrackDurationMs,
                limit: 24,
                seedTrack: cluster.seedTrack
            )
            if let first = mix.first {
                player.playTrack(first, inQueue: mix)
                isNowPlayingPresented = true
            } else if let seed = cluster.seedTrack {
                player.playTrack(seed, inQueue: [seed])
                isNowPlayingPresented = true
            }
        }
    }

    func redeemPremiumCode(_ rawCode: String) async -> Result<String, Error> {
        let res = PremiumService.validateActivationInput(rawCode)
        guard res.valid else {
            let reasonMsg: String
            switch res.reason {
            case "EXPIRED": reasonMsg = "Khóa bản quyền đã hết hạn."
            case "REVOKED": reasonMsg = "Khóa bản quyền này đã bị thu hồi."
            case "INVALID_SIGNATURE": reasonMsg = "Chữ ký Ed25519 không hợp lệ."
            default: reasonMsg = "Mã kích hoạt không đúng. Kiểm tra lại ký tự nhé."
            }
            return .failure(NSError(domain: "Premium", code: 400, userInfo: [NSLocalizedDescriptionKey: reasonMsg]))
        }

        if !res.reusable && !res.claimId.isEmpty {
            if storage.isClaimRedeemedLocally(res.claimId) {
                return .failure(NSError(domain: "Premium", code: 409, userInfo: [NSLocalizedDescriptionKey: "Mã này đã được kích hoạt trên thiết bị."]))
            }
            let remoteOk = await PremiumService.checkAndClaimRemote(
                claimId: res.claimId,
                masked: res.masked,
                tier: res.tier,
                deviceId: storage.deviceId,
                uid: storage.activeUserId,
                config: syncService.config
            )
            guard remoteOk else {
                return .failure(NSError(domain: "Premium", code: 409, userInfo: [NSLocalizedDescriptionKey: "Mã kích hoạt này đã được người khác sử dụng."]))
            }
            storage.markClaimRedeemed(res.claimId)
        }

        storage.updateSettings { s in
            s.premiumUnlocked = true
            s.premiumCodeMasked = res.masked
            s.premiumActivatedAt = TimeFormatters.nowMs()
            s.premiumExpiresAt = res.expiresAt
            s.premiumKeyId = res.keyId
            s.premiumTier = res.tier
            if res.isDevCode { s.devModeUnlocked = true }
        }
        syncService.notifyLocalChange()
        syncObsServer()
        return .success(res.isDevCode ? "Đã bật chế độ Nhà phát triển (DEV ROOT)" : "Đã kích hoạt Meowsic ✦ PRE!")
    }

    func applyUiPreset(_ preset: UiStudioPreset) {
        if preset.premiumOnly && !PremiumService.isPremiumActive(storage.settings) {
            showToast("Mẫu giao diện này dành cho Meowsic ✦ PRE.")
            return
        }
        storage.updateSettings { s in
            s.uiThemeStyle = preset.themeStyle
            var nextCustom = preset.custom
            nextCustom.customBackgroundFileName = s.uiCustom.customBackgroundFileName
            s.uiCustom = nextCustom
        }
        player.refreshAccentForCurrentTrack()
        syncService.notifyLocalChange()
        showToast("Đã áp dụng mẫu \"\(preset.label)\"")
    }

    func handleIncomingInput(_ raw: String) async {
        do {
            let resolved = try await CompositeSourceService.shared.resolveInput(
                raw,
                customScClientId: storage.settings.customSoundCloudClientId
            )
            switch resolved {
            case .track(let track):
                storage.saveTrack(track)
                player.playTrack(track, inQueue: [track])
                isNowPlayingPresented = true
                showToast("Đang phát: \(track.title)")

            case .playlist(let payload):
                pendingImportPlaylist = payload

            case .friend(let friend):
                storage.addOrUpdateFriend(friend)
                pendingFriendPayload = friend
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func importSharedPlaylist(_ payload: SharedPlaylistPayload) {
        let pl = storage.createPlaylist(name: payload.name)
        for t in payload.tracks {
            storage.addTrack(t, toPlaylist: pl.id)
        }
        syncService.notifyLocalChange()
        pendingImportPlaylist = nil
        selectedTab = 2
        showToast("Đã lưu playlist \"\(pl.name)\" (\(payload.tracks.count) bài)")
    }

    func savePickedImageToCovers(_ image: UIImage, prefix: String, maxPixel: CGFloat = 1080) -> String? {
        let scale = min(1.0, maxPixel / max(image.size.width, image.size.height))
        let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        UIGraphicsBeginImageContextWithOptions(targetSize, false, 1.0)
        image.draw(in: CGRect(origin: .zero, size: targetSize))
        let resized = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        guard let data = resized?.jpegData(compressionQuality: 0.85) else { return nil }
        let fileName = "\(prefix)_\(UUID().uuidString.prefix(8)).jpg"
        let dest = LocalStorageStore.coversDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: dest, options: [.atomic])
            return fileName
        } catch {
            return nil
        }
    }

    func encodeAvatarDataUri(_ image: UIImage) -> String? {
        let side: CGFloat = 220
        UIGraphicsBeginImageContextWithOptions(CGSize(width: side, height: side), true, 1.0)
        let aspect = max(side / image.size.width, side / image.size.height)
        let w = image.size.width * aspect
        let h = image.size.height * aspect
        image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        let squared = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        guard let img = squared else { return nil }
        for quality in [0.75, 0.55, 0.35] {
            if let data = img.jpegData(compressionQuality: quality) {
                let b64 = "data:image/jpeg;base64,\(data.base64EncodedString())"
                if b64.count <= 40_000 { return b64 }
            }
        }
        return nil
    }
}
