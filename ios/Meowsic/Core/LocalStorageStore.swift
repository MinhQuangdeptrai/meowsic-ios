import Foundation
import UIKit

@MainActor
final class LocalStorageStore: ObservableObject {
    nonisolated static let guestUserId = "guest"
    private static let maxHistoryItems = 200

    struct PersistedState: Codable {
        var schemaVersion: Int = 2
        var deviceId: String = UUID().uuidString.lowercased()
        var activeUserId: String = LocalStorageStore.guestUserId
        var guestMergeAskedUids: [String] = []
        var tracks: [String: Track] = [:]
        var profiles: [String: UserProfile] = [:]
        var playlists: [PlaylistRecord] = []
        var playlistTracks: [PlaylistTrackRecord] = []
        var likesByUser: [String: [LikedTrackRecord]] = [:]
        var historyByUser: [String: [HistoryRecord]] = [:]
        var friendsByUser: [String: [FriendRecord]] = [:]
        var signalsByUser: [String: [String: ListeningSignalRecord]] = [:]
        var transitionsByUser: [String: [String: ArtistTransitionRecord]] = [:]
        var lastArtistByUser: [String: String] = [:]
        var offlineDownloads: [String: OfflineDownloadRecord] = [:]
        var lyricsCache: [String: CachedLyricsEntry] = [:]
        var redeemedClaims: [String: Int64] = [:]
        var lastPlayback: LastPlaybackSnapshot? = nil
        var settings: AppSettings = AppSettings()

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 2
            deviceId = (try? c.decodeIfPresent(String.self, forKey: .deviceId)) ?? UUID().uuidString.lowercased()
            activeUserId = (try? c.decodeIfPresent(String.self, forKey: .activeUserId)) ?? LocalStorageStore.guestUserId
            guestMergeAskedUids = (try? c.decodeIfPresent([String].self, forKey: .guestMergeAskedUids)) ?? []
            tracks = (try? c.decodeIfPresent([String: Track].self, forKey: .tracks)) ?? [:]
            profiles = (try? c.decodeIfPresent([String: UserProfile].self, forKey: .profiles)) ?? [:]
            playlists = (try? c.decodeIfPresent([PlaylistRecord].self, forKey: .playlists)) ?? []
            playlistTracks = (try? c.decodeIfPresent([PlaylistTrackRecord].self, forKey: .playlistTracks)) ?? []
            likesByUser = (try? c.decodeIfPresent([String: [LikedTrackRecord]].self, forKey: .likesByUser)) ?? [:]
            historyByUser = (try? c.decodeIfPresent([String: [HistoryRecord]].self, forKey: .historyByUser)) ?? [:]
            friendsByUser = (try? c.decodeIfPresent([String: [FriendRecord]].self, forKey: .friendsByUser)) ?? [:]
            signalsByUser = (try? c.decodeIfPresent([String: [String: ListeningSignalRecord]].self, forKey: .signalsByUser)) ?? [:]
            transitionsByUser = (try? c.decodeIfPresent([String: [String: ArtistTransitionRecord]].self, forKey: .transitionsByUser)) ?? [:]
            lastArtistByUser = (try? c.decodeIfPresent([String: String].self, forKey: .lastArtistByUser)) ?? [:]
            offlineDownloads = (try? c.decodeIfPresent([String: OfflineDownloadRecord].self, forKey: .offlineDownloads)) ?? [:]
            lyricsCache = (try? c.decodeIfPresent([String: CachedLyricsEntry].self, forKey: .lyricsCache)) ?? [:]
            redeemedClaims = (try? c.decodeIfPresent([String: Int64].self, forKey: .redeemedClaims)) ?? [:]
            lastPlayback = try? c.decodeIfPresent(LastPlaybackSnapshot.self, forKey: .lastPlayback)
            settings = (try? c.decodeIfPresent(AppSettings.self, forKey: .settings)) ?? AppSettings()
        }
    }

    @Published private(set) var state: PersistedState

    private let stateFileURL: URL
    private var saveWorkItem: DispatchWorkItem?

    static var coversDirectory: URL {
        let dir = LocalFilesService.documentsDirectory.appendingPathComponent("Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init(stateFileURL: URL? = nil) {
        let fm = FileManager.default
        if let customURL = stateFileURL {
            self.stateFileURL = customURL
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first!
            let dir = appSupport.appendingPathComponent("Meowsic", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            self.stateFileURL = dir.appendingPathComponent("meowsic_state_v1.json")
        }

        if let data = try? Data(contentsOf: self.stateFileURL),
           let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) {
            self.state = decoded
        } else {
            self.state = PersistedState()
        }

        if self.state.deviceId.isEmpty {
            self.state.deviceId = UUID().uuidString.lowercased()
        }
        if self.state.settings.deviceId.isEmpty {
            self.state.settings.deviceId = self.state.deviceId
        }
        ensureProfileExists(for: self.state.activeUserId)

        NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.flushImmediately()
            }
        }
    }

    var activeUserId: String { state.activeUserId }
    var deviceId: String { state.deviceId }
    var settings: AppSettings { state.settings }
    var effectiveAudioQuality: AudioQuality {
        state.settings.dataSaverEnabled ? .dataSaver : state.settings.audioQuality
    }

    var activeProfile: UserProfile {
        if let p = state.profiles[state.activeUserId] {
            return p
        }
        return makeDefaultProfile(for: state.activeUserId)
    }

    var activeLikedTracks: [Track] {
        let records = (state.likesByUser[state.activeUserId] ?? [])
            .filter { !$0.deleted }
            .sorted { $0.likedAt > $1.likedAt }
        return records.compactMap { state.tracks[$0.trackId] }
    }

    var activeLikedIds: Set<String> {
        Set((state.likesByUser[state.activeUserId] ?? []).filter { !$0.deleted }.map(\.trackId))
    }

    var activePlaylists: [PlaylistRecord] {
        state.playlists
            .filter { $0.userId == state.activeUserId && !$0.deleted }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var activeHistoryTracks: [Track] {
        let records = (state.historyByUser[state.activeUserId] ?? [])
            .filter { !$0.deleted }
            .sorted { $0.playedAt > $1.playedAt }
        var seen = Set<String>()
        var result: [Track] = []
        for rec in records {
            guard !seen.contains(rec.trackId), let t = state.tracks[rec.trackId] else { continue }
            seen.insert(rec.trackId)
            result.append(t)
        }
        return result
    }

    var activeFriends: [FriendRecord] {
        (state.friendsByUser[state.activeUserId] ?? []).sorted { $0.addedAt > $1.addedAt }
    }

    var activeSignals: [ListeningSignalRecord] {
        Array((state.signalsByUser[state.activeUserId] ?? [:]).values)
    }

    var activeTransitions: [ArtistTransitionRecord] {
        Array((state.transitionsByUser[state.activeUserId] ?? [:]).values)
    }

    var allOfflineDownloads: [OfflineDownloadRecord] {
        state.offlineDownloads.values.sorted { $0.downloadedAt > $1.downloadedAt }
    }

    var completedOfflineDownloads: [OfflineDownloadRecord] {
        state.offlineDownloads.values
            .filter { $0.status == .completed }
            .sorted { $0.downloadedAt > $1.downloadedAt }
    }

    func track(for id: String) -> Track? {
        state.tracks[id]
    }

    func tracks(inPlaylist playlistId: String) -> [Track] {
        entries(inPlaylist: playlistId).compactMap { state.tracks[$0.trackId] }
    }

    func entries(inPlaylist playlistId: String) -> [PlaylistTrackRecord] {
        state.playlistTracks
            .filter { $0.playlistId == playlistId && !$0.deleted }
            .sorted {
                if $0.position != $1.position { return $0.position < $1.position }
                return $0.addedAt < $1.addedAt
            }
    }

    func isLiked(_ trackId: String) -> Bool {
        (state.likesByUser[state.activeUserId] ?? []).contains { $0.trackId == trackId && !$0.deleted }
    }

    func saveTrack(_ track: Track) {
        if let existing = state.tracks[track.id] {
            var merged = track
            if merged.thumbnailUrl.isEmpty { merged.thumbnailUrl = existing.thumbnailUrl }
            if merged.durationMs <= 0 { merged.durationMs = existing.durationMs }
            if merged.localFileName == nil { merged.localFileName = existing.localFileName }
            if merged.recoReason == nil { merged.recoReason = existing.recoReason }
            state.tracks[track.id] = merged
        } else {
            state.tracks[track.id] = track
        }
        scheduleSave()
    }

    @discardableResult
    func toggleLike(_ track: Track) -> Bool {
        saveTrack(track)
        let uid = state.activeUserId
        let now = TimeFormatters.nowMs()
        let isSynced = uid != Self.guestUserId
        var list = state.likesByUser[uid] ?? []
        let syncId = SyncConflictResolver.buildFavoriteDocId(source: track.source, sourceId: track.sourceId)
            ?? UUID().uuidString.lowercased()

        let liked: Bool
        if let idx = list.firstIndex(where: { $0.trackId == track.id }) {
            list[idx].deleted.toggle()
            if !list[idx].deleted {
                list[idx].likedAt = now
            }
            if list[idx].syncId.isEmpty {
                list[idx].syncId = syncId
            }
            list[idx].editedAt = now
            list[idx].updatedAt = now
            list[idx].deviceId = state.deviceId
            list[idx].pendingSync = isSynced
            liked = !list[idx].deleted
        } else {
            let entry = LikedTrackRecord(
                trackId: track.id,
                syncId: syncId,
                userId: uid,
                likedAt: now,
                editedAt: now,
                updatedAt: now,
                deleted: false,
                schemaVersion: SyncConflictResolver.schemaVersion,
                deviceId: state.deviceId,
                pendingSync: isSynced
            )
            list.insert(entry, at: 0)
            liked = true
        }
        state.likesByUser[uid] = list
        scheduleSave()
        return liked
    }

    @discardableResult
    func createPlaylist(name: String) -> PlaylistRecord {
        let uid = state.activeUserId
        let now = TimeFormatters.nowMs()
        let isSynced = uid != Self.guestUserId
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = PlaylistRecord(
            id: UUID().uuidString.lowercased(),
            userId: uid,
            name: cleanName.isEmpty ? "Playlist mới" : String(cleanName.prefix(200)),
            coverFileName: nil,
            createdAt: now,
            editedAt: now,
            updatedAt: now,
            deleted: false,
            schemaVersion: SyncConflictResolver.schemaVersion,
            deviceId: state.deviceId,
            pendingSync: isSynced
        )
        state.playlists.insert(record, at: 0)
        scheduleSave()
        return record
    }

    func renamePlaylist(id: String, name: String) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty,
              let idx = state.playlists.firstIndex(where: { $0.id == id && $0.userId == state.activeUserId }) else { return }
        let now = TimeFormatters.nowMs()
        state.playlists[idx].name = String(cleanName.prefix(200))
        state.playlists[idx].editedAt = now
        state.playlists[idx].updatedAt = now
        state.playlists[idx].deviceId = state.deviceId
        state.playlists[idx].pendingSync = state.activeUserId != Self.guestUserId
        scheduleSave()
    }

    func setPlaylistCover(playlistId: String, fileName: String?) {
        guard let idx = state.playlists.firstIndex(where: { $0.id == playlistId && $0.userId == state.activeUserId }) else { return }
        state.playlists[idx].coverFileName = fileName
        scheduleSave()
    }

    func deletePlaylist(id: String) {
        let now = TimeFormatters.nowMs()
        let isSynced = state.activeUserId != Self.guestUserId
        if let idx = state.playlists.firstIndex(where: { $0.id == id && $0.userId == state.activeUserId }) {
            state.playlists[idx].deleted = true
            state.playlists[idx].editedAt = now
            state.playlists[idx].updatedAt = now
            state.playlists[idx].deviceId = state.deviceId
            state.playlists[idx].pendingSync = isSynced
        }
        for i in state.playlistTracks.indices where state.playlistTracks[i].playlistId == id && !state.playlistTracks[i].deleted {
            state.playlistTracks[i].deleted = true
            state.playlistTracks[i].editedAt = now
            state.playlistTracks[i].updatedAt = now
            state.playlistTracks[i].deviceId = state.deviceId
            state.playlistTracks[i].pendingSync = isSynced
        }
        scheduleSave()
    }

    func addTrack(_ track: Track, toPlaylist playlistId: String) {
        saveTrack(track)
        let now = TimeFormatters.nowMs()
        let isSynced = state.activeUserId != Self.guestUserId

        if let existingIdx = state.playlistTracks.firstIndex(where: {
            $0.playlistId == playlistId && $0.trackId == track.id
        }) {
            if !state.playlistTracks[existingIdx].deleted {
                return
            }
            let maxPos = entries(inPlaylist: playlistId).last?.position
            state.playlistTracks[existingIdx].deleted = false
            state.playlistTracks[existingIdx].position = SyncConflictResolver.computeInsertPosition(prevPos: maxPos, nextPos: nil)
            state.playlistTracks[existingIdx].addedAt = now
            state.playlistTracks[existingIdx].editedAt = now
            state.playlistTracks[existingIdx].updatedAt = now
            state.playlistTracks[existingIdx].deviceId = state.deviceId
            state.playlistTracks[existingIdx].pendingSync = isSynced
            scheduleSave()
            return
        }

        let maxPos = entries(inPlaylist: playlistId).last?.position
        let entry = PlaylistTrackRecord(
            id: UUID().uuidString.lowercased(),
            playlistId: playlistId,
            trackId: track.id,
            position: SyncConflictResolver.computeInsertPosition(prevPos: maxPos, nextPos: nil),
            addedAt: now,
            editedAt: now,
            updatedAt: now,
            deleted: false,
            schemaVersion: SyncConflictResolver.schemaVersion,
            deviceId: state.deviceId,
            pendingSync: isSynced
        )
        state.playlistTracks.append(entry)
        scheduleSave()
    }

    func removePlaylistEntry(entryId: String) {
        guard let idx = state.playlistTracks.firstIndex(where: { $0.id == entryId }) else { return }
        let now = TimeFormatters.nowMs()
        state.playlistTracks[idx].deleted = true
        state.playlistTracks[idx].editedAt = now
        state.playlistTracks[idx].updatedAt = now
        state.playlistTracks[idx].deviceId = state.deviceId
        state.playlistTracks[idx].pendingSync = state.activeUserId != Self.guestUserId
        scheduleSave()
    }

    func movePlaylistTrack(playlistId: String, fromOffsets: IndexSet, toOffset: Int) {
        var ordered = entries(inPlaylist: playlistId)
        ordered.move(fromOffsets: fromOffsets, toOffset: toOffset)
        let now = TimeFormatters.nowMs()
        let isSynced = state.activeUserId != Self.guestUserId
        for (i, item) in ordered.enumerated() {
            let newPos = Double(i + 1) * 1000.0
            if let idx = state.playlistTracks.firstIndex(where: { $0.id == item.id }),
               state.playlistTracks[idx].position != newPos {
                state.playlistTracks[idx].position = newPos
                state.playlistTracks[idx].editedAt = now
                state.playlistTracks[idx].updatedAt = now
                state.playlistTracks[idx].deviceId = state.deviceId
                state.playlistTracks[idx].pendingSync = isSynced
            }
        }
        scheduleSave()
    }

    func recordHistory(_ track: Track) {
        saveTrack(track)
        let uid = state.activeUserId
        let now = TimeFormatters.nowMs()
        let isSynced = uid != Self.guestUserId
        var list = state.historyByUser[uid] ?? []

        if let idx = list.firstIndex(where: { $0.trackId == track.id && !$0.deleted }) {
            list[idx].playedAt = now
            list[idx].editedAt = now
            list[idx].updatedAt = now
            list[idx].deviceId = state.deviceId
            list[idx].pendingSync = isSynced
            let updated = list.remove(at: idx)
            list.insert(updated, at: 0)
        } else {
            let rec = HistoryRecord(
                id: UUID().uuidString.lowercased(),
                trackId: track.id,
                userId: uid,
                playedAt: now,
                editedAt: now,
                updatedAt: now,
                deleted: false,
                schemaVersion: SyncConflictResolver.schemaVersion,
                deviceId: state.deviceId,
                pendingSync: isSynced
            )
            list.insert(rec, at: 0)
        }

        var activeSeen = 0
        for i in list.indices where !list[i].deleted {
            activeSeen += 1
            if activeSeen > Self.maxHistoryItems {
                list[i].deleted = true
                list[i].editedAt = now
                list[i].updatedAt = now
                list[i].deviceId = state.deviceId
                list[i].pendingSync = isSynced
            }
        }
        state.historyByUser[uid] = list
        scheduleSave()
    }

    func clearHistory() {
        let uid = state.activeUserId
        let now = TimeFormatters.nowMs()
        if uid == Self.guestUserId {
            state.historyByUser[uid] = []
        } else {
            var list = state.historyByUser[uid] ?? []
            for i in list.indices where !list[i].deleted {
                list[i].deleted = true
                list[i].editedAt = now
                list[i].updatedAt = now
                list[i].deviceId = state.deviceId
                list[i].pendingSync = true
            }
            state.historyByUser[uid] = list
        }
        scheduleSave()
    }

    func recordListenOutcome(track: Track, listenedMs: Int64, wasRepeat: Bool) {
        let outcome = RecommendationService.classifyListenOutcome(
            listenedMs: listenedMs,
            durationMs: track.durationMs,
            wasRepeat: wasRepeat
        )
        let uid = state.activeUserId
        let now = TimeFormatters.nowMs()
        let aKey = RecommendationService.artistKeyOf(title: track.title, artist: track.artist)
        var userSignals = state.signalsByUser[uid] ?? [:]

        var sig = userSignals[track.id] ?? ListeningSignalRecord(
            trackId: track.id,
            title: track.title,
            artist: track.artist,
            artistKey: aKey,
            source: track.source,
            durationMs: track.durationMs,
            playCount: 0,
            completeCount: 0,
            repeatCount: 0,
            lateSkipCount: 0,
            midSkipCount: 0,
            earlySkipCount: 0,
            lastPlayedAt: now
        )
        sig.playCount += 1
        sig.lastPlayedAt = now
        if sig.artistKey.isEmpty { sig.artistKey = aKey }

        switch outcome {
        case .completed: sig.completeCount += 1
        case .repeated: sig.repeatCount += 1
        case .lateSkip: sig.lateSkipCount += 1
        case .midSkip: sig.midSkipCount += 1
        case .earlySkip: sig.earlySkipCount += 1
        }
        userSignals[track.id] = sig
        if userSignals.count > 400 {
            let sorted = userSignals.values.sorted { $0.lastPlayedAt > $1.lastPlayedAt }.prefix(320)
            userSignals = Dictionary(uniqueKeysWithValues: sorted.map { ($0.trackId, $0) })
        }
        state.signalsByUser[uid] = userSignals

        if !aKey.isEmpty {
            if let prevArtist = state.lastArtistByUser[uid], !prevArtist.isEmpty, prevArtist != aKey {
                let edgeKey = "\(prevArtist)->\(aKey)"
                var trans = state.transitionsByUser[uid] ?? [:]
                var rec = trans[edgeKey] ?? ArtistTransitionRecord(fromArtistKey: prevArtist, toArtistKey: aKey, count: 0, updatedAt: now)
                rec.count += 1
                rec.updatedAt = now
                trans[edgeKey] = rec
                state.transitionsByUser[uid] = trans
            }
            state.lastArtistByUser[uid] = aKey
        }
        scheduleSave()
    }

    // MARK: - Profile & Friends

    func updateProfileDisplayName(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let uid = state.activeUserId
        var prof = activeProfile
        let now = TimeFormatters.nowMs()
        prof.displayName = String(clean.prefix(120))
        prof.editedAt = now
        prof.updatedAt = now
        prof.deviceId = state.deviceId
        prof.pendingSync = uid != Self.guestUserId
        state.profiles[uid] = prof
        scheduleSave()
    }

    func updateProfileAvatar(_ avatarDataOrUrl: String) {
        let uid = state.activeUserId
        var prof = activeProfile
        let now = TimeFormatters.nowMs()
        prof.avatar = avatarDataOrUrl
        prof.editedAt = now
        prof.updatedAt = now
        prof.deviceId = state.deviceId
        prof.pendingSync = uid != Self.guestUserId
        state.profiles[uid] = prof
        scheduleSave()
    }

    func addOrUpdateFriend(_ payload: SharedFriendPayload) {
        let uid = state.activeUserId
        var list = state.friendsByUser[uid] ?? []
        let rec = FriendRecord(
            userId: payload.userId,
            email: payload.email,
            displayName: payload.displayName,
            avatarUrl: payload.avatarUrl,
            playlists: payload.playlists,
            addedAt: TimeFormatters.nowMs()
        )
        if let idx = list.firstIndex(where: { $0.userId == payload.userId || (!payload.email.isEmpty && $0.email.caseInsensitiveCompare(payload.email) == .orderedSame) }) {
            list[idx] = rec
        } else {
            list.insert(rec, at: 0)
        }
        state.friendsByUser[uid] = list
        scheduleSave()
    }

    func removeFriend(userId: String) {
        let uid = state.activeUserId
        var list = state.friendsByUser[uid] ?? []
        list.removeAll { $0.userId == userId }
        state.friendsByUser[uid] = list
        scheduleSave()
    }

    // MARK: - Settings, Playback Snapshot & Caches

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        mutate(&state.settings)
        let now = TimeFormatters.nowMs()
        state.settings.editedAt = now
        state.settings.deviceId = state.deviceId
        state.settings.pendingSync = state.activeUserId != Self.guestUserId
        scheduleSave()
    }

    func lyricOffsetMs(for trackId: String) -> Int {
        state.settings.lyricsOffsetsMs[trackId] ?? 0
    }

    func setLyricOffset(trackId: String, offsetMs: Int) {
        let clamped = max(-5000, min(5000, offsetMs))
        updateSettings { s in
            if clamped == 0 {
                s.lyricsOffsetsMs.removeValue(forKey: trackId)
            } else {
                s.lyricsOffsetsMs[trackId] = clamped
            }
        }
    }

    func getLyricsCache(for trackId: String) -> CachedLyricsEntry? {
        state.lyricsCache[trackId]
    }

    func setLyricsCache(_ entry: CachedLyricsEntry) {
        state.lyricsCache[entry.trackId] = entry
        scheduleSave()
    }

    func setOfflineDownload(_ record: OfflineDownloadRecord) {
        state.offlineDownloads[record.trackId] = record
        scheduleSave()
    }

    func removeOfflineDownload(trackId: String) {
        state.offlineDownloads.removeValue(forKey: trackId)
        scheduleSave()
    }

    func offlineDownload(for trackId: String) -> OfflineDownloadRecord? {
        state.offlineDownloads[trackId]
    }

    func savePlaybackSnapshot(_ snapshot: LastPlaybackSnapshot?) {
        state.lastPlayback = snapshot
        scheduleSave()
    }

    func markClaimRedeemed(_ claimId: String) {
        state.redeemedClaims[claimId] = TimeFormatters.nowMs()
        scheduleSave()
    }

    func isClaimRedeemedLocally(_ claimId: String) -> Bool {
        state.redeemedClaims[claimId] != nil
    }

    func replaceLocalTracks(_ localTracks: [Track]) {
        let newIds = Set(localTracks.map(\.id))
        for (id, track) in state.tracks where track.source == .local && !newIds.contains(id) {
            state.tracks.removeValue(forKey: id)
        }
        for t in localTracks {
            state.tracks[t.id] = t
        }
        scheduleSave()
    }

    var localTracks: [Track] {
        state.tracks.values
            .filter { $0.source == .local }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    // MARK: - Auth & Account Management (SYNC_CONTRACT Rule 4 & 7)

    func signInAccount(uid: String, email: String, displayName: String, avatarUrl: String) -> Bool {
        let now = TimeFormatters.nowMs()
        var existing = state.profiles[uid]
        if existing == nil {
            existing = UserProfile(
                userId: uid,
                email: email,
                displayName: displayName.isEmpty ? (email.split(separator: "@").first.map(String.init) ?? "Người dùng Google") : displayName,
                avatar: avatarUrl,
                isGoogleAccount: true,
                editedAt: now,
                updatedAt: now,
                deleted: false,
                schemaVersion: SyncConflictResolver.schemaVersion,
                deviceId: state.deviceId,
                pendingSync: true
            )
        } else {
            let currentEmail = existing?.email ?? ""
            existing?.email = email.isEmpty ? currentEmail : email
            if !displayName.isEmpty && existing?.displayName.isEmpty == true { existing?.displayName = displayName }
            if !avatarUrl.isEmpty && existing?.avatar.isEmpty == true { existing?.avatar = avatarUrl }
            existing?.isGoogleAccount = true
        }
        state.profiles[uid] = existing
        state.activeUserId = uid
        scheduleSave()

        let alreadyAsked = state.guestMergeAskedUids.contains(uid)
        return !alreadyAsked && hasUnmergedGuestData()
    }

    func signOutToGuest() {
        state.activeUserId = Self.guestUserId
        ensureProfileExists(for: Self.guestUserId)
        scheduleSave()
    }

    func hasUnmergedGuestData() -> Bool {
        let guestLikes = (state.likesByUser[Self.guestUserId] ?? []).contains { !$0.deleted }
        let guestPlaylists = state.playlists.contains { $0.userId == Self.guestUserId && !$0.deleted }
        let guestHist = (state.historyByUser[Self.guestUserId] ?? []).contains { !$0.deleted }
        return guestLikes || guestPlaylists || guestHist
    }

    func markGuestMergeAsked(uid: String) {
        if !state.guestMergeAskedUids.contains(uid) {
            state.guestMergeAskedUids.append(uid)
            scheduleSave()
        }
    }

    func mergeGuestDataIntoAccount(uid: String) {
        markGuestMergeAsked(uid: uid)
        let now = TimeFormatters.nowMs()
        let dev = state.deviceId

        let guestLikes = (state.likesByUser[Self.guestUserId] ?? []).filter { !$0.deleted }
        var accLikes = state.likesByUser[uid] ?? []
        for g in guestLikes {
            if let idx = accLikes.firstIndex(where: { $0.trackId == g.trackId }) {
                if SyncConflictResolver.shouldAcceptRemote(
                    localEditedAt: accLikes[idx].editedAt,
                    localDeviceId: accLikes[idx].deviceId,
                    remoteEditedAt: g.editedAt,
                    remoteDeviceId: g.deviceId
                ) {
                    accLikes[idx].deleted = false
                    accLikes[idx].editedAt = max(g.editedAt, now)
                    accLikes[idx].updatedAt = now
                    accLikes[idx].deviceId = dev
                    accLikes[idx].pendingSync = true
                }
            } else {
                var copy = g
                copy.userId = uid
                copy.editedAt = max(g.editedAt, now)
                copy.updatedAt = now
                copy.deviceId = dev
                copy.pendingSync = true
                accLikes.append(copy)
            }
        }
        state.likesByUser[uid] = accLikes

        let guestPls = state.playlists.filter { $0.userId == Self.guestUserId && !$0.deleted }
        for gPl in guestPls {
            let targetPlId: String
            if let match = state.playlists.first(where: {
                $0.userId == uid && !$0.deleted && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == gPl.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }) {
                targetPlId = match.id
            } else {
                targetPlId = UUID().uuidString.lowercased()
                state.playlists.append(PlaylistRecord(
                    id: targetPlId,
                    userId: uid,
                    name: gPl.name,
                    coverFileName: gPl.coverFileName,
                    createdAt: gPl.createdAt,
                    editedAt: now,
                    updatedAt: now,
                    deleted: false,
                    schemaVersion: SyncConflictResolver.schemaVersion,
                    deviceId: dev,
                    pendingSync: true
                ))
            }
            let gTracks = entries(inPlaylist: gPl.id)
            for gt in gTracks {
                if !state.playlistTracks.contains(where: { $0.playlistId == targetPlId && $0.trackId == gt.trackId && !$0.deleted }) {
                    let maxPos = entries(inPlaylist: targetPlId).last?.position
                    state.playlistTracks.append(PlaylistTrackRecord(
                        id: UUID().uuidString.lowercased(),
                        playlistId: targetPlId,
                        trackId: gt.trackId,
                        position: SyncConflictResolver.computeInsertPosition(prevPos: maxPos, nextPos: nil),
                        addedAt: gt.addedAt,
                        editedAt: now,
                        updatedAt: now,
                        deleted: false,
                        schemaVersion: SyncConflictResolver.schemaVersion,
                        deviceId: dev,
                        pendingSync: true
                    ))
                }
            }
        }

        let guestHist = (state.historyByUser[Self.guestUserId] ?? []).filter { !$0.deleted }
        var accHist = state.historyByUser[uid] ?? []
        for gh in guestHist {
            if !accHist.contains(where: { $0.trackId == gh.trackId && !$0.deleted }) {
                var copy = gh
                copy.id = UUID().uuidString.lowercased()
                copy.userId = uid
                copy.editedAt = now
                copy.updatedAt = now
                copy.deviceId = dev
                copy.pendingSync = true
                accHist.append(copy)
            }
        }
        accHist.sort { $0.playedAt > $1.playedAt }
        if accHist.count > Self.maxHistoryItems {
            accHist = Array(accHist.prefix(Self.maxHistoryItems))
        }
        state.historyByUser[uid] = accHist
        scheduleSave()
    }

    func deleteLocalUserData(uid: String) {
        let removedPlaylistIds = Set(state.playlists.filter { $0.userId == uid }.map(\.id))
        state.playlists.removeAll { $0.userId == uid }
        state.playlistTracks.removeAll { removedPlaylistIds.contains($0.playlistId) }
        state.likesByUser.removeValue(forKey: uid)
        state.historyByUser.removeValue(forKey: uid)
        state.friendsByUser.removeValue(forKey: uid)
        state.signalsByUser.removeValue(forKey: uid)
        state.transitionsByUser.removeValue(forKey: uid)
        state.profiles.removeValue(forKey: uid)
        state.guestMergeAskedUids.removeAll { $0 == uid }
        if state.activeUserId == uid {
            state.activeUserId = Self.guestUserId
            ensureProfileExists(for: Self.guestUserId)
        }
        scheduleSave()
    }

    func updateSyncStateMutations(_ block: (inout PersistedState) -> Void) {
        block(&state)
        scheduleSave()
    }

    func clearCachesOnly() {
        state.lyricsCache.removeAll()
        scheduleSave()
    }

    private func makeDefaultProfile(for uid: String) -> UserProfile {
        let now = TimeFormatters.nowMs()
        return UserProfile(
            userId: uid,
            email: "",
            displayName: uid == Self.guestUserId ? "Khách" : "Người dùng Meowsic",
            avatar: "",
            isGoogleAccount: uid != Self.guestUserId,
            editedAt: 0,
            updatedAt: now,
            deleted: false,
            schemaVersion: SyncConflictResolver.schemaVersion,
            deviceId: state.deviceId,
            pendingSync: false
        )
    }

    private func ensureProfileExists(for uid: String) {
        if state.profiles[uid] == nil {
            state.profiles[uid] = makeDefaultProfile(for: uid)
        }
    }

    func flushImmediately() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        persistToDisk()
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.persistToDisk()
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func persistToDisk() {
        do {
            let encoder = JSONEncoder()
            let data = try encoder.encode(state)
            try data.write(to: stateFileURL, options: [.atomic])
        } catch {
            // Avoid crashing UI on transient storage errors
        }
    }
}
