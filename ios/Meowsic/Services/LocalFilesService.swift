import AVFoundation
import CryptoKit
import Foundation

enum LocalFilesService {
    static let supportedExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "caf", "aiff", "mp4"]

    static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    }

    static var localMusicDirectory: URL {
        let dir = documentsDirectory.appendingPathComponent("LocalMusic", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func resolveFileURL(for relativePath: String) -> URL {
        documentsDirectory.appendingPathComponent(relativePath)
    }

    static func importAudioFiles(from urls: [URL]) async -> [Track] {
        let fm = FileManager.default
        let destDir = localMusicDirectory
        var imported: [Track] = []

        for srcUrl in urls {
            let accessing = srcUrl.startAccessingSecurityScopedResource()
            defer {
                if accessing { srcUrl.stopAccessingSecurityScopedResource() }
            }

            let ext = srcUrl.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else { continue }

            let fileName = srcUrl.lastPathComponent
            var destUrl = destDir.appendingPathComponent(fileName)
            if fm.fileExists(atPath: destUrl.path) {
                let stem = srcUrl.deletingPathExtension().lastPathComponent
                destUrl = destDir.appendingPathComponent("\(stem)_\(Int(Date().timeIntervalSince1970)).\(ext)")
            }

            do {
                try fm.copyItem(at: srcUrl, to: destUrl)
                let rel = "LocalMusic/\(destUrl.lastPathComponent)"
                if let track = await readTrackMetadata(fileURL: destUrl, relativePath: rel) {
                    imported.append(track)
                }
            } catch {
                continue
            }
        }
        return imported
    }

    static func scanLocalTracks() async -> [Track] {
        let fm = FileManager.default
        let docs = documentsDirectory
        let localDir = localMusicDirectory
        var candidates: [(url: URL, relativePath: String)] = []

        if let rootItems = try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for item in rootItems {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir { continue }
                if supportedExtensions.contains(item.pathExtension.lowercased()) {
                    candidates.append((item, item.lastPathComponent))
                }
            }
        }

        if let subItems = try? fm.contentsOfDirectory(at: localDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for item in subItems {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir { continue }
                if supportedExtensions.contains(item.pathExtension.lowercased()) {
                    candidates.append((item, "LocalMusic/\(item.lastPathComponent)"))
                }
            }
        }

        var tracks: [Track] = []
        for entry in candidates {
            if let t = await readTrackMetadata(fileURL: entry.url, relativePath: entry.relativePath) {
                tracks.append(t)
            }
        }
        return tracks.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    static func deleteLocalTrack(_ track: Track) {
        guard track.source == .local, let rel = track.localFileName else { return }
        let url = resolveFileURL(for: rel)
        try? FileManager.default.removeItem(at: url)
    }

    private static func readTrackMetadata(fileURL: URL, relativePath: String) async -> Track? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let asset = AVURLAsset(url: fileURL)
        var title = fileURL.deletingPathExtension().lastPathComponent
        var artist = "Nhạc trong máy"
        var album = ""
        var durationMs: Int64 = 0

        if let duration = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite && seconds > 0 {
                durationMs = Int64(seconds * 1000)
            }
        }

        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                guard let key = item.commonKey else { continue }
                if let val = try? await item.load(.stringValue), !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    switch key {
                    case .commonKeyTitle: title = val.trimmingCharacters(in: .whitespacesAndNewlines)
                    case .commonKeyArtist: artist = val.trimmingCharacters(in: .whitespacesAndNewlines)
                    case .commonKeyAlbumName: album = val.trimmingCharacters(in: .whitespacesAndNewlines)
                    default: break
                    }
                }
            }
        }

        let digest = Insecure.SHA1.hash(data: Data(relativePath.utf8))
        let sourceId = digest.map { String(format: "%02x", $0) }.joined()
        return Track(
            source: .local,
            sourceId: sourceId,
            title: title,
            artist: artist,
            durationMs: durationMs,
            thumbnailUrl: "",
            album: album,
            localFileName: relativePath,
            downloadAllowed: false
        )
    }
}
