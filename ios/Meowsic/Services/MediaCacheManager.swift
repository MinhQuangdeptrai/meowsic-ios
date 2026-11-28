import CryptoKit
import Foundation

/// 400 MB LRU progressive audio stream cache matching pc/lib/cacheAndOffline.js
@MainActor
final class MediaCacheManager: ObservableObject {
    static let maxCacheBytes: Int64 = 400 * 1024 * 1024

    @Published private(set) var totalCachedBytes: Int64 = 0

    private let cacheDir: URL
    private var activeCacheTasks: [String: Task<Void, Never>] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.cacheDir = caches.appendingPathComponent("MeowsicAudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        recalculateSize()
    }

    func cachedFileURL(for trackId: String) -> URL? {
        for ext in ["m4a", "mp3", "mp4"] {
            let url = cacheFileURL(trackId: trackId, ext: ext)
            if FileManager.default.fileExists(atPath: url.path) {
                let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                if size > 16_384 {
                    try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
                    return url
                }
            }
        }
        return nil
    }

    func cacheStreamInBackground(trackId: String, stream: ResolvedAudioStream) {
        guard !stream.isLocalFile && !stream.isHls else { return }
        if cachedFileURL(for: trackId) != nil { return }
        if activeCacheTasks[trackId] != nil { return }
        guard let url = URL(string: stream.streamUrl) else { return }

        let ext = stream.mimeType.lowercased().contains("mpeg") ? "mp3" : "m4a"
        let destUrl = cacheFileURL(trackId: trackId, ext: ext)
        let tmpUrl = cacheDir.appendingPathComponent("\(trackHash(trackId)).tmp")

        let task = Task { [weak self] in
            defer { self?.activeCacheTasks.removeValue(forKey: trackId) }
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 40
                if let ua = stream.requestUserAgent, !ua.isEmpty {
                    req.setValue(ua, forHTTPHeaderField: "User-Agent")
                }
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard !Task.isCancelled,
                      let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      data.count > 16_384 else { return }
                try data.write(to: tmpUrl, options: [.atomic])
                if FileManager.default.fileExists(atPath: destUrl.path) {
                    try? FileManager.default.removeItem(at: destUrl)
                }
                try FileManager.default.moveItem(at: tmpUrl, to: destUrl)
                self?.evictIfNeeded()
            } catch {
                try? FileManager.default.removeItem(at: tmpUrl)
            }
        }
        activeCacheTasks[trackId] = task
    }

    func clearAll() {
        for task in activeCacheTasks.values { task.cancel() }
        activeCacheTasks.removeAll()
        if let items = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) {
            for item in items {
                try? FileManager.default.removeItem(at: item)
            }
        }
        totalCachedBytes = 0
    }

    func recalculateSize() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            totalCachedBytes = 0
            return
        }
        var total: Int64 = 0
        for item in items where !item.lastPathComponent.hasSuffix(".tmp") {
            let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        totalCachedBytes = total
    }

    private func evictIfNeeded() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }

        struct Entry { let url: URL; let size: Int64; let mtime: Date }
        var entries: [Entry] = []
        var total: Int64 = 0

        for item in items where !item.lastPathComponent.hasSuffix(".tmp") {
            let vals = try? item.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = Int64(vals?.fileSize ?? 0)
            let dt = vals?.contentModificationDate ?? Date.distantPast
            total += sz
            entries.append(Entry(url: item, size: sz, mtime: dt))
        }

        if total > Self.maxCacheBytes {
            entries.sort { $0.mtime < $1.mtime }
            let target = Int64(Double(Self.maxCacheBytes) * 0.90)
            for entry in entries {
                if total <= target { break }
                try? fm.removeItem(at: entry.url)
                total -= entry.size
            }
        }
        totalCachedBytes = max(0, total)
    }

    private func trackHash(_ trackId: String) -> String {
        Insecure.SHA1.hash(data: Data(trackId.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func cacheFileURL(trackId: String, ext: String) -> URL {
        cacheDir.appendingPathComponent("\(trackHash(trackId)).\(ext)")
    }
}
