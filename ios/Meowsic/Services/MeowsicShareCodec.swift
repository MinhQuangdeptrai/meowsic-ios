import Foundation
import zlib

/// Byte-compatible encoder/decoder for `meowsic://track`, `meowsic://playlist`,
/// and `meowsic://friend` codes shared with Android and PC (`shareCodec.js`).
enum MeowsicShareCodec {
    static let playlistPrefix = "meowsic://playlist?d="
    static let trackPrefix = "meowsic://track?d="
    static let friendPrefix = "meowsic://friend?d="

    private static let maxPlaylistTracks = 60
    private static let maxFriendPlaylists = 8
    private static let maxFriendPlaylistTracks = 35

    private static let playlistRegex = try? NSRegularExpression(pattern: "meowsic://playlist\\?d=([A-Za-z0-9_-]+)", options: [])
    private static let trackRegex = try? NSRegularExpression(pattern: "meowsic://track\\?d=([A-Za-z0-9_-]+)", options: [])
    private static let friendRegex = try? NSRegularExpression(pattern: "meowsic://friend\\?d=([A-Za-z0-9_-]+)", options: [])

    static func isPlaylistCode(_ input: String) -> Bool { extractPayload(input, regex: playlistRegex) != nil }
    static func isTrackCode(_ input: String) -> Bool { extractPayload(input, regex: trackRegex) != nil }
    static func isFriendCode(_ input: String) -> Bool { extractPayload(input, regex: friendRegex) != nil }

    static func buildTrackShareLink(_ track: Track) -> String {
        if track.source == .youtube {
            return "https://youtu.be/\(track.sourceId)"
        }
        let raw = serializeTrackLine(track)
        guard let compressed = gzipCompress(Data(raw.utf8)) else { return raw }
        return "\(trackPrefix)\(toBase64Url(compressed))"
    }

    static func buildTrackShareText(_ track: Track) -> String {
        "\(track.title) - \(track.artist)\n\(buildTrackShareLink(track))"
    }

    static func encodePlaylist(name: String, tracks: [Track]) -> String? {
        let shareable = tracks.filter { $0.source != .local }.prefix(maxPlaylistTracks)
        var lines = [sanitizeField(name.isEmpty ? "Playlist Meowsic" : name)]
        for t in shareable {
            lines.append(serializeTrackLine(t))
        }
        let text = lines.joined(separator: "\n") + "\n"
        guard let compressed = gzipCompress(Data(text.utf8)) else { return nil }
        return "\(playlistPrefix)\(toBase64Url(compressed))"
    }

    static func buildPlaylistShareText(name: String, tracks: [Track]) -> String {
        let code = encodePlaylist(name: name, tracks: tracks) ?? ""
        return "Playlist \"\(name)\" (\(tracks.count) bài) trên Meowsic:\n\(code)"
    }

    static func decodeTrack(_ rawInput: String) -> Track? {
        guard let b64 = extractPayload(rawInput, regex: trackRegex),
              let compressed = fromBase64Url(b64),
              let raw = gzipDecompress(compressed),
              let text = String(data: raw, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        return parseTrackLine(text)
    }

    static func decodePlaylist(_ rawInput: String) -> SharedPlaylistPayload? {
        guard let b64 = extractPayload(rawInput, regex: playlistRegex),
              let compressed = fromBase64Url(b64),
              let raw = gzipDecompress(compressed),
              let text = String(data: raw, encoding: .utf8) else {
            return nil
        }
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return nil }
        let name = lines[0].trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        var tracks: [Track] = []
        for line in lines.dropFirst() {
            if let t = parseTrackLine(line), seen.insert(t.id).inserted {
                tracks.append(t)
            }
        }
        guard !tracks.isEmpty else { return nil }
        return SharedPlaylistPayload(name: name.isEmpty ? "Playlist chia sẻ" : name, tracks: tracks)
    }

    static func encodeFriendProfile(profile: UserProfile, playlists: [(name: String, tracks: [Track])]) -> String? {
        let avatar = (profile.avatar.lowercased().hasPrefix("http://") || profile.avatar.lowercased().hasPrefix("https://"))
            ? sanitizeField(profile.avatar)
            : ""
        var lines = [
            [
                "F",
                sanitizeField(profile.userId),
                sanitizeField(profile.email),
                sanitizeField(profile.displayName.isEmpty ? "Người dùng Meowsic" : profile.displayName),
                avatar
            ].joined(separator: "\t")
        ]
        for pl in playlists.prefix(maxFriendPlaylists) {
            let shareable = pl.tracks.filter { $0.source != .local }.prefix(maxFriendPlaylistTracks)
            if !shareable.isEmpty {
                lines.append("P\t\(sanitizeField(pl.name.isEmpty ? "Playlist" : pl.name))")
                for t in shareable {
                    lines.append("T\t\(serializeTrackLine(t))")
                }
            }
        }
        let text = lines.joined(separator: "\n") + "\n"
        guard let compressed = gzipCompress(Data(text.utf8)) else { return nil }
        return "\(friendPrefix)\(toBase64Url(compressed))"
    }

    static func decodeFriendProfile(_ rawInput: String) -> SharedFriendPayload? {
        guard let b64 = extractPayload(rawInput, regex: friendRegex),
              let compressed = fromBase64Url(b64),
              let raw = gzipDecompress(compressed),
              let text = String(data: raw, encoding: .utf8) else {
            return nil
        }
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let header = lines.first(where: { $0.hasPrefix("F\t") }) else { return nil }
        let parts = header.components(separatedBy: "\t")
        guard parts.count >= 4 else { return nil }
        let userId = parts[1].trimmingCharacters(in: .whitespaces)
        let email = parts[2].trimmingCharacters(in: .whitespaces)
        let displayName = parts[3].trimmingCharacters(in: .whitespaces)
        let avatarUrl = parts.count > 4 ? parts[4].trimmingCharacters(in: .whitespaces) : ""
        guard !(userId.isEmpty && email.isEmpty) else { return nil }

        let playlists = parsePlaylistsBlock(Array(lines.dropFirst()))
        return SharedFriendPayload(
            userId: userId.isEmpty ? "google:\(email.lowercased())" : userId,
            email: email,
            displayName: displayName.isEmpty ? "Bạn bè" : displayName,
            avatarUrl: avatarUrl,
            playlists: playlists
        )
    }

    // MARK: - Private Serialization

    private static func sanitizeField(_ value: String) -> String {
        value.replacingOccurrences(of: "[\t\n\r]", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func serializeTrackLine(_ track: Track) -> String {
        let code: String
        switch track.source {
        case .youtube: code = "y"
        case .soundcloud: code = "s"
        case .tiktok: code = "t"
        case .local: code = "l"
        }
        let defaultYtThumb = "https://i.ytimg.com/vi/\(track.sourceId)/hqdefault.jpg"
        let compactThumb = (track.source == .youtube && (track.thumbnailUrl.contains("i.ytimg.com/vi/\(track.sourceId)/") || track.thumbnailUrl == defaultYtThumb))
            ? ""
            : sanitizeField(track.thumbnailUrl)
        return [
            code,
            sanitizeField(track.sourceId),
            sanitizeField(String(track.title.prefix(120))),
            sanitizeField(String(track.artist.prefix(80))),
            String(max(0, track.durationMs)),
            compactThumb
        ].joined(separator: "\t")
    }

    private static func parseTrackLine(_ line: String) -> Track? {
        let parts = line.components(separatedBy: "\t")
        guard parts.count >= 5 else { return nil }
        let code = parts[0].trimmingCharacters(in: .whitespaces)
        let source: MusicSource
        switch code {
        case "y": source = .youtube
        case "s": source = .soundcloud
        case "t": source = .tiktok
        case "l": source = .local
        default: return nil
        }
        let sourceId = parts[1].trimmingCharacters(in: .whitespaces)
        guard !sourceId.isEmpty else { return nil }
        let title = parts[2].trimmingCharacters(in: .whitespaces)
        let artist = parts[3].trimmingCharacters(in: .whitespaces)
        let durationMs = max(0, Int64(parts[4].trimmingCharacters(in: .whitespaces)) ?? 0)
        let rawThumb = parts.count > 5 ? parts[5].trimmingCharacters(in: .whitespaces) : ""
        let thumb = (rawThumb.isEmpty && source == .youtube)
            ? "https://i.ytimg.com/vi/\(sourceId)/hqdefault.jpg"
            : rawThumb
        return Track(
            source: source,
            sourceId: sourceId,
            title: title.isEmpty ? "Không rõ tiêu đề" : title,
            artist: artist.isEmpty ? source.label : artist,
            durationMs: durationMs,
            thumbnailUrl: thumb,
            downloadAllowed: source != .local
        )
    }

    private static func parsePlaylistsBlock(_ lines: [String]) -> [SharedPlaylistPayload] {
        var result: [SharedPlaylistPayload] = []
        var currentName: String?
        var currentTracks: [Track] = []
        func flush() {
            if let name = currentName, !currentTracks.isEmpty {
                var seen = Set<String>()
                let deduped = currentTracks.filter { seen.insert($0.id).inserted }
                result.append(SharedPlaylistPayload(name: name, tracks: deduped))
            }
        }
        for line in lines {
            if line.hasPrefix("P\t") {
                flush()
                let n = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                currentName = n.isEmpty ? "Playlist" : n
                currentTracks = []
            } else if line.hasPrefix("T\t"), currentName != nil {
                if let t = parseTrackLine(String(line.dropFirst(2))) {
                    currentTracks.append(t)
                }
            }
        }
        flush()
        return result
    }

    private static func extractPayload(_ raw: String, regex: NSRegularExpression?) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex else { return nil }
        let r = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: r),
              let gr = Range(match.range(at: 1), in: trimmed) else { return nil }
        return String(trimmed[gr])
    }

    private static func toBase64Url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func fromBase64Url(_ str: String) -> Data? {
        var b64 = str.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64.append("=") }
        return Data(base64Encoded: b64)
    }

    // MARK: - RFC 1952 GZIP via zlib

    static func gzipCompress(_ input: Data) -> Data? {
        guard !input.isEmpty else { return nil }
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            MAX_WBITS + 16,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let result: Int32 = input.withUnsafeBytes { rawIn in
            guard let inBase = rawIn.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer(mutating: inBase)
            stream.avail_in = uInt(input.count)

            while true {
                let status = buffer.withUnsafeMutableBytes { rawOut -> Int32 in
                    guard let outBase = rawOut.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
                    stream.next_out = outBase
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let have = chunkSize - Int(stream.avail_out)
                if have > 0 { output.append(buffer, count: have) }
                if status == Z_STREAM_END { return Z_OK }
                if status != Z_OK && status != Z_BUF_ERROR { return status }
                if stream.avail_out != 0 && status == Z_OK { return Z_OK }
            }
        }
        return result == Z_OK ? output : nil
    }

    static func gzipDecompress(_ input: Data) -> Data? {
        guard !input.isEmpty else { return nil }
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 32,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let result: Int32 = input.withUnsafeBytes { rawIn in
            guard let inBase = rawIn.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer(mutating: inBase)
            stream.avail_in = uInt(input.count)

            while true {
                let status = buffer.withUnsafeMutableBytes { rawOut -> Int32 in
                    guard let outBase = rawOut.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
                    stream.next_out = outBase
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let have = chunkSize - Int(stream.avail_out)
                if have > 0 { output.append(buffer, count: have) }
                if status == Z_STREAM_END { return Z_OK }
                if status != Z_OK { return status }
            }
        }
        return result == Z_OK ? output : nil
    }
}
