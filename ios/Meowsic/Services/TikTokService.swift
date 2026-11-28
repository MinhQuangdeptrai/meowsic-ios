import Foundation

actor TikTokService {
    static let shared = TikTokService()

    private let mobileUA = "com.zhiliaoapp.musically/300904 (2018111632; U; Android 10; en_US; Pixel 4; Build/QQ3A.200805.001; Cronet/58.0.2991.0)"
    private let feedBase = "https://api16-normal-useast5.tiktokv.us/aweme/v1/feed/"
    private let idInUrlRegex = try? NSRegularExpression(pattern: "/(?:video|photo|v)/(\\d{17,21})", options: [.caseInsensitive])
    private let strictIdRegex = try? NSRegularExpression(pattern: "^\\d{17,21}$", options: [])
    private let fallbackIdRegex = try? NSRegularExpression(pattern: "\\b(\\d{17,21})\\b", options: [])
    private let originalSoundRegex = try? NSRegularExpression(
        pattern: "^(?:original\\s*sound|nhạc\\s*nền|âm\\s*thanh\\s*gốc|оригинальный\\s*звук|suara\\s*asli|som\\s*original)\\b",
        options: [.caseInsensitive]
    )

    private struct NativeStreams {
        let fetchedAt: Int64
        let expiresAtEpochMs: Int64
        let audioUrls: [String]
        let videoUrls: [String]
    }

    private var nativeStreamCache: [String: NativeStreams] = [:]
    private var relatedCache: [String: (tracks: [Track], fetchedAt: Int64)] = [:]

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    nonisolated func isTikTokHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "tiktok.com" || h == "www.tiktok.com" || h == "m.tiktok.com" ||
               h == "vm.tiktok.com" || h == "vt.tiktok.com"
    }

    nonisolated func extractAwemeId(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let r = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        if let strict = strictIdRegex, strict.firstMatch(in: trimmed, options: [], range: r) != nil {
            return trimmed
        }
        if let urlRe = idInUrlRegex,
           let m = urlRe.firstMatch(in: trimmed, options: [], range: r),
           let gr = Range(m.range(at: 1), in: trimmed) {
            return String(trimmed[gr])
        }
        if let fbRe = fallbackIdRegex,
           let m = fbRe.firstMatch(in: trimmed, options: [], range: r),
           let gr = Range(m.range(at: 1), in: trimmed) {
            return String(trimmed[gr])
        }
        return nil
    }

    func invalidateStream(trackId: String) {
        let sid = trackId.hasPrefix("TIKTOK:") ? String(trackId.dropFirst(7)) : trackId
        if sid.hasPrefix("yt:") {
            Task { await YouTubeService.shared.invalidateStream(trackId: "YOUTUBE:\(sid.dropFirst(3))") }
        } else {
            nativeStreamCache.removeValue(forKey: sid)
        }
    }

    func search(query: String, pageToken: String? = nil, customScClientId: String = "") async throws -> SearchPage {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let isStrictId = extractAwemeId(cleanQuery) == cleanQuery && !cleanQuery.isEmpty
        if cleanQuery.localizedCaseInsensitiveContains("tiktok.com") || isStrictId {
            let track = try await resolveTrackInfo(rawUrlOrId: cleanQuery)
            let rel = relatedCache[track.sourceId]?.tracks ?? []
            return SearchPage(tracks: [track] + rel, nextPageToken: nil)
        }

        let isTrendingEmpty = cleanQuery.isEmpty || cleanQuery == "*"
        let effectiveQuery: String
        if isTrendingEmpty {
            effectiveQuery = "nhạc xu hướng tiktok việt nam"
        } else if cleanQuery.range(of: "\\b(?:tiktok|douyin)\\b", options: [.regularExpression, .caseInsensitive]) != nil {
            effectiveQuery = cleanQuery
        } else {
            effectiveQuery = "\(cleanQuery) nhạc tiktok"
        }

        let ytToken = (pageToken?.hasPrefix("yt:") == true) ? String(pageToken!.dropFirst(3)) : nil
        let scToken = (pageToken?.hasPrefix("sc:") == true) ? String(pageToken!.dropFirst(3)) : nil

        async let ytTask: SearchPage = {
            if pageToken == nil || ytToken != nil {
                return (try? await YouTubeService.shared.search(query: effectiveQuery, pageToken: ytToken)) ?? SearchPage(tracks: [], nextPageToken: nil)
            }
            return SearchPage(tracks: [], nextPageToken: nil)
        }()

        async let scTask: SearchPage = {
            if pageToken == nil || scToken != nil {
                return (try? await SoundCloudService.shared.search(query: effectiveQuery, pageToken: scToken, customClientId: customScClientId)) ?? SearchPage(tracks: [], nextPageToken: nil)
            }
            return SearchPage(tracks: [], nextPageToken: nil)
        }()

        let (ytRes, scRes) = await (ytTask, scTask)
        let ytTracks = ytRes.tracks.compactMap { wrapTrackAsTikTok($0, prefix: "yt") }
        let scTracks = scRes.tracks.compactMap { wrapTrackAsTikTok($0, prefix: "sc") }

        let nextToken: String?
        if let ytNext = ytRes.nextPageToken {
            nextToken = "yt:\(ytNext)"
        } else if let scNext = scRes.nextPageToken {
            nextToken = "sc:\(scNext)"
        } else {
            nextToken = nil
        }

        return SearchPage(tracks: interleave(ytTracks, scTracks), nextPageToken: nextToken)
    }

    func resolveTrackInfo(rawUrlOrId: String) async throws -> Track {
        let awemeId = try await expandTikTokUrl(rawUrlOrId)
        guard let awemeId, !awemeId.isEmpty else {
            throw NSError(domain: "TikTok", code: 400, userInfo: [NSLocalizedDescriptionKey: "Link TikTok không hợp lệ (không tìm thấy mã video)."])
        }
        let (target, related) = try await fetchAwemeFeedById(awemeId)
        guard let track = mapAwemeToTrack(target) else {
            throw NSError(domain: "TikTok", code: 404, userInfo: [NSLocalizedDescriptionKey: "Video TikTok này không có luồng âm thanh khả dụng."])
        }
        let relTracks = related.compactMap { mapAwemeToTrack($0) }
        if !relTracks.isEmpty {
            if relatedCache.count >= 120 { relatedCache.removeAll() }
            relatedCache[awemeId] = (relTracks, TimeFormatters.nowMs())
        }
        return track
    }

    func resolveStreamCandidates(
        sourceId: String,
        quality: AudioQuality = .high,
        isMetered: Bool = false,
        forceRefresh: Bool = false,
        customScClientId: String = ""
    ) async throws -> [ResolvedAudioStream] {
        let sid = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty else {
            throw NSError(domain: "TikTok", code: 400, userInfo: [NSLocalizedDescriptionKey: "Mã bài hát TikTok không hợp lệ."])
        }

        if sid.hasPrefix("yt:") {
            return try await YouTubeService.shared.resolveStreamCandidates(
                sourceId: String(sid.dropFirst(3)),
                quality: quality,
                isMetered: isMetered,
                forceRefresh: forceRefresh
            )
        }
        if sid.hasPrefix("sc:") {
            return try await SoundCloudService.shared.resolveStreamCandidates(
                sourceId: String(sid.dropFirst(3)),
                quality: quality,
                isMetered: isMetered,
                forceRefresh: forceRefresh,
                customClientId: customScClientId
            )
        }

        let now = TimeFormatters.nowMs()
        var cached = forceRefresh ? nil : nativeStreamCache[sid]
        if cached == nil || now + 45_000 >= (cached?.expiresAtEpochMs ?? 0) {
            let (target, _) = try await fetchAwemeFeedById(sid)
            cacheAwemeStreams(target)
            cached = nativeStreamCache[sid]
        }

        guard let cached, !(cached.audioUrls.isEmpty && cached.videoUrls.isEmpty) else {
            throw NSError(domain: "TikTok", code: 404, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy luồng âm thanh TikTok khả dụng."])
        }

        var raw: [AudioStreamCandidate] = []
        for url in cached.audioUrls {
            raw.append(AudioStreamCandidate(
                url: url,
                mimeType: "audio/mpeg",
                codec: "mp3",
                bitrateKbps: 128,
                isOpus: false,
                isM4aOrAac: false,
                expiresAtEpochMs: cached.expiresAtEpochMs,
                isHls: false,
                requestUserAgent: mobileUA,
                clientName: "TIKTOK"
            ))
        }
        for url in cached.videoUrls {
            raw.append(AudioStreamCandidate(
                url: url,
                mimeType: "video/mp4",
                codec: "aac",
                bitrateKbps: 96,
                isOpus: false,
                isM4aOrAac: true,
                expiresAtEpochMs: cached.expiresAtEpochMs,
                isHls: false,
                requestUserAgent: mobileUA,
                clientName: "TIKTOK"
            ))
        }

        return try AudioStreamSelector.rankStreams(
            trackId: "TIKTOK:\(sid)",
            candidates: raw,
            quality: quality,
            isMeteredNetwork: isMetered
        )
    }

    func resolveVideoCandidates(
        sourceId: String,
        quality: AudioQuality = .high,
        forceRefresh: Bool = false
    ) async throws -> [ResolvedVideoStream] {
        let sid = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty, !sid.hasPrefix("sc:") else { return [] }
        if sid.hasPrefix("yt:") {
            return try await YouTubeService.shared.resolveVideoCandidates(
                sourceId: String(sid.dropFirst(3)),
                quality: quality,
                forceRefresh: forceRefresh
            )
        }

        let now = TimeFormatters.nowMs()
        var cached = forceRefresh ? nil : nativeStreamCache[sid]
        if cached == nil || now + 45_000 >= (cached?.expiresAtEpochMs ?? 0) {
            let (target, _) = try await fetchAwemeFeedById(sid)
            cacheAwemeStreams(target)
            cached = nativeStreamCache[sid]
        }
        guard let cached else { return [] }
        return cached.videoUrls.map { url in
            ResolvedVideoStream(
                trackId: "TIKTOK:\(sid)",
                streamUrl: url,
                mimeType: "video/mp4",
                codec: "h264",
                width: 720,
                height: 1280,
                bitrateKbps: 800,
                expiresAtEpochMs: cached.expiresAtEpochMs,
                requestUserAgent: mobileUA
            )
        }
    }

    func fetchRelatedTracks(sourceId: String, customScClientId: String = "") async -> [Track] {
        let sid = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty else { return [] }
        if sid.hasPrefix("yt:") {
            return await YouTubeService.shared.fetchRelatedTracks(videoIdOrUrl: String(sid.dropFirst(3)))
                .compactMap { wrapTrackAsTikTok($0, prefix: "yt") }
        }
        if sid.hasPrefix("sc:") {
            return await SoundCloudService.shared.fetchRelatedTracks(sourceId: String(sid.dropFirst(3)), customClientId: customScClientId)
                .compactMap { wrapTrackAsTikTok($0, prefix: "sc") }
        }

        if let cached = relatedCache[sid], TimeFormatters.nowMs() - cached.fetchedAt < 30 * 60 * 1000 {
            return cached.tracks
        }
        do {
            let (_, related) = try await fetchAwemeFeedById(sid)
            let tracks = related.compactMap { mapAwemeToTrack($0) }
            if relatedCache.count >= 120 { relatedCache.removeAll() }
            relatedCache[sid] = (tracks, TimeFormatters.nowMs())
            return tracks
        } catch {
            return []
        }
    }

    // MARK: - Private Helpers

    private func expandTikTokUrl(_ rawUrl: String) async throws -> String? {
        if let direct = extractAwemeId(rawUrl) { return direct }
        let normalized = rawUrl
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://vm.tiktok.com", with: "https://vt.tiktok.com", options: [.caseInsensitive, .anchored])
        guard let url = URL(string: normalized) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,*/*", forHTTPHeaderField: "Accept")
        let (_, resp) = try await session.data(for: req)
        let finalStr = resp.url?.absoluteString ?? normalized
        return extractAwemeId(finalStr)
    }

    private func fetchAwemeFeedById(_ awemeId: String) async throws -> (target: [String: Any], related: [[String: Any]]) {
        var comp = URLComponents(string: feedBase)!
        comp.queryItems = buildMobileQueryItems(awemeId: awemeId)
        var req = URLRequest(url: comp.url!)
        req.httpMethod = "OPTIONS"
        req.setValue(mobileUA, forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["aweme_list"] as? [[String: Any]] else {
            throw NSError(domain: "TikTok", code: code, userInfo: [NSLocalizedDescriptionKey: "TikTok API HTTP \(code)"])
        }
        guard let target = list.first(where: { "\($0["aweme_id"] ?? "")" == awemeId }) else {
            throw NSError(domain: "TikTok", code: 404, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy video/nhạc TikTok hoặc nội dung đang ở chế độ riêng tư."])
        }
        let related = list.filter { "\($0["aweme_id"] ?? "")" != awemeId }
        return (target, related)
    }

    private func cacheAwemeStreams(_ aweme: [String: Any]) {
        let awemeId = "\(aweme["aweme_id"] ?? "")"
        guard !awemeId.isEmpty else { return }
        let musicUrls = (((aweme["music"] as? [String: Any])?["play_url"] as? [String: Any])?["url_list"] as? [String] ?? [])
            .filter { $0.lowercased().hasPrefix("http") }
        let videoUrls = (((aweme["video"] as? [String: Any])?["play_addr"] as? [String: Any])?["url_list"] as? [String] ?? [])
            .filter { $0.lowercased().hasPrefix("http") }
        guard !(musicUrls.isEmpty && videoUrls.isEmpty) else { return }

        let sample = musicUrls.first ?? videoUrls.first ?? ""
        let expires = AudioStreamSelector.parseExpiryEpochMs(streamUrl: sample)
        if nativeStreamCache.count >= 250 { nativeStreamCache.removeAll() }
        nativeStreamCache[awemeId] = NativeStreams(
            fetchedAt: TimeFormatters.nowMs(),
            expiresAtEpochMs: expires,
            audioUrls: musicUrls,
            videoUrls: videoUrls
        )
    }

    private func mapAwemeToTrack(_ aweme: [String: Any]) -> Track? {
        let awemeId = "\(aweme["aweme_id"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !awemeId.isEmpty else { return nil }
        cacheAwemeStreams(aweme)

        let music = aweme["music"] as? [String: Any] ?? [:]
        let video = aweme["video"] as? [String: Any] ?? [:]
        let author = aweme["author"] as? [String: Any] ?? [:]

        let musicUrls = (music["play_url"] as? [String: Any])?["url_list"] as? [String] ?? []
        let videoUrls = (video["play_addr"] as? [String: Any])?["url_list"] as? [String] ?? []
        guard !(musicUrls.isEmpty && videoUrls.isEmpty) else { return nil }

        let rawMusicTitle = (music["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawMusicAuthor = (music["author"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let authorNick = ((author["nickname"] as? String) ?? (author["unique_id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = cleanCaption(aweme["desc"] as? String ?? "")

        var title = rawMusicTitle
        var artist = !rawMusicAuthor.isEmpty ? rawMusicAuthor : (!authorNick.isEmpty ? authorNick : "TikTok")
        let isOrigSound: Bool = {
            guard !title.isEmpty, let re = originalSoundRegex else { return false }
            let r = NSRange(title.startIndex..<title.endIndex, in: title)
            return re.firstMatch(in: title, options: [], range: r) != nil
        }()
        if title.isEmpty || isOrigSound {
            title = !caption.isEmpty ? caption : (!rawMusicTitle.isEmpty ? rawMusicTitle : "TikTok Sound #\(awemeId)")
            artist = !authorNick.isEmpty ? authorNick : (!rawMusicAuthor.isEmpty ? rawMusicAuthor : "TikTok")
        }

        let musicSec = (music["duration"] as? NSNumber)?.int64Value ?? 0
        let videoRaw = (video["duration"] as? NSNumber)?.int64Value ?? 0
        let videoMs = videoRaw > 1000 ? videoRaw : videoRaw * 1000
        let durationMs: Int64
        if !musicUrls.isEmpty && musicSec > 0 {
            durationMs = musicSec * 1000
        } else if videoMs > 0 {
            durationMs = videoMs
        } else if musicSec > 0 {
            durationMs = musicSec * 1000
        } else {
            durationMs = 30_000
        }

        let thumb = ((music["cover_large"] as? [String: Any])?["url_list"] as? [String])?.first
            ?? ((music["cover_medium"] as? [String: Any])?["url_list"] as? [String])?.first
            ?? ((video["origin_cover"] as? [String: Any])?["url_list"] as? [String])?.first
            ?? ((video["cover"] as? [String: Any])?["url_list"] as? [String])?.first
            ?? ((author["avatar_medium"] as? [String: Any])?["url_list"] as? [String])?.first
            ?? ""

        return Track(
            source: .tiktok,
            sourceId: awemeId,
            title: title,
            artist: artist,
            durationMs: durationMs,
            thumbnailUrl: thumb,
            album: "TikTok Sound"
        )
    }

    private func cleanCaption(_ desc: String) -> String {
        let collapsed = desc.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return "" }
        let noTags = collapsed.replacingOccurrences(of: "#[^\\s#]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pick = noTags.count >= 4 ? noTags : collapsed
        return String(pick.prefix(110))
    }

    private func wrapTrackAsTikTok(_ track: Track, prefix: String) -> Track? {
        if track.durationMs > 0 && (track.durationMs < 15_000 || track.durationMs > 420_000) {
            return nil
        }
        let sid = "\(prefix):\(track.sourceId)"
        return Track(
            source: .tiktok,
            sourceId: sid,
            title: track.title,
            artist: track.artist,
            durationMs: track.durationMs,
            thumbnailUrl: track.thumbnailUrl,
            album: track.album,
            downloadAllowed: true
        )
    }

    private func interleave(_ a: [Track], _ b: [Track]) -> [Track] {
        var out: [Track] = []
        var seen = Set<String>()
        let maxLen = max(a.count, b.count)
        for i in 0..<maxLen {
            if i < a.count, seen.insert(a[i].id).inserted { out.append(a[i]) }
            if i < b.count, seen.insert(b[i].id).inserted { out.append(b[i]) }
        }
        return out
    }

    private func randomChars(_ chars: String, count: Int) -> String {
        String((0..<count).compactMap { _ in chars.randomElement() })
    }

    private func buildMobileQueryItems(awemeId: String) -> [URLQueryItem] {
        let nowMs = TimeFormatters.nowMs()
        let pairs: [(String, String)] = [
            ("aweme_id", awemeId),
            ("version_name", "1.1.9"),
            ("version_code", "2018111632"),
            ("build_number", "1.1.9"),
            ("device_id", "7" + randomChars("0123456789", count: 18)),
            ("iid", "7" + randomChars("0123456789", count: 18)),
            ("manifest_version_code", "2018111632"),
            ("update_version_code", "2018111632"),
            ("openudid", randomChars("0123456789abcdef", count: 16)),
            ("uuid", randomChars("1234567890", count: 16)),
            ("_rticket", String(nowMs * 1000)),
            ("ts", String(nowMs / 1000)),
            ("device_brand", "Google"),
            ("device_type", "Pixel 4"),
            ("device_platform", "android"),
            ("resolution", "1080*1920"),
            ("dpi", "420"),
            ("os_version", "10"),
            ("os_api", "29"),
            ("carrier_region", "US"),
            ("sys_region", "US"),
            ("region", "US"),
            ("timezone_name", "America/New_York"),
            ("timezone_offset", "-14400"),
            ("channel", "googleplay"),
            ("ac", "wifi"),
            ("mcc_mnc", "310260"),
            ("is_my_cn", "0"),
            ("ssmix", "a"),
            ("as", "a1qwert123"),
            ("cp", "cbfhckdckkde1")
        ]
        return pairs.map { URLQueryItem(name: $0.0, value: $0.1) }
    }
}
