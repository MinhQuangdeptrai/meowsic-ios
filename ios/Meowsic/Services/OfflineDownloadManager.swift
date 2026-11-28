import CryptoKit
import Foundation

@MainActor
final class OfflineDownloadManager: ObservableObject {
    @Published var activeProgress: [String: Double] = [:]

    private let storage: LocalStorageStore
    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var userPausedIds: Set<String> = []

    static var offlineDirectory: URL {
        let docs = LocalFilesService.documentsDirectory
        let dir = docs.appendingPathComponent("Offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init(storage: LocalStorageStore) {
        self.storage = storage
        recoverInterrupted()
    }

    private func recoverInterrupted() {
        for rec in storage.allOfflineDownloads {
            if rec.status == .downloading || rec.status == .queued {
                var copy = rec
                copy.status = .paused
                copy.errorMessage = "Đang chờ tiếp tục"
                storage.setOfflineDownload(copy)
            }
        }
    }

    func localAudioURL(for trackId: String) -> URL? {
        guard let rec = storage.offlineDownload(for: trackId),
              rec.status == .completed,
              !rec.fileName.isEmpty else { return nil }
        let url = Self.offlineDirectory.appendingPathComponent(rec.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func localCoverURL(for trackId: String) -> URL? {
        guard let rec = storage.offlineDownload(for: trackId),
              let cover = rec.coverFileName, !cover.isEmpty else { return nil }
        let url = Self.offlineDirectory.appendingPathComponent(cover)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var totalOfflineBytes: Int64 {
        storage.completedOfflineDownloads.reduce(0) { $0 + $1.byteSize }
    }

    func download(_ track: Track) {
        guard track.source != .local else { return }
        if localAudioURL(for: track.id) != nil { return }
        if activeTasks[track.id] != nil { return }

        userPausedIds.remove(track.id)
        storage.saveTrack(track)
        storage.setOfflineDownload(OfflineDownloadRecord(
            trackId: track.id,
            fileName: "",
            coverFileName: nil,
            byteSize: 0,
            downloadedAt: TimeFormatters.nowMs(),
            status: .downloading,
            progressPercent: 5,
            errorMessage: nil
        ))
        activeProgress[track.id] = 0.05

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.activeTasks.removeValue(forKey: track.id)
                self.activeProgress.removeValue(forKey: track.id)
            }
            do {
                let candidates = try await CompositeSourceService.shared.resolveStreamCandidates(
                    for: track,
                    quality: self.storage.effectiveAudioQuality,
                    customScClientId: self.storage.settings.customSoundCloudClientId,
                    forceRefresh: false
                )
                try Task.checkCancellation()

                let preferred = candidates.first(where: { !$0.isHls }) ?? candidates.first
                guard let chosen = preferred else {
                    throw NSError(domain: "Offline", code: 404, userInfo: [NSLocalizedDescriptionKey: "Không có luồng tải phù hợp."])
                }

                self.activeProgress[track.id] = 0.15
                let audioData: Data
                let ext: String
                if chosen.isHls && track.source == .soundcloud {
                    audioData = try await SoundCloudService.shared.fetchMergedHlsAudioData(m3u8Url: chosen.streamUrl)
                    ext = chosen.mimeType.lowercased().contains("mp4") ? "m4a" : "mp3"
                } else if chosen.isHls {
                    throw NSError(domain: "Offline", code: 415, userInfo: [NSLocalizedDescriptionKey: "Bài hát này chỉ phát trực tuyến HLS, chưa hỗ trợ lưu file."])
                } else {
                    audioData = try await self.downloadFileData(urlString: chosen.streamUrl, userAgent: chosen.requestUserAgent) { pct in
                        Task { @MainActor in
                            guard !self.userPausedIds.contains(track.id) else { return }
                            self.activeProgress[track.id] = max(0.15, min(0.95, pct))
                            if var cur = self.storage.offlineDownload(for: track.id), cur.status == .downloading {
                                cur.progressPercent = Int(pct * 100)
                                self.storage.setOfflineDownload(cur)
                            }
                        }
                    }
                    ext = chosen.mimeType.lowercased().contains("mpeg") ? "mp3" : "m4a"
                }

                try Task.checkCancellation()
                let hash = Insecure.SHA1.hash(data: Data(track.id.utf8)).map { String(format: "%02x", $0) }.joined()
                let fileName = "\(hash).\(ext)"
                let dest = Self.offlineDirectory.appendingPathComponent(fileName)
                try audioData.write(to: dest, options: [.atomic])

                let coverFileName = await self.downloadCoverImage(trackIdHash: hash, urlString: track.thumbnailUrl)

                self.storage.setOfflineDownload(OfflineDownloadRecord(
                    trackId: track.id,
                    fileName: fileName,
                    coverFileName: coverFileName,
                    byteSize: Int64(audioData.count),
                    downloadedAt: TimeFormatters.nowMs(),
                    status: .completed,
                    progressPercent: 100,
                    errorMessage: nil
                ))
            } catch is CancellationError {
                // Handled by pauseDownload or removeDownload
            } catch {
                if !self.userPausedIds.contains(track.id) {
                    self.storage.setOfflineDownload(OfflineDownloadRecord(
                        trackId: track.id,
                        fileName: "",
                        coverFileName: nil,
                        byteSize: 0,
                        downloadedAt: TimeFormatters.nowMs(),
                        status: .failed,
                        progressPercent: 0,
                        errorMessage: error.localizedDescription
                    ))
                }
            }
        }
        activeTasks[track.id] = task
    }

    func pauseDownload(trackId: String) {
        userPausedIds.insert(trackId)
        activeTasks[trackId]?.cancel()
        activeTasks.removeValue(forKey: trackId)
        activeProgress.removeValue(forKey: trackId)
        if var rec = storage.offlineDownload(for: trackId), rec.status != .completed {
            rec.status = .paused
            rec.errorMessage = "Đã tạm dừng"
            storage.setOfflineDownload(rec)
        }
    }

    func resumeDownload(trackId: String) {
        guard let track = storage.track(for: trackId) else { return }
        download(track)
    }

    func resumeAllPaused() {
        for rec in storage.allOfflineDownloads where rec.status == .paused || rec.status == .failed {
            if let t = storage.track(for: rec.trackId) {
                download(t)
            }
        }
    }

    func downloadPlaylist(tracks: [Track]) {
        for t in tracks where t.source != .local {
            if localAudioURL(for: t.id) == nil {
                download(t)
            }
        }
    }

    func deletePlaylistDownloads(tracks: [Track]) {
        for t in tracks {
            if storage.offlineDownload(for: t.id) != nil {
                removeDownload(trackId: t.id)
            }
        }
    }

    func removeDownload(trackId: String) {
        userPausedIds.remove(trackId)
        activeTasks[trackId]?.cancel()
        activeTasks.removeValue(forKey: trackId)
        activeProgress.removeValue(forKey: trackId)
        if let rec = storage.offlineDownload(for: trackId) {
            if !rec.fileName.isEmpty {
                try? FileManager.default.removeItem(at: Self.offlineDirectory.appendingPathComponent(rec.fileName))
            }
            if let cov = rec.coverFileName, !cov.isEmpty {
                try? FileManager.default.removeItem(at: Self.offlineDirectory.appendingPathComponent(cov))
            }
        }
        storage.removeOfflineDownload(trackId: trackId)
    }

    func clearAllDownloads() {
        for tid in Array(activeTasks.keys) { activeTasks[tid]?.cancel() }
        activeTasks.removeAll()
        activeProgress.removeAll()
        userPausedIds.removeAll()
        for rec in storage.allOfflineDownloads {
            if !rec.fileName.isEmpty {
                try? FileManager.default.removeItem(at: Self.offlineDirectory.appendingPathComponent(rec.fileName))
            }
            if let cov = rec.coverFileName, !cov.isEmpty {
                try? FileManager.default.removeItem(at: Self.offlineDirectory.appendingPathComponent(cov))
            }
            storage.removeOfflineDownload(trackId: rec.trackId)
        }
    }

    private func downloadCoverImage(trackIdHash: String, urlString: String) async -> String? {
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return nil }
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count > 100 && data.count < 6 * 1024 * 1024 else { return nil }
        let name = "\(trackIdHash).cover.jpg"
        let dest = Self.offlineDirectory.appendingPathComponent(name)
        do {
            try data.write(to: dest, options: [.atomic])
            return name
        } catch {
            return nil
        }
    }

    private func downloadFileData(
        urlString: String,
        userAgent: String?,
        onProgress: @escaping (Double) -> Void
    ) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "Offline", code: 400, userInfo: [NSLocalizedDescriptionKey: "Link tải không hợp lệ."])
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 45
        if let ua = userAgent, !ua.isEmpty {
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw NSError(domain: "Offline", code: code, userInfo: [NSLocalizedDescriptionKey: "Tải xuống lỗi HTTP \(code)"])
        }
        let expected = resp.expectedContentLength
        var data = Data()
        if expected > 0 { data.reserveCapacity(Int(expected)) }
        var chunkCount = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            data.append(byte)
            chunkCount += 1
            if expected > 0 && chunkCount % 32_768 == 0 {
                onProgress(Double(data.count) / Double(expected))
            }
        }
        return data
    }
}
