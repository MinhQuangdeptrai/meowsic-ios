import Foundation

enum ResolvedInputResult {
    case track(Track)
    case playlist(SharedPlaylistPayload)
    case friend(SharedFriendPayload)
}

actor CompositeSourceService {
    static let shared = CompositeSourceService()

    func search(
        query: String,
        filter: SourceFilter,
        pageToken: String? = nil,
        localTracks: [Track] = [],
        customScClientId: String = ""
    ) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        switch filter {
        case .local:
            let filtered = filterLocalTracks(localTracks, query: trimmed)
            return SearchPage(tracks: filtered, nextPageToken: nil)

        case .youtube:
            return try await YouTubeService.shared.search(query: trimmed, pageToken: pageToken)

        case .soundcloud:
            return try await SoundCloudService.shared.search(query: trimmed, pageToken: pageToken, customClientId: customScClientId)

        case .tiktok:
            return try await TikTokService.shared.search(query: trimmed, pageToken: pageToken, customScClientId: customScClientId)

        case .all:
            if let pageToken {
                if pageToken.hasPrefix("yt:") {
                    let yt = try await YouTubeService.shared.search(query: trimmed, pageToken: String(pageToken.dropFirst(3)))
                    return SearchPage(tracks: yt.tracks, nextPageToken: yt.nextPageToken.map { "yt:\($0)" })
                }
                if pageToken.hasPrefix("sc:") {
                    let sc = try await SoundCloudService.shared.search(query: trimmed, pageToken: String(pageToken.dropFirst(3)), customClientId: customScClientId)
                    return SearchPage(tracks: sc.tracks, nextPageToken: sc.nextPageToken.map { "sc:\($0)" })
                }
            }

            async let ytTask = YouTubeService.shared.search(query: trimmed, pageToken: nil)
            async let scTask = SoundCloudService.shared.search(query: trimmed, pageToken: nil, customClientId: customScClientId)

            let ytRes = (try? await ytTask) ?? SearchPage(tracks: [], nextPageToken: nil)
            let scRes = (try? await scTask) ?? SearchPage(tracks: [], nextPageToken: nil)
            let localMatches = trimmed.isEmpty ? [] : filterLocalTracks(localTracks, query: trimmed)

            var merged: [Track] = []
            var seen = Set<String>()
            for t in localMatches where seen.insert(t.id).inserted { merged.append(t) }
            let maxCount = max(ytRes.tracks.count, scRes.tracks.count)
            for i in 0..<maxCount {
                if i < ytRes.tracks.count, seen.insert(ytRes.tracks[i].id).inserted {
                    merged.append(ytRes.tracks[i])
                }
                if i < scRes.tracks.count, seen.insert(scRes.tracks[i].id).inserted {
                    merged.append(scRes.tracks[i])
                }
            }

            let nextTok: String? = ytRes.nextPageToken.map { "yt:\($0)" } ?? scRes.nextPageToken.map { "sc:\($0)" }
            return SearchPage(tracks: merged, nextPageToken: nextTok)
        }
    }

    func resolveStreamCandidates(
        for track: Track,
        quality: AudioQuality,
        customScClientId: String,
        forceRefresh: Bool
    ) async throws -> [ResolvedAudioStream] {
        let metered = NetworkMonitor.shared.isMetered
        switch track.source {
        case .local:
            guard let rel = track.localFileName else {
                throw NSError(domain: "Local", code: 404, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy file nhạc trong máy."])
            }
            let url = LocalFilesService.resolveFileURL(for: rel)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw NSError(domain: "Local", code: 404, userInfo: [NSLocalizedDescriptionKey: "File nhạc không còn tồn tại trong thư mục Meowsic."])
            }
            return [
                ResolvedAudioStream(
                    trackId: track.id,
                    streamUrl: url.absoluteString,
                    mimeType: "audio/mpeg",
                    codec: "local",
                    bitrateKbps: 320,
                    expiresAtEpochMs: Int64.max,
                    isLocalFile: true,
                    isHls: false,
                    requestUserAgent: nil,
                    clientName: "LOCAL"
                )
            ]

        case .youtube:
            return try await YouTubeService.shared.resolveStreamCandidates(
                sourceId: track.sourceId,
                quality: quality,
                isMetered: metered,
                forceRefresh: forceRefresh
            )

        case .soundcloud:
            return try await SoundCloudService.shared.resolveStreamCandidates(
                sourceId: track.sourceId,
                quality: quality,
                isMetered: metered,
                forceRefresh: forceRefresh,
                customClientId: customScClientId
            )

        case .tiktok:
            return try await TikTokService.shared.resolveStreamCandidates(
                sourceId: track.sourceId,
                quality: quality,
                isMetered: metered,
                forceRefresh: forceRefresh,
                customScClientId: customScClientId
            )
        }
    }

    func invalidateStream(for track: Track) async {
        switch track.source {
        case .youtube: await YouTubeService.shared.invalidateStream(trackId: track.id)
        case .soundcloud: await SoundCloudService.shared.invalidateStream(trackId: track.id)
        case .tiktok: await TikTokService.shared.invalidateStream(trackId: track.id)
        case .local: break
        }
    }

    func resolveVideoCandidates(
        for track: Track,
        quality: AudioQuality,
        forceRefresh: Bool = false
    ) async throws -> [ResolvedVideoStream] {
        switch track.source {
        case .youtube:
            return try await YouTubeService.shared.resolveVideoCandidates(sourceId: track.sourceId, quality: quality, forceRefresh: forceRefresh)
        case .tiktok:
            return try await TikTokService.shared.resolveVideoCandidates(sourceId: track.sourceId, quality: quality, forceRefresh: forceRefresh)
        case .soundcloud, .local:
            return []
        }
    }

    func fetchRelatedTracks(for track: Track, customScClientId: String) async -> [Track] {
        switch track.source {
        case .youtube:
            return await YouTubeService.shared.fetchRelatedTracks(videoIdOrUrl: track.sourceId)
        case .soundcloud:
            return await SoundCloudService.shared.fetchRelatedTracks(sourceId: track.sourceId, customClientId: customScClientId)
        case .tiktok:
            return await TikTokService.shared.fetchRelatedTracks(sourceId: track.sourceId, customScClientId: customScClientId)
        case .local:
            return []
        }
    }

    func resolveInput(_ rawInput: String, customScClientId: String = "") async throws -> ResolvedInputResult {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "Resolver", code: 400, userInfo: [NSLocalizedDescriptionKey: "Vui lòng nhập hoặc dán link bài hát."])
        }

        if MeowsicShareCodec.isPlaylistCode(trimmed), let pl = MeowsicShareCodec.decodePlaylist(trimmed) {
            return .playlist(pl)
        }
        if MeowsicShareCodec.isFriendCode(trimmed), let fr = MeowsicShareCodec.decodeFriendProfile(trimmed) {
            return .friend(fr)
        }
        if MeowsicShareCodec.isTrackCode(trimmed), let tr = MeowsicShareCodec.decodeTrack(trimmed) {
            return .track(tr)
        }

        // Extract first http(s) URL if wrapped inside share text
        let extractedUrl: String = {
            if let r = trimmed.range(of: "https?://[^\\s]+", options: .regularExpression) {
                return String(trimmed[r])
            }
            return trimmed
        }()

        if let url = URL(string: extractedUrl), let host = url.host?.lowercased() {
            if await YouTubeService.shared.isYouTubeHost(host) {
                return .track(try await YouTubeService.shared.resolveTrackInfo(videoIdOrUrl: extractedUrl))
            }
            if await SoundCloudService.shared.isSoundCloudHost(host) {
                return .track(try await SoundCloudService.shared.resolveTrackInfo(trackUrlOrSourceId: extractedUrl, customClientId: customScClientId))
            }
            if await TikTokService.shared.isTikTokHost(host) {
                return .track(try await TikTokService.shared.resolveTrackInfo(rawUrlOrId: extractedUrl))
            }
        }

        if await YouTubeService.shared.isValidVideoId(extractedUrl) {
            return .track(try await YouTubeService.shared.resolveTrackInfo(videoIdOrUrl: extractedUrl))
        }

        throw NSError(domain: "Resolver", code: 422, userInfo: [NSLocalizedDescriptionKey: "Chưa nhận diện được link YouTube, SoundCloud, TikTok hoặc mã Meowsic."])
    }

    private func filterLocalTracks(_ tracks: [Track], query: String) -> [Track] {
        guard !query.isEmpty && query != "*" else { return tracks }
        let q = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return tracks.filter {
            $0.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(q) ||
            $0.artist.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(q)
        }
    }
}
