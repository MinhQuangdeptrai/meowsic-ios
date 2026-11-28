import AuthenticationServices
import CryptoKit
import Foundation
import Network
import SafariServices
import SwiftUI
import UIKit

struct FirebaseWebConfig: Codable, Equatable {
    var apiKey: String
    var authDomain: String
    var projectId: String
    var appId: String
    var iosClientId: String?

    var isConfigured: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !projectId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !appId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct FirebaseAuthSession: Codable, Equatable {
    var uid: String
    var email: String
    var displayName: String
    var photoUrl: String
    var idToken: String
    var refreshToken: String
    var expiresAtEpochMs: Int64
}

@MainActor
final class FirebaseSyncService: ObservableObject {
    @Published private(set) var config: FirebaseWebConfig?
    @Published private(set) var session: FirebaseAuthSession?
    @Published private(set) var syncState: SyncUiState = SyncUiState()
    @Published var isSigningIn: Bool = false
    @Published var pendingGuestMergeUid: String?
    @Published var authErrorMessage: String?

    private static let configDefaultsKey = "meowsic.firebase.config.v1"
    private static let sessionDefaultsKey = "meowsic.firebase.session.v1"
    private static let maxBatchOps = 350

    private let storage: LocalStorageStore
    private var pushWorkItem: DispatchWorkItem?
    private var refreshTimer: Timer?
    private var isSyncingNow = false
    private var historyPulledSessionUid: String?
    private var activeSafariPresenter: SafariPresenterDelegate?
    private var activeWebAuthAnchor: WebAuthAnchor?

    init(storage: LocalStorageStore) {
        self.storage = storage
        self.config = Self.loadConfig()
        self.session = Self.loadSession()

        if let s = self.session, !s.uid.isEmpty {
            _ = storage.signInAccount(uid: s.uid, email: s.email, displayName: s.displayName, avatarUrl: s.photoUrl)
            startPeriodicRefresh()
            Task { await syncAll(reason: "Khởi động") }
        }
    }

    var isSignedIn: Bool { session != nil && storage.activeUserId != LocalStorageStore.guestUserId }
    var isFirebaseConfigured: Bool { config?.isConfigured == true }

    // MARK: - Config Parsing (Supports firebase-web-config.json AND Android google-services.json)

    @discardableResult
    func saveConfigFromJSON(_ rawJson: String) -> Result<FirebaseWebConfig, Error> {
        guard let data = rawJson.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(NSError(domain: "Firebase", code: 400, userInfo: [NSLocalizedDescriptionKey: "JSON không hợp lệ."]))
        }

        var parsed: FirebaseWebConfig?
        if let apiKey = obj["apiKey"] as? String,
           let projectId = obj["projectId"] as? String,
           let appId = obj["appId"] as? String {
            let authDomain = (obj["authDomain"] as? String) ?? "\(projectId).firebaseapp.com"
            let iosClientId = obj["iosClientId"] as? String
            parsed = FirebaseWebConfig(apiKey: apiKey, authDomain: authDomain, projectId: projectId, appId: appId, iosClientId: iosClientId)
        } else if let projInfo = obj["project_info"] as? [String: Any],
                  let projectId = projInfo["project_id"] as? String,
                  let clients = obj["client"] as? [[String: Any]],
                  let firstClient = clients.first {
            let clientInfo = firstClient["client_info"] as? [String: Any]
            let appId = (clientInfo?["mobilesdk_app_id"] as? String) ?? ""
            let apiKey = ((firstClient["api_key"] as? [[String: Any]])?.first?["current_key"] as? String) ?? ""
            let oauthClients = firstClient["oauth_client"] as? [[String: Any]] ?? []
            let iosClient = oauthClients.first(where: { ($0["client_type"] as? Int) == 2 })?["client_id"] as? String
            parsed = FirebaseWebConfig(
                apiKey: apiKey,
                authDomain: "\(projectId).firebaseapp.com",
                projectId: projectId,
                appId: appId,
                iosClientId: iosClient
            )
        }

        guard let valid = parsed, valid.isConfigured else {
            return .failure(NSError(domain: "Firebase", code: 422, userInfo: [NSLocalizedDescriptionKey: "Thiếu apiKey, projectId hoặc appId trong file cấu hình Firebase."]))
        }

        if let encoded = try? JSONEncoder().encode(valid) {
            UserDefaults.standard.set(encoded, forKey: Self.configDefaultsKey)
        }
        self.config = valid
        return .success(valid)
    }

    func resetCustomConfig() {
        UserDefaults.standard.removeObject(forKey: Self.configDefaultsKey)
        self.config = Self.loadConfig()
    }

    private static func loadConfig() -> FirebaseWebConfig? {
        if let data = UserDefaults.standard.data(forKey: configDefaultsKey),
           let cfg = try? JSONDecoder().decode(FirebaseWebConfig.self, from: data),
           cfg.isConfigured {
            return cfg
        }
        if let url = Bundle.main.url(forResource: "firebase-config", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let cfg = try? JSONDecoder().decode(FirebaseWebConfig.self, from: data),
           cfg.isConfigured {
            return cfg
        }
        return nil
    }

    private static func loadSession() -> FirebaseAuthSession? {
        guard let data = UserDefaults.standard.data(forKey: sessionDefaultsKey),
              let s = try? JSONDecoder().decode(FirebaseAuthSession.self, from: data),
              !s.uid.isEmpty, !s.refreshToken.isEmpty else { return nil }
        return s
    }

    private func persistSession(_ session: FirebaseAuthSession?) {
        self.session = session
        if let session, let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: Self.sessionDefaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.sessionDefaultsKey)
        }
    }

    // MARK: - Google Sign-In

    func signInWithGoogle() {
        guard let cfg = config, cfg.isConfigured else {
            authErrorMessage = "Chưa có cấu hình Firebase. Hãy dán file firebase-web-config.json hoặc google-services.json trước."
            return
        }
        guard !isSigningIn else { return }
        isSigningIn = true
        authErrorMessage = nil

        Task {
            defer { self.isSigningIn = false }
            do {
                let authCred: (idToken: String, accessToken: String)
                if let iosClientId = cfg.iosClientId?.trimmingCharacters(in: .whitespacesAndNewlines),
                   iosClientId.contains(".apps.googleusercontent.com") {
                    authCred = try await signInViaGooglePKCE(iosClientId: iosClientId)
                } else {
                    authCred = try await signInViaLoopbackSafari(config: cfg)
                }

                let newSession = try await exchangeGoogleCredentialForFirebase(
                    apiKey: cfg.apiKey,
                    idToken: authCred.idToken,
                    accessToken: authCred.accessToken
                )
                persistSession(newSession)
                let shouldAskMerge = storage.signInAccount(
                    uid: newSession.uid,
                    email: newSession.email,
                    displayName: newSession.displayName,
                    avatarUrl: newSession.photoUrl
                )
                if shouldAskMerge {
                    pendingGuestMergeUid = newSession.uid
                }
                historyPulledSessionUid = nil
                startPeriodicRefresh()
                await syncAll(reason: "Đăng nhập")
            } catch {
                authErrorMessage = error.localizedDescription
            }
        }
    }

    func resolveGuestMerge(agree: Bool) {
        guard let uid = pendingGuestMergeUid else { return }
        pendingGuestMergeUid = nil
        if agree {
            storage.mergeGuestDataIntoAccount(uid: uid)
        } else {
            storage.markGuestMergeAsked(uid: uid)
        }
        schedulePush()
    }

    func signOut() {
        pushWorkItem?.cancel()
        refreshTimer?.invalidate()
        refreshTimer = nil
        historyPulledSessionUid = nil
        persistSession(nil)
        storage.signOutToGuest()
        syncState = SyncUiState(kind: .idle, message: "", lastSyncedAtMs: 0)
    }

    func deleteAccount() async -> Result<Void, Error> {
        guard let cfg = config, cfg.isConfigured, let current = session else {
            return .failure(NSError(domain: "Firebase", code: 401, userInfo: [NSLocalizedDescriptionKey: "Chưa đăng nhập tài khoản Google."]))
        }
        do {
            let token = try await ensureValidIdToken(config: cfg, session: current)
            let uid = current.uid
            let base = "https://firestore.googleapis.com/v1/projects/\(cfg.projectId)/databases/(default)/documents"

            var docNamesToDelete: [String] = []
            let playlists = try await listCollectionDocs(base: base, path: "users/\(uid)/playlists", token: token)
            for pl in playlists {
                if let name = pl["name"] as? String {
                    let plId = name.components(separatedBy: "/").last ?? ""
                    let tracks = try await listCollectionDocs(base: base, path: "users/\(uid)/playlists/\(plId)/tracks", token: token)
                    for tr in tracks {
                        if let tName = tr["name"] as? String { docNamesToDelete.append(tName) }
                    }
                    docNamesToDelete.append(name)
                }
            }
            for sub in ["favorites", "history", "profile", "settings"] {
                let docs = try await listCollectionDocs(base: base, path: "users/\(uid)/\(sub)", token: token)
                for d in docs {
                    if let name = d["name"] as? String { docNamesToDelete.append(name) }
                }
            }

            if !docNamesToDelete.isEmpty {
                let writes: [[String: Any]] = docNamesToDelete.map { ["delete": $0] }
                try await commitFirestoreWrites(projectId: cfg.projectId, token: token, writes: writes)
            }

            // Delete Firebase Auth user
            var delReq = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:delete?key=\(cfg.apiKey)")!)
            delReq.httpMethod = "POST"
            delReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            delReq.httpBody = try JSONSerialization.data(withJSONObject: ["idToken": token])
            let (_, resp) = try await URLSession.shared.data(for: delReq)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw NSError(domain: "Firebase", code: code, userInfo: [NSLocalizedDescriptionKey: "Phiên đăng nhập đã cũ. Hãy đăng nhập lại trước khi xóa tài khoản."])
            }

            persistSession(nil)
            refreshTimer?.invalidate()
            refreshTimer = nil
            storage.deleteLocalUserData(uid: uid)
            syncState = SyncUiState(kind: .idle)
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Sync Engine (SYNC_CONTRACT.md v1)

    func notifyLocalChange() {
        guard isSignedIn else { return }
        schedulePush()
    }

    func schedulePush() {
        guard isSignedIn else { return }
        pushWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                await self?.pushPending()
            }
        }
        pushWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    func syncAll(reason: String = "Thủ công") async {
        guard let cfg = config, cfg.isConfigured, let current = session else { return }
        guard !isSyncingNow else { return }
        if !NetworkMonitor.shared.isOnline {
            syncState = SyncUiState(kind: .offline, message: "Đang ngoại tuyến", lastSyncedAtMs: syncState.lastSyncedAtMs)
            return
        }

        isSyncingNow = true
        syncState = SyncUiState(kind: .syncing, message: "Đang đồng bộ...", lastSyncedAtMs: syncState.lastSyncedAtMs)
        defer { isSyncingNow = false }

        do {
            let token = try await ensureValidIdToken(config: cfg, session: current)
            let uid = current.uid
            await pushPendingInternal(config: cfg, uid: uid, token: token)
            try await pullRemoteInternal(config: cfg, uid: uid, token: token)
            syncState = SyncUiState(
                kind: .synced,
                message: "Đã đồng bộ (\(reason))",
                lastSyncedAtMs: TimeFormatters.nowMs()
            )
        } catch {
            let offline = !NetworkMonitor.shared.isOnline
            syncState = SyncUiState(
                kind: offline ? .offline : .error,
                message: offline ? "Mất mạng — lưu cục bộ" : error.localizedDescription,
                lastSyncedAtMs: syncState.lastSyncedAtMs
            )
        }
    }

    func pushPending() async {
        guard let cfg = config, cfg.isConfigured, let current = session else { return }
        guard !isSyncingNow else { return }
        if !NetworkMonitor.shared.isOnline {
            syncState = SyncUiState(kind: .offline, message: "Ngoại tuyến — chờ đẩy", lastSyncedAtMs: syncState.lastSyncedAtMs)
            return
        }
        isSyncingNow = true
        syncState = SyncUiState(kind: .syncing, message: "Đang lưu lên đám mây...", lastSyncedAtMs: syncState.lastSyncedAtMs)
        defer { isSyncingNow = false }

        do {
            let token = try await ensureValidIdToken(config: cfg, session: current)
            await pushPendingInternal(config: cfg, uid: current.uid, token: token)
            syncState = SyncUiState(kind: .synced, message: "Đã đồng bộ", lastSyncedAtMs: TimeFormatters.nowMs())
        } catch {
            syncState = SyncUiState(kind: .error, message: error.localizedDescription, lastSyncedAtMs: syncState.lastSyncedAtMs)
        }
    }

    private func startPeriodicRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isSignedIn else { return }
                await self.syncAll(reason: "Tự động")
            }
        }
    }

    private func pushPendingInternal(config: FirebaseWebConfig, uid: String, token: String) async {
        let docRoot = "projects/\(config.projectId)/databases/(default)/documents/users/\(uid)"
        let dev = storage.deviceId
        var writes: [[String: Any]] = []
        var acks: [(inout LocalStorageStore.PersistedState) -> Void] = []

        // 1. Profile
        if let profile = storage.state.profiles[uid], profile.pendingSync {
            let avatar = sanitizeRemoteAvatar(profile.avatar)
            let fields: [String: Any] = [
                "id": fsString("main"),
                "displayName": fsString(profile.displayName.isEmpty ? "Người dùng Meowsic" : String(profile.displayName.prefix(120))),
                "avatar": fsString(avatar),
                "editedAt": fsInt(max(1, profile.editedAt)),
                "deleted": fsBool(profile.deleted),
                "schemaVersion": fsInt(Int64(SyncConflictResolver.schemaVersion)),
                "deviceId": fsString(profile.deviceId.isEmpty ? dev : profile.deviceId)
            ]
            writes.append(makeUpdateWrite(name: "\(docRoot)/profile/main", fields: fields))
            acks.append { st in st.profiles[uid]?.pendingSync = false }
        }

        // 2. Playlists
        let pendingPls = storage.state.playlists.filter { $0.userId == uid && $0.pendingSync }
        for pl in pendingPls {
            let fields: [String: Any] = [
                "id": fsString(pl.id),
                "name": fsString(String(pl.name.prefix(200))),
                "editedAt": fsInt(max(1, pl.editedAt)),
                "deleted": fsBool(pl.deleted),
                "schemaVersion": fsInt(Int64(SyncConflictResolver.schemaVersion)),
                "deviceId": fsString(pl.deviceId.isEmpty ? dev : pl.deviceId)
            ]
            writes.append(makeUpdateWrite(name: "\(docRoot)/playlists/\(pl.id)", fields: fields))
            acks.append { st in
                if let i = st.playlists.firstIndex(where: { $0.id == pl.id }) { st.playlists[i].pendingSync = false }
            }
        }

        // 3. Playlist Tracks
        let userPlIds = Set(storage.state.playlists.filter { $0.userId == uid }.map(\.id))
        let pendingRefs = storage.state.playlistTracks.filter { userPlIds.contains($0.playlistId) && $0.pendingSync }
        for ref in pendingRefs {
            guard let track = storage.state.tracks[ref.trackId],
                  let cSrc = SyncConflictResolver.toContractSource(track.source) else {
                acks.append { st in
                    if let i = st.playlistTracks.firstIndex(where: { $0.id == ref.id }) { st.playlistTracks[i].pendingSync = false }
                }
                continue
            }
            var fields = trackFields(docId: ref.id, track: track, contractSource: cSrc, editedAt: max(1, ref.editedAt), deleted: ref.deleted, deviceId: ref.deviceId.isEmpty ? dev : ref.deviceId)
            fields["position"] = fsDouble(ref.position)
            writes.append(makeUpdateWrite(name: "\(docRoot)/playlists/\(ref.playlistId)/tracks/\(ref.id)", fields: fields))
            acks.append { st in
                if let i = st.playlistTracks.firstIndex(where: { $0.id == ref.id }) { st.playlistTracks[i].pendingSync = false }
            }
        }

        // 4. Favorites
        let pendingLikes = (storage.state.likesByUser[uid] ?? []).filter { $0.pendingSync }
        for like in pendingLikes {
            guard let track = storage.state.tracks[like.trackId],
                  let cSrc = SyncConflictResolver.toContractSource(track.source),
                  let favId = SyncConflictResolver.buildFavoriteDocId(source: track.source, sourceId: track.sourceId) else {
                acks.append { st in
                    if let i = st.likesByUser[uid]?.firstIndex(where: { $0.trackId == like.trackId }) {
                        st.likesByUser[uid]?[i].pendingSync = false
                    }
                }
                continue
            }
            let fields = trackFields(docId: favId, track: track, contractSource: cSrc, editedAt: max(1, like.editedAt), deleted: like.deleted, deviceId: like.deviceId.isEmpty ? dev : like.deviceId)
            writes.append(makeUpdateWrite(name: "\(docRoot)/favorites/\(favId)", fields: fields))
            acks.append { st in
                if let i = st.likesByUser[uid]?.firstIndex(where: { $0.trackId == like.trackId }) {
                    st.likesByUser[uid]?[i].pendingSync = false
                }
            }
        }

        // 5. History
        let pendingHist = (storage.state.historyByUser[uid] ?? []).filter { $0.pendingSync }
        for h in pendingHist {
            guard let track = storage.state.tracks[h.trackId],
                  let cSrc = SyncConflictResolver.toContractSource(track.source) else {
                acks.append { st in
                    if let i = st.historyByUser[uid]?.firstIndex(where: { $0.id == h.id }) {
                        st.historyByUser[uid]?[i].pendingSync = false
                    }
                }
                continue
            }
            var fields = trackFields(docId: h.id, track: track, contractSource: cSrc, editedAt: max(1, h.editedAt), deleted: h.deleted, deviceId: h.deviceId.isEmpty ? dev : h.deviceId)
            fields["playedAt"] = fsInt(max(0, h.playedAt))
            writes.append(makeUpdateWrite(name: "\(docRoot)/history/\(h.id)", fields: fields))
            acks.append { st in
                if let i = st.historyByUser[uid]?.firstIndex(where: { $0.id == h.id }) {
                    st.historyByUser[uid]?[i].pendingSync = false
                }
            }
        }

        // 6. Settings
        if storage.state.settings.pendingSync {
            let s = storage.state.settings
            let fields: [String: Any] = [
                "id": fsString("main"),
                "audioQuality": fsString(s.audioQuality.rawValue),
                "autoPlayRelated": fsBool(s.autoPlayRelated),
                "dynamicAccent": fsBool(s.dynamicAccent),
                "playbackRate": fsDouble(s.playbackRate),
                "editedAt": fsInt(max(1, s.editedAt)),
                "deleted": fsBool(false),
                "schemaVersion": fsInt(Int64(SyncConflictResolver.schemaVersion)),
                "deviceId": fsString(s.deviceId.isEmpty ? dev : s.deviceId)
            ]
            writes.append(makeUpdateWrite(name: "\(docRoot)/settings/main", fields: fields))
            acks.append { st in st.settings.pendingSync = false }
        }

        if !writes.isEmpty {
            try? await commitFirestoreWrites(projectId: config.projectId, token: token, writes: writes)
            storage.updateSyncStateMutations { st in
                for ack in acks { ack(&st) }
            }
        }
    }

    private func pullRemoteInternal(config: FirebaseWebConfig, uid: String, token: String) async throws {
        let base = "https://firestore.googleapis.com/v1/projects/\(config.projectId)/databases/(default)/documents"

        // 1. Profile
        if let profileDoc = try await getSingleDoc(base: base, path: "users/\(uid)/profile/main", token: token),
           let fields = profileDoc["fields"] as? [String: Any] {
            applyRemoteProfile(uid: uid, fields: fields)
        }

        // 2. Playlists + active tracks
        let plDocs = try await listCollectionDocs(base: base, path: "users/\(uid)/playlists", token: token)
        let activePlIds = applyRemotePlaylists(uid: uid, docs: plDocs)
        for plId in activePlIds {
            let trDocs = try await listCollectionDocs(base: base, path: "users/\(uid)/playlists/\(plId)/tracks", token: token)
            applyRemotePlaylistTracks(playlistId: plId, docs: trDocs)
        }

        // 3. Favorites
        let favDocs = try await listCollectionDocs(base: base, path: "users/\(uid)/favorites", token: token)
        applyRemoteFavorites(uid: uid, docs: favDocs)

        // 4. Settings
        if let setDoc = try await getSingleDoc(base: base, path: "users/\(uid)/settings/main", token: token),
           let fields = setDoc["fields"] as? [String: Any] {
            applyRemoteSettings(fields: fields)
        }

        // 5. History (Rule 5: one-shot fetch once per session)
        if historyPulledSessionUid != uid {
            historyPulledSessionUid = uid
            let histDocs = try await queryTopHistoryDocs(base: base, uid: uid, token: token)
            applyRemoteHistory(uid: uid, docs: histDocs)
        }
    }

    // MARK: - Remote Merge Rules (SYNC_CONTRACT Rule 1)

    private func applyRemoteProfile(uid: String, fields: [String: Any]) {
        guard let remoteEdited = readInt(fields["editedAt"]) else { return }
        let remoteDev = readString(fields["deviceId"])
        let remoteDeleted = readBool(fields["deleted"]) ?? false
        storage.updateSyncStateMutations { st in
            let local = st.profiles[uid]
            let accept = local == nil || SyncConflictResolver.shouldAcceptRemote(
                localEditedAt: local?.editedAt ?? 0,
                localDeviceId: local?.deviceId ?? "",
                remoteEditedAt: remoteEdited,
                remoteDeviceId: remoteDev
            )
            guard accept else { return }
            let name = readString(fields["displayName"])
            let avatar = readString(fields["avatar"])
            var updated = local ?? UserProfile(
                userId: uid,
                email: session?.email ?? "",
                displayName: "Người dùng Google",
                avatar: "",
                isGoogleAccount: true,
                editedAt: remoteEdited,
                updatedAt: TimeFormatters.nowMs(),
                deleted: remoteDeleted,
                schemaVersion: 1,
                deviceId: remoteDev,
                pendingSync: false
            )
            if !name.isEmpty { updated.displayName = name }
            if !avatar.isEmpty { updated.avatar = avatar }
            updated.editedAt = remoteEdited
            updated.deleted = remoteDeleted
            updated.deviceId = remoteDev
            updated.pendingSync = false
            st.profiles[uid] = updated
        }
    }

    private func applyRemotePlaylists(uid: String, docs: [[String: Any]]) -> [String] {
        var activeIds: [String] = []
        storage.updateSyncStateMutations { st in
            for doc in docs {
                guard let namePath = doc["name"] as? String,
                      let fields = doc["fields"] as? [String: Any],
                      let remoteEdited = readInt(fields["editedAt"]) else { continue }
                let remoteId = namePath.components(separatedBy: "/").last ?? readString(fields["id"])
                guard !remoteId.isEmpty else { continue }
                let remoteDev = readString(fields["deviceId"])
                let remoteDeleted = readBool(fields["deleted"]) ?? false
                let plName = readString(fields["name"])

                if !remoteDeleted { activeIds.append(remoteId) }

                if let idx = st.playlists.firstIndex(where: { $0.id == remoteId }) {
                    if SyncConflictResolver.shouldAcceptRemote(
                        localEditedAt: st.playlists[idx].editedAt,
                        localDeviceId: st.playlists[idx].deviceId,
                        remoteEditedAt: remoteEdited,
                        remoteDeviceId: remoteDev
                    ) {
                        st.playlists[idx].name = plName.isEmpty ? st.playlists[idx].name : plName
                        st.playlists[idx].editedAt = remoteEdited
                        st.playlists[idx].deleted = remoteDeleted
                        st.playlists[idx].deviceId = remoteDev
                        st.playlists[idx].pendingSync = false
                    }
                } else if !remoteDeleted {
                    st.playlists.append(PlaylistRecord(
                        id: remoteId,
                        userId: uid,
                        name: plName.isEmpty ? "Playlist" : plName,
                        createdAt: remoteEdited,
                        editedAt: remoteEdited,
                        updatedAt: TimeFormatters.nowMs(),
                        deleted: false,
                        schemaVersion: 1,
                        deviceId: remoteDev,
                        pendingSync: false
                    ))
                }
            }
        }
        return activeIds
    }

    private func applyRemotePlaylistTracks(playlistId: String, docs: [[String: Any]]) {
        storage.updateSyncStateMutations { st in
            for doc in docs {
                guard let namePath = doc["name"] as? String,
                      let fields = doc["fields"] as? [String: Any],
                      let remoteEdited = readInt(fields["editedAt"]) else { continue }
                let entryId = namePath.components(separatedBy: "/").last ?? readString(fields["id"])
                let remoteDev = readString(fields["deviceId"])
                let remoteDeleted = readBool(fields["deleted"]) ?? false
                guard let track = parseRemoteTrack(fields: fields) else { continue }
                let pos = readDouble(fields["position"]) ?? 1000.0

                let existingIdx = st.playlistTracks.firstIndex(where: {
                    $0.playlistId == playlistId && ($0.id == entryId || $0.trackId == track.id)
                })
                if let idx = existingIdx {
                    if SyncConflictResolver.shouldAcceptRemote(
                        localEditedAt: st.playlistTracks[idx].editedAt,
                        localDeviceId: st.playlistTracks[idx].deviceId,
                        remoteEditedAt: remoteEdited,
                        remoteDeviceId: remoteDev
                    ) {
                        st.tracks[track.id] = track
                        st.playlistTracks[idx].position = pos
                        st.playlistTracks[idx].editedAt = remoteEdited
                        st.playlistTracks[idx].deleted = remoteDeleted
                        st.playlistTracks[idx].deviceId = remoteDev
                        st.playlistTracks[idx].pendingSync = false
                    }
                } else if !remoteDeleted {
                    st.tracks[track.id] = track
                    st.playlistTracks.append(PlaylistTrackRecord(
                        id: entryId,
                        playlistId: playlistId,
                        trackId: track.id,
                        position: pos,
                        addedAt: remoteEdited,
                        editedAt: remoteEdited,
                        updatedAt: TimeFormatters.nowMs(),
                        deleted: false,
                        schemaVersion: 1,
                        deviceId: remoteDev,
                        pendingSync: false
                    ))
                }
            }
        }
    }

    private func applyRemoteFavorites(uid: String, docs: [[String: Any]]) {
        storage.updateSyncStateMutations { st in
            var list = st.likesByUser[uid] ?? []
            for doc in docs {
                guard let namePath = doc["name"] as? String,
                      let fields = doc["fields"] as? [String: Any],
                      let remoteEdited = readInt(fields["editedAt"]) else { continue }
                let favId = namePath.components(separatedBy: "/").last ?? readString(fields["id"])
                let remoteDev = readString(fields["deviceId"])
                let remoteDeleted = readBool(fields["deleted"]) ?? false
                guard let track = parseRemoteTrack(fields: fields) else { continue }

                if let idx = list.firstIndex(where: { $0.trackId == track.id }) {
                    if SyncConflictResolver.shouldAcceptRemote(
                        localEditedAt: list[idx].editedAt,
                        localDeviceId: list[idx].deviceId,
                        remoteEditedAt: remoteEdited,
                        remoteDeviceId: remoteDev
                    ) {
                        st.tracks[track.id] = track
                        list[idx].deleted = remoteDeleted
                        list[idx].editedAt = remoteEdited
                        list[idx].deviceId = remoteDev
                        list[idx].pendingSync = false
                    }
                } else if !remoteDeleted {
                    st.tracks[track.id] = track
                    list.append(LikedTrackRecord(
                        trackId: track.id,
                        syncId: favId,
                        userId: uid,
                        likedAt: remoteEdited,
                        editedAt: remoteEdited,
                        updatedAt: TimeFormatters.nowMs(),
                        deleted: false,
                        schemaVersion: 1,
                        deviceId: remoteDev,
                        pendingSync: false
                    ))
                }
            }
            st.likesByUser[uid] = list
        }
    }

    private func applyRemoteHistory(uid: String, docs: [[String: Any]]) {
        storage.updateSyncStateMutations { st in
            var list = st.historyByUser[uid] ?? []
            for doc in docs {
                guard let namePath = doc["name"] as? String,
                      let fields = doc["fields"] as? [String: Any],
                      let remoteEdited = readInt(fields["editedAt"]) else { continue }
                let entryId = namePath.components(separatedBy: "/").last ?? readString(fields["id"])
                let remoteDev = readString(fields["deviceId"])
                let remoteDeleted = readBool(fields["deleted"]) ?? false
                let playedAt = readInt(fields["playedAt"]) ?? remoteEdited
                guard let track = parseRemoteTrack(fields: fields) else { continue }

                if let idx = list.firstIndex(where: { $0.id == entryId || $0.trackId == track.id }) {
                    if SyncConflictResolver.shouldAcceptRemote(
                        localEditedAt: list[idx].editedAt,
                        localDeviceId: list[idx].deviceId,
                        remoteEditedAt: remoteEdited,
                        remoteDeviceId: remoteDev
                    ) {
                        st.tracks[track.id] = track
                        list[idx].playedAt = playedAt
                        list[idx].editedAt = remoteEdited
                        list[idx].deleted = remoteDeleted
                        list[idx].deviceId = remoteDev
                        list[idx].pendingSync = false
                    }
                } else if !remoteDeleted {
                    st.tracks[track.id] = track
                    list.append(HistoryRecord(
                        id: entryId,
                        trackId: track.id,
                        userId: uid,
                        playedAt: playedAt,
                        editedAt: remoteEdited,
                        updatedAt: TimeFormatters.nowMs(),
                        deleted: false,
                        schemaVersion: 1,
                        deviceId: remoteDev,
                        pendingSync: false
                    ))
                }
            }
            list.sort { $0.playedAt > $1.playedAt }
            if list.count > 200 { list = Array(list.prefix(200)) }
            st.historyByUser[uid] = list
        }
    }

    private func applyRemoteSettings(fields: [String: Any]) {
        guard let remoteEdited = readInt(fields["editedAt"]) else { return }
        let remoteDev = readString(fields["deviceId"])
        if readBool(fields["deleted"]) == true { return }
        storage.updateSyncStateMutations { st in
            guard SyncConflictResolver.shouldAcceptRemote(
                localEditedAt: st.settings.editedAt,
                localDeviceId: st.settings.deviceId,
                remoteEditedAt: remoteEdited,
                remoteDeviceId: remoteDev
            ) else { return }
            if let q = AudioQuality(rawValue: readString(fields["audioQuality"])) {
                st.settings.audioQuality = q
            }
            if let autoPlay = readBool(fields["autoPlayRelated"]) {
                st.settings.autoPlayRelated = autoPlay
            }
            if let dyn = readBool(fields["dynamicAccent"]) {
                st.settings.dynamicAccent = dyn
            }
            if let rate = readDouble(fields["playbackRate"]), rate >= 0.5 && rate <= 2.0 {
                st.settings.playbackRate = rate
            }
            st.settings.editedAt = remoteEdited
            st.settings.deviceId = remoteDev
            st.settings.pendingSync = false
        }
    }

    // MARK: - Firestore REST v1 Helpers

    private func makeUpdateWrite(name: String, fields: [String: Any]) -> [String: Any] {
        [
            "update": [
                "name": name,
                "fields": fields
            ],
            "updateTransforms": [
                [
                    "fieldPath": "updatedAt",
                    "setToServerValue": "REQUEST_TIME"
                ]
            ]
        ]
    }

    private func trackFields(
        docId: String,
        track: Track,
        contractSource: String,
        editedAt: Int64,
        deleted: Bool,
        deviceId: String
    ) -> [String: Any] {
        [
            "id": fsString(docId),
            "source": fsString(contractSource),
            "sourceId": fsString(String(track.sourceId.prefix(200))),
            "title": fsString(String(track.title.prefix(300))),
            "artist": fsString(String(track.artist.prefix(300))),
            "durationMs": fsInt(max(0, track.durationMs)),
            "thumbnailUrl": fsString(String(track.thumbnailUrl.prefix(2048))),
            "editedAt": fsInt(editedAt),
            "deleted": fsBool(deleted),
            "schemaVersion": fsInt(Int64(SyncConflictResolver.schemaVersion)),
            "deviceId": fsString(deviceId)
        ]
    }

    private func parseRemoteTrack(fields: [String: Any]) -> Track? {
        let rawSrc = readString(fields["source"])
        guard let source = SyncConflictResolver.fromContractSource(rawSrc) else { return nil }
        let sourceId = readString(fields["sourceId"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceId.isEmpty else { return nil }
        let title = readString(fields["title"])
        let artist = readString(fields["artist"])
        let dur = readInt(fields["durationMs"]) ?? 0
        let thumb = readString(fields["thumbnailUrl"])
        return Track(
            source: source,
            sourceId: sourceId,
            title: title.isEmpty ? "Bài hát" : title,
            artist: artist,
            durationMs: max(0, dur),
            thumbnailUrl: thumb
        )
    }

    private func commitFirestoreWrites(projectId: String, token: String, writes: [[String: Any]]) async throws {
        let url = URL(string: "https://firestore.googleapis.com/v1/projects/\(projectId)/databases/(default)/documents:commit")!
        for start in stride(from: 0, to: writes.count, by: Self.maxBatchOps) {
            let chunk = Array(writes[start..<min(start + Self.maxBatchOps, writes.count)])
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["writes": chunk])
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                let msg = String(data: data, encoding: .utf8) ?? "HTTP \(code)"
                throw NSError(domain: "Firestore", code: code, userInfo: [NSLocalizedDescriptionKey: "Firestore commit lỗi (\(code)): \(msg)"])
            }
        }
    }

    private func getSingleDoc(base: String, path: String, token: String) async throws -> [String: Any]? {
        guard let url = URL(string: "\(base)/\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }
        guard (200..<300).contains(code) else {
            throw NSError(domain: "Firestore", code: code, userInfo: [NSLocalizedDescriptionKey: "Firestore GET HTTP \(code)"])
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func listCollectionDocs(base: String, path: String, token: String) async throws -> [[String: Any]] {
        var allDocs: [[String: Any]] = []
        var pageToken: String? = nil
        repeat {
            var comp = URLComponents(string: "\(base)/\(path)")!
            var items = [URLQueryItem(name: "pageSize", value: "200")]
            if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            comp.queryItems = items
            var req = URLRequest(url: comp.url!)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 { break }
            guard (200..<300).contains(code) else {
                throw NSError(domain: "Firestore", code: code, userInfo: [NSLocalizedDescriptionKey: "Firestore list HTTP \(code)"])
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            if let docs = json["documents"] as? [[String: Any]] {
                allDocs.append(contentsOf: docs)
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return allDocs
    }

    private func queryTopHistoryDocs(base: String, uid: String, token: String) async throws -> [[String: Any]] {
        guard let url = URL(string: "\(base)/users/\(uid):runQuery") else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "structuredQuery": [
                "from": [["collectionId": "history"]],
                "orderBy": [["field": ["fieldPath": "playedAt"], "direction": "DESCENDING"]],
                "limit": 200
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return rows.compactMap { $0["document"] as? [String: Any] }
    }

    private func fsString(_ s: String) -> [String: Any] { ["stringValue": s] }
    private func fsBool(_ b: Bool) -> [String: Any] { ["booleanValue": b] }
    private func fsInt(_ i: Int64) -> [String: Any] { ["integerValue": String(i)] }
    private func fsDouble(_ d: Double) -> [String: Any] { ["doubleValue": d] }

    private func readString(_ node: Any?) -> String {
        (node as? [String: Any])?["stringValue"] as? String ?? ""
    }

    private func readBool(_ node: Any?) -> Bool? {
        (node as? [String: Any])?["booleanValue"] as? Bool
    }

    private func readInt(_ node: Any?) -> Int64? {
        guard let dict = node as? [String: Any] else { return nil }
        if let str = dict["integerValue"] as? String, let v = Int64(str) { return v }
        if let num = dict["integerValue"] as? NSNumber { return num.int64Value }
        if let num = dict["doubleValue"] as? NSNumber { return num.int64Value }
        return nil
    }

    private func readDouble(_ node: Any?) -> Double? {
        guard let dict = node as? [String: Any] else { return nil }
        if let num = dict["doubleValue"] as? NSNumber { return num.doubleValue }
        if let str = dict["integerValue"] as? String, let v = Double(str) { return v }
        return nil
    }

    private func sanitizeRemoteAvatar(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("https://") || t.lowercased().hasPrefix("http://") {
            return String(t.prefix(2048))
        }
        if t.lowercased().hasPrefix("data:image/") && t.count <= 44_000 {
            return t
        }
        return ""
    }

    // MARK: - Firebase Auth Token Exchange & Refresh

    private func ensureValidIdToken(config: FirebaseWebConfig, session: FirebaseAuthSession) async throws -> String {
        if TimeFormatters.nowMs() + 60_000 < session.expiresAtEpochMs {
            return session.idToken
        }
        var req = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(config.apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = "grant_type=refresh_token&refresh_token=\(session.refreshToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? session.refreshToken)"
        req.httpBody = Data(body.utf8)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newToken = json["id_token"] as? String, !newToken.isEmpty else {
            throw NSError(domain: "FirebaseAuth", code: code, userInfo: [NSLocalizedDescriptionKey: "Phiên Google đã hết hạn. Vui lòng đăng nhập lại."])
        }

        let newRefresh = (json["refresh_token"] as? String) ?? session.refreshToken
        let expiresInSec = Int64(Double("\(json["expires_in"] ?? "3600")") ?? 3600)
        var updated = session
        updated.idToken = newToken
        updated.refreshToken = newRefresh
        updated.expiresAtEpochMs = TimeFormatters.nowMs() + expiresInSec * 1000
        persistSession(updated)
        return newToken
    }

    private func exchangeGoogleCredentialForFirebase(
        apiKey: String,
        idToken: String,
        accessToken: String
    ) async throws -> FirebaseAuthSession {
        var req = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var postParts: [String] = []
        if !idToken.isEmpty { postParts.append("id_token=\(idToken)") }
        if !accessToken.isEmpty { postParts.append("access_token=\(accessToken)") }
        postParts.append("providerId=google.com")

        let payload: [String: Any] = [
            "postBody": postParts.joined(separator: "&"),
            "requestUri": "http://localhost",
            "returnIdpCredential": true,
            "returnSecureToken": true
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let uid = json["localId"] as? String,
              let fbIdToken = json["idToken"] as? String,
              let fbRefresh = json["refreshToken"] as? String else {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP \(code)"
            throw NSError(domain: "FirebaseAuth", code: code, userInfo: [NSLocalizedDescriptionKey: "Đăng nhập Firebase thất bại: \(errText)"])
        }

        let expiresSec = Int64(Double("\(json["expiresIn"] ?? "3600")") ?? 3600)
        return FirebaseAuthSession(
            uid: uid,
            email: (json["email"] as? String) ?? "",
            displayName: (json["displayName"] as? String) ?? "Người dùng Google",
            photoUrl: (json["photoUrl"] as? String) ?? "",
            idToken: fbIdToken,
            refreshToken: fbRefresh,
            expiresAtEpochMs: TimeFormatters.nowMs() + expiresSec * 1000
        )
    }

    // MARK: - Flow A: Google OAuth PKCE via ASWebAuthenticationSession (when iosClientId is configured)

    private func signInViaGooglePKCE(iosClientId: String) async throws -> (idToken: String, accessToken: String) {
        let prefix = iosClientId.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
        let callbackScheme = "com.googleusercontent.apps.\(prefix)"
        let redirectUri = "\(callbackScheme):/oauthredirect"

        let verifierBytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        let codeVerifier = Data(verifierBytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let challengeHash = SHA256.hash(data: Data(codeVerifier.utf8))
        let codeChallenge = Data(challengeHash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        var comp = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comp.queryItems = [
            URLQueryItem(name: "client_id", value: iosClientId),
            URLQueryItem(name: "redirect_uri", value: redirectUri),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "select_account")
        ]

        let authCode: String = try await withCheckedThrowingContinuation { cont in
            let anchor = WebAuthAnchor()
            self.activeWebAuthAnchor = anchor
            let session = ASWebAuthenticationSession(url: comp.url!, callbackURLScheme: callbackScheme) { url, err in
                self.activeWebAuthAnchor = nil
                if let err {
                    cont.resume(throwing: err)
                    return
                }
                guard let url,
                      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                      let code = items.first(where: { $0.name == "code" })?.value else {
                    cont.resume(throwing: NSError(domain: "GoogleAuth", code: 400, userInfo: [NSLocalizedDescriptionKey: "Không nhận được mã xác thực Google."]))
                    return
                }
                cont.resume(returning: code)
            }
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = false
            session.start()
        }

        var tokenReq = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        tokenReq.httpMethod = "POST"
        tokenReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let params = [
            "client_id": iosClientId,
            "code": authCode,
            "code_verifier": codeVerifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectUri
        ].map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&")
        tokenReq.httpBody = Data(params.utf8)

        let (data, _) = try await URLSession.shared.data(for: tokenReq)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "GoogleAuth", code: 500, userInfo: [NSLocalizedDescriptionKey: "Lỗi đổi token Google."])
        }
        return ((obj["id_token"] as? String) ?? "", (obj["access_token"] as? String) ?? "")
    }

    // MARK: - Flow B: Ephemeral Loopback HTTP Server + SFSafariViewController (Standard Firebase Web Config)

    private func signInViaLoopbackSafari(config: FirebaseWebConfig) async throws -> (idToken: String, accessToken: String) {
        let listener = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "com.nhaccuatoi.meowsic.loopback")
        let htmlPage = Self.buildSafariAuthHtml(config: config)

        return try await withCheckedThrowingContinuation { continuation in
            var completed = false
            func finish(_ result: Result<(idToken: String, accessToken: String), Error>) {
                DispatchQueue.main.async {
                    guard !completed else { return }
                    completed = true
                    listener.cancel()
                    self.activeSafariPresenter?.dismissSafari()
                    self.activeSafariPresenter = nil
                    continuation.resume(with: result)
                }
            }

            listener.newConnectionHandler = { conn in
                conn.start(queue: queue)
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                    let reqText = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    let firstLine = reqText.components(separatedBy: "\r\n").first ?? ""
                    if firstLine.hasPrefix("POST /complete") {
                        let bodyPart = reqText.components(separatedBy: "\r\n\r\n").dropFirst().joined(separator: "\r\n\r\n")
                        let json = (bodyPart.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                        let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}"
                        conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
                        if let errMsg = json["error"] as? String, !errMsg.isEmpty {
                            finish(.failure(NSError(domain: "GoogleAuth", code: 400, userInfo: [NSLocalizedDescriptionKey: errMsg])))
                        } else {
                            let idTok = (json["idToken"] as? String) ?? ""
                            let accTok = (json["accessToken"] as? String) ?? ""
                            finish(.success((idTok, accTok)))
                        }
                    } else {
                        let bodyData = Data(htmlPage.utf8)
                        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
                        var payload = Data(header.utf8)
                        payload.append(bodyData)
                        conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
                    }
                }
            }

            listener.stateUpdateHandler = { state in
                if case .ready = state, let port = listener.port?.rawValue {
                    DispatchQueue.main.async {
                        guard let url = URL(string: "http://localhost:\(port)/auth"),
                              let rootVC = Self.topViewController() else {
                            finish(.failure(NSError(domain: "GoogleAuth", code: 500, userInfo: [NSLocalizedDescriptionKey: "Không mở được trình duyệt Safari."])))
                            return
                        }
                        let safari = SFSafariViewController(url: url)
                        let presenter = SafariPresenterDelegate(safari: safari) {
                            finish(.failure(NSError(domain: "GoogleAuth", code: 1, userInfo: [NSLocalizedDescriptionKey: "Bạn đã đóng cửa sổ đăng nhập Google."])))
                        }
                        self.activeSafariPresenter = presenter
                        safari.delegate = presenter
                        rootVC.present(safari, animated: true)
                    }
                } else if case .failed(let err) = state {
                    finish(.failure(err))
                }
            }

            listener.start(queue: queue)
        }
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
        var vc = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc
    }

    private static func buildSafariAuthHtml(config: FirebaseWebConfig) -> String {
        let cfgDict: [String: String] = [
            "apiKey": config.apiKey,
            "authDomain": config.authDomain,
            "projectId": config.projectId,
            "appId": config.appId
        ]
        let cfgJson = (try? String(data: JSONSerialization.data(withJSONObject: cfgDict), encoding: .utf8)) ?? "{}"
        return """
        <!DOCTYPE html>
        <html lang="vi">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0" />
          <title>Đăng nhập Meowsic</title>
          <style>
            body { margin:0; min-height:100vh; display:grid; place-items:center; background:#0b0e13; color:#eef2f7; font-family:-apple-system,sans-serif; padding:24px; }
            .card { max-width:380px; width:100%; background:#121720; border:1px solid #263143; border-radius:20px; padding:28px 22px; text-align:center; }
            h1 { font-size:20px; margin:0 0 10px; }
            p { font-size:14px; color:#94a1b4; line-height:1.5; margin:0 0 22px; }
            button { width:100%; border:0; border-radius:14px; padding:14px; font-size:15px; font-weight:700; background:#34c77b; color:#061b10; cursor:pointer; }
            #st { margin-top:14px; font-size:13px; color:#94a1b4; }
          </style>
        </head>
        <body>
          <div class="card">
            <h1>Đăng nhập Meowsic</h1>
            <p>Chọn tài khoản Google để đồng bộ Playlist, Yêu thích và Lịch sử giữa iPhone, Android và PC.</p>
            <button id="btn">Tiếp tục với Google</button>
            <div id="st"></div>
          </div>
          <script type="module">
            const cfg = \(cfgJson);
            const st = document.getElementById('st');
            const btn = document.getElementById('btn');
            const [appMod, authMod] = await Promise.all([
              import('https://www.gstatic.com/firebasejs/10.14.1/firebase-app.js'),
              import('https://www.gstatic.com/firebasejs/10.14.1/firebase-auth.js')
            ]);
            const app = appMod.getApps().length ? appMod.getApps()[0] : appMod.initializeApp(cfg);
            const auth = authMod.getAuth(app);
            async function finish(res) {
              const cred = authMod.GoogleAuthProvider.credentialFromResult(res);
              await fetch('/complete', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ idToken: cred?.idToken || '', accessToken: cred?.accessToken || '' })
              });
              st.textContent = 'Đăng nhập thành công! Đang quay lại Meowsic...';
            }
            const redir = await authMod.getRedirectResult(auth).catch(() => null);
            if (redir?.user) { await finish(redir); }
            btn.onclick = async () => {
              btn.disabled = true;
              st.textContent = 'Đang chuyển sang Google...';
              const provider = new authMod.GoogleAuthProvider();
              provider.setCustomParameters({ prompt: 'select_account' });
              try {
                const res = await authMod.signInWithPopup(auth, provider);
                await finish(res);
              } catch (e) {
                const c = String(e?.code || '');
                if (c === 'auth/popup-blocked' || c === 'auth/operation-not-supported-in-this-environment') {
                  await authMod.signInWithRedirect(auth, provider);
                } else {
                  btn.disabled = false;
                  st.textContent = e?.message || 'Đăng nhập thất bại';
                }
              }
            };
          </script>
        </body>
        </html>
        """
    }
}

private final class SafariPresenterDelegate: NSObject, SFSafariViewControllerDelegate {
    private weak var safari: SFSafariViewController?
    private let onCancel: () -> Void

    init(safari: SFSafariViewController, onCancel: @escaping () -> Void) {
        self.safari = safari
        self.onCancel = onCancel
    }

    func dismissSafari() {
        safari?.dismiss(animated: true)
    }

    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        onCancel()
    }
}

private final class WebAuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
        return scene?.windows.first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}
