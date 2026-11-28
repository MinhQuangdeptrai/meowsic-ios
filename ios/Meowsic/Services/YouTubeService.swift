import Foundation

actor YouTubeService {
    static let shared = YouTubeService()

    struct InnertubeClientSpec {
        let name: String
        let version: String
        let clientHeaderId: String
        let userAgent: String
        let extraClientFields: [String: Any]
    }

    private let clients: [InnertubeClientSpec] = [
        InnertubeClientSpec(
            name: "IOS",
            version: "20.10.4",
            clientHeaderId: "5",
            userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            extraClientFields: [
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "osName": "iPhone",
                "osVersion": "18.3.2.22D82"
            ]
        ),
        InnertubeClientSpec(
            name: "VISIONOS",
            version: "1.04",
            clientHeaderId: "101",
            userAgent: "com.google.ios.youtube/1.04 (RealityDevice17,1; U; CPU OS 26_6_0 like Mac OS X; en_US)",
            extraClientFields: [
                "deviceMake": "Apple",
                "deviceModel": "RealityDevice17,1",
                "osName": "visionOS",
                "osVersion": "26.6.0.23O770"
            ]
        ),
        InnertubeClientSpec(
            name: "ANDROID_VR",
            version: "1.65.10",
            clientHeaderId: "28",
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            extraClientFields: [
                "deviceMake": "Oculus",
                "deviceModel": "Quest 3",
                "osName": "Android",
                "osVersion": "12L",
                "androidSdkVersion": 32
            ]
        )
    ]

    private let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private let idRegex = try? NSRegularExpression(pattern: "(?:v=|/shorts/|youtu\\.be/|/embed/)([A-Za-z0-9_-]{11})", options: [])
    private let strictIdRegex = try? NSRegularExpression(pattern: "^[A-Za-z0-9_-]{11}$", options: [])

    private var visitorDataCache: [String: (value: String, expiresAt: Int64)] = [:]
    private var streamCache: [String: (candidates: [ResolvedAudioStream], quality: AudioQuality)] = [:]
    private var videoStreamCache: [String: (candidates: [ResolvedVideoStream], quality: AudioQuality)] = [:]
    private var relatedCache: [String: (tracks: [Track], fetchedAt: Int64)] = [:]

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg)
    }()

    nonisolated func extractVideoId(_ urlOrId: String) -> String {
        let trimmed = urlOrId.trimmingCharacters(in: .whitespacesAndNewlines)
        if let strict = strictIdRegex {
            let r = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if strict.firstMatch(in: trimmed, options: [], range: r) != nil {
                return trimmed
            }
        }
        if let regex = idRegex {
            let r = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let match = regex.firstMatch(in: trimmed, options: [], range: r),
               let gr = Range(match.range(at: 1), in: trimmed) {
                return String(trimmed[gr])
            }
        }
        return trimmed
    }

    nonisolated func isYouTubeHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "youtube.com" || h == "www.youtube.com" || h == "m.youtube.com" ||
               h == "music.youtube.com" || h == "youtu.be"
    }

    nonisolated func isValidVideoId(_ id: String) -> Bool {
        guard let strict = strictIdRegex else { return id.count == 11 }
        let r = NSRange(id.startIndex..<id.endIndex, in: id)
        return strict.firstMatch(in: id, options: [], range: r) != nil
    }

    func invalidateStream(trackId: String) {
        streamCache.removeValue(forKey: trackId)
        videoStreamCache.removeValue(forKey: trackId)
    }

    func resolveVideoCandidates(
        sourceId: String,
        quality: AudioQuality = .high,
        forceRefresh: Bool = false
    ) async throws -> [ResolvedVideoStream] {
        let videoId = extractVideoId(sourceId)
        let trackId = Track.buildId(source: .youtube, sourceId: videoId)
        let now = TimeFormatters.nowMs()

        if !forceRefresh, let cached = videoStreamCache[trackId],
           cached.quality == quality,
           let first = cached.candidates.first,
           now + 60_000 < first.expiresAtEpochMs {
            return cached.candidates
        }
        if forceRefresh {
            videoStreamCache.removeValue(forKey: trackId)
        }

        let maxHeight = quality == .dataSaver ? 480 : 760
        for spec in clients {
            if let res = try? await fetchPlayer(spec: spec, videoId: videoId, forceFreshVisitor: forceRefresh),
               !res.videoCandidates.isEmpty {
                let sorted = res.videoCandidates.sorted { a, b in
                    let aIn = a.height <= maxHeight
                    let bIn = b.height <= maxHeight
                    if aIn != bIn { return aIn }
                    if a.height != b.height { return aIn ? (a.height > b.height) : (a.height < b.height) }
                    return a.bitrateKbps > b.bitrateKbps
                }
                if videoStreamCache.count > 128 { videoStreamCache.removeAll() }
                videoStreamCache[trackId] = (sorted, quality)
                return sorted
            }
        }
        throw NSError(domain: "YouTubeVideo", code: 404, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy luồng video MP4 khả dụng."])
    }

    func search(query: String, pageToken: String? = nil) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveQuery = (trimmed.isEmpty || trimmed == "*") ? "nhạc việt" : trimmed

        var body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20260805.01.00",
                    "hl": "vi",
                    "gl": "VN"
                ]
            ]
        ]
        if let pageToken, !pageToken.isEmpty {
            body["continuation"] = pageToken
        } else {
            body["query"] = effectiveQuery
            body["params"] = "EgIQAQ%3D%3D"
        }

        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("vi-VN,vi;q=0.9,en-US;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue(webUserAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "YouTube", code: code, userInfo: [NSLocalizedDescriptionKey: "Tìm kiếm YouTube lỗi HTTP \(code)"])
        }

        let json = try JSONSerialization.jsonObject(with: data)
        var tracks: [Track] = []
        var seen = Set<String>()
        var nextTokens: [String] = []
        collectSearchRenderers(json, tracks: &tracks, seenIds: &seen, nextTokens: &nextTokens)

        return SearchPage(tracks: tracks, nextPageToken: nextTokens.first)
    }

    func suggest(query: String) async -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://suggestqueries-clients6.youtube.com/complete/search?client=youtube&hl=vi&gl=vn&ds=yt&oe=utf-8&q=\(encoded)") else {
            return []
        }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let text = String(data: data, encoding: .utf8),
                  let start = text.firstIndex(of: "("),
                  let end = text.lastIndex(of: ")"),
                  start < end else {
                return []
            }
            let inner = String(text[text.index(after: start)..<end])
            guard let jsonData = inner.data(using: .utf8),
                  let arr = try JSONSerialization.jsonObject(with: jsonData) as? [Any],
                  arr.count > 1,
                  let list = arr[1] as? [Any] else {
                return []
            }
            return list.compactMap { entry -> String? in
                guard let pair = entry as? [Any], let str = pair.first as? String else { return nil }
                let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.isEmpty || clean.caseInsensitiveCompare(trimmed) == .orderedSame { return nil }
                return clean
            }.prefix(6).map { $0 }
        } catch {
            return []
        }
    }

    func resolveStreamCandidates(
        sourceId: String,
        quality: AudioQuality = .high,
        isMetered: Bool = false,
        forceRefresh: Bool = false
    ) async throws -> [ResolvedAudioStream] {
        let videoId = extractVideoId(sourceId)
        let trackId = Track.buildId(source: .youtube, sourceId: videoId)
        let now = TimeFormatters.nowMs()

        if !forceRefresh, let cached = streamCache[trackId],
           cached.quality == quality,
           let first = cached.candidates.first,
           now + 60_000 < first.expiresAtEpochMs {
            return cached.candidates
        }
        if forceRefresh {
            streamCache.removeValue(forKey: trackId)
        }

        var lastStatus = "UNKNOWN"
        var fallbackCandidates: [AudioStreamCandidate] = []

        for spec in clients {
            let maxAttempts = (spec.name == "IOS" || spec.name == "VISIONOS") ? 2 : 1
            for retry in 0..<maxAttempts {
                if retry > 0 {
                    try? await Task.sleep(nanoseconds: 220_000_000)
                }
                let freshVisitor = forceRefresh || retry > 0
                do {
                    let result = try await fetchPlayer(spec: spec, videoId: videoId, forceFreshVisitor: freshVisitor)
                    let playable = result.candidates.filter { AudioStreamSelector.isPlayableOnIOS($0) }
                    let progressive = playable.filter { !$0.isHls }
                    if !progressive.isEmpty {
                        let ranked = try AudioStreamSelector.rankStreams(
                            trackId: trackId,
                            candidates: playable,
                            quality: quality,
                            isMeteredNetwork: isMetered
                        )
                        if streamCache.count > 256 { streamCache.removeAll() }
                        streamCache[trackId] = (ranked, quality)
                        return ranked
                    }
                    if !playable.isEmpty && fallbackCandidates.isEmpty {
                        fallbackCandidates = playable
                    }
                    lastStatus = result.status
                    visitorDataCache.removeValue(forKey: spec.name)
                } catch {
                    lastStatus = error.localizedDescription
                    visitorDataCache.removeValue(forKey: spec.name)
                }
            }
        }

        if !fallbackCandidates.isEmpty {
            let ranked = try AudioStreamSelector.rankStreams(
                trackId: trackId,
                candidates: fallbackCandidates,
                quality: quality,
                isMeteredNetwork: isMetered
            )
            streamCache[trackId] = (ranked, quality)
            return ranked
        }

        throw NSError(
            domain: "YouTube",
            code: 502,
            userInfo: [NSLocalizedDescriptionKey: "Không thể phát bài YouTube (\(lastStatus))"]
        )
    }

    func resolveTrackInfo(videoIdOrUrl: String) async throws -> Track {
        let videoId = extractVideoId(videoIdOrUrl)
        if let firstSpec = clients.first,
           let res = try? await fetchPlayer(spec: firstSpec, videoId: videoId, forceFreshVisitor: false),
           let details = res.videoDetails,
           let title = details["title"] as? String, !title.isEmpty {
            let author = (details["author"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "YouTube"
            let lenSec = Int64(Double("\(details["lengthSeconds"] ?? "0")") ?? 0)
            let thumbs = (details["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]] ?? []
            return Track(
                source: .youtube,
                sourceId: videoId,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                artist: author.isEmpty ? "YouTube" : author,
                durationMs: max(0, lenSec * 1000),
                thumbnailUrl: pickCompactThumbnail(thumbs, videoId: videoId)
            )
        }

        // oEmbed fallback
        let watchUrl = "https://www.youtube.com/watch?v=\(videoId)"
        if let encoded = watchUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let oembedUrl = URL(string: "https://www.youtube.com/oembed?url=\(encoded)&format=json") {
            let (data, resp) = try await session.data(from: oembedUrl)
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "YouTube (\(videoId))"
                let author = (obj["author_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "YouTube"
                let thumb = (obj["thumbnail_url"] as? String) ?? "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
                return Track(
                    source: .youtube,
                    sourceId: videoId,
                    title: title,
                    artist: author,
                    durationMs: 0,
                    thumbnailUrl: thumb
                )
            }
        }

        throw NSError(domain: "YouTube", code: 404, userInfo: [NSLocalizedDescriptionKey: "Không lấy được thông tin bài hát YouTube."])
    }

    func fetchRelatedTracks(videoIdOrUrl: String) async -> [Track] {
        let videoId = extractVideoId(videoIdOrUrl)
        guard isValidVideoId(videoId) else { return [] }

        let now = TimeFormatters.nowMs()
        if let cached = relatedCache[videoId], now - cached.fetchedAt < 30 * 60 * 1000 {
            return cached.tracks
        }

        do {
            var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/next?prettyPrint=false")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("vi-VN,vi;q=0.9,en-US;q=0.8", forHTTPHeaderField: "Accept-Language")
            req.setValue(webUserAgent, forHTTPHeaderField: "User-Agent")
            let body: [String: Any] = [
                "videoId": videoId,
                "playlistId": "RD\(videoId)",
                "context": [
                    "client": [
                        "clientName": "WEB",
                        "clientVersion": "2.20260805.01.00",
                        "hl": "vi",
                        "gl": "VN"
                    ]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return [] }
            let json = try JSONSerialization.jsonObject(with: data)
            var tracks: [Track] = []
            var seen = Set<String>()
            collectRelatedRenderers(json, seedId: videoId, tracks: &tracks, seenIds: &seen)
            let sliced = Array(tracks.prefix(25))
            if relatedCache.count >= 80 { relatedCache.removeAll() }
            relatedCache[videoId] = (sliced, now)
            return sliced
        } catch {
            return []
        }
    }

    // MARK: - Private Helpers

    private func fetchVisitorData(spec: InnertubeClientSpec, forceFresh: Bool) async -> String {
        let now = TimeFormatters.nowMs()
        if !forceFresh, let cached = visitorDataCache[spec.name], !cached.value.isEmpty, now < cached.expiresAt {
            return cached.value
        }
        visitorDataCache.removeValue(forKey: spec.name)

        for _ in 0..<2 {
            do {
                var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false")!)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(spec.userAgent, forHTTPHeaderField: "User-Agent")
                req.setValue(spec.clientHeaderId, forHTTPHeaderField: "X-YouTube-Client-Name")
                req.setValue(spec.version, forHTTPHeaderField: "X-YouTube-Client-Version")
                req.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
                let body: [String: Any] = [
                    "context": [
                        "client": [
                            "clientName": spec.name,
                            "clientVersion": spec.version,
                            "hl": "vi",
                            "gl": "VN"
                        ]
                    ]
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rc = json["responseContext"] as? [String: Any],
                      let vd = rc["visitorData"] as? String, !vd.isEmpty else { continue }
                visitorDataCache[spec.name] = (vd, TimeFormatters.nowMs() + 30 * 60_000)
                return vd
            } catch {
                continue
            }
        }
        return ""
    }

    private func fetchPlayer(
        spec: InnertubeClientSpec,
        videoId: String,
        forceFreshVisitor: Bool
    ) async throws -> (status: String, candidates: [AudioStreamCandidate], videoCandidates: [ResolvedVideoStream], videoDetails: [String: Any]?) {
        let visitorData = await fetchVisitorData(spec: spec, forceFresh: forceFreshVisitor)
        var clientPayload: [String: Any] = [
            "clientName": spec.name,
            "clientVersion": spec.version,
            "hl": "vi",
            "gl": "VN"
        ]
        for (k, v) in spec.extraClientFields {
            clientPayload[k] = v
        }
        if !visitorData.isEmpty {
            clientPayload["visitorData"] = visitorData
        }

        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(spec.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(spec.clientHeaderId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(spec.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("vi-VN,vi;q=0.9,en-US;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
        if !visitorData.isEmpty {
            req.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        let body: [String: Any] = [
            "context": ["client": clientPayload],
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            return ("HTTP_\(code)", [], [], nil)
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("PARSE_ERROR", [], [], nil)
        }

        let playability = root["playabilityStatus"] as? [String: Any] ?? [:]
        let status = (playability["status"] as? String ?? "").uppercased()
        let reason = playability["reason"] as? String ?? ""
        let videoDetails = root["videoDetails"] as? [String: Any]
        if !status.isEmpty && status != "OK" {
            return ("\(status): \(reason)", [], [], videoDetails)
        }
        guard let streamingData = root["streamingData"] as? [String: Any] else {
            return ("NO_STREAMING_DATA", [], [], videoDetails)
        }

        let now = TimeFormatters.nowMs()
        let trackId = Track.buildId(source: .youtube, sourceId: videoId)
        var candidates: [AudioStreamCandidate] = []
        var videoCandidates: [ResolvedVideoStream] = []
        let adaptive = streamingData["adaptiveFormats"] as? [[String: Any]] ?? []
        for fmt in adaptive {
            let rawMime = (fmt["mimeType"] as? String) ?? ""
            let lowerMime = rawMime.lowercased()
            guard let directUrl = (fmt["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !directUrl.isEmpty else { continue }

            if lowerMime.hasPrefix("video/") {
                // Only select H.264 MP4 video streams natively supported by iOS AVPlayer
                if lowerMime.contains("video/mp4") && !lowerMime.contains("av01") && !lowerMime.contains("vp9") {
                    let w = (fmt["width"] as? NSNumber)?.intValue ?? 0
                    let h = (fmt["height"] as? NSNumber)?.intValue ?? 0
                    let avgBr = (fmt["averageBitrate"] as? NSNumber)?.intValue ?? 0
                    let br = avgBr > 0 ? avgBr : ((fmt["bitrate"] as? NSNumber)?.intValue ?? 0)
                    videoCandidates.append(ResolvedVideoStream(
                        trackId: trackId,
                        streamUrl: directUrl,
                        mimeType: "video/mp4",
                        codec: "avc1",
                        width: w,
                        height: h,
                        bitrateKbps: br > 0 ? Int(round(Double(br) / 1000.0)) : 800,
                        expiresAtEpochMs: AudioStreamSelector.parseExpiryEpochMs(streamUrl: directUrl, nowEpochMs: now),
                        requestUserAgent: spec.userAgent
                    ))
                }
                continue
            }

            guard lowerMime.hasPrefix("audio/") else { continue }

            let baseMime = lowerMime.split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? "audio/mp4"
            let isOpus = lowerMime.contains("opus") || lowerMime.contains("webm") || lowerMime.contains("ogg")
            let isM4a = !isOpus && (lowerMime.contains("mp4a") || lowerMime.contains("mp4") || lowerMime.contains("aac"))
            let avgBr = (fmt["averageBitrate"] as? NSNumber)?.intValue ?? 0
            let br = avgBr > 0 ? avgBr : ((fmt["bitrate"] as? NSNumber)?.intValue ?? 0)
            let kbps = br > 0 ? Int(round(Double(br) / 1000.0)) : (isOpus ? 128 : 96)

            candidates.append(AudioStreamCandidate(
                url: directUrl,
                mimeType: baseMime,
                codec: isOpus ? "opus" : (isM4a ? "mp4a.40.2" : "audio"),
                bitrateKbps: kbps,
                isOpus: isOpus,
                isM4aOrAac: isM4a,
                expiresAtEpochMs: AudioStreamSelector.parseExpiryEpochMs(streamUrl: directUrl, nowEpochMs: now),
                isHls: false,
                requestUserAgent: spec.userAgent,
                clientName: spec.name
            ))
        }

        // Muxed progressive MP4 fallback (e.g. itag 18) if adaptive audio is absent
        if candidates.filter({ AudioStreamSelector.isPlayableOnIOS($0) }).isEmpty {
            let muxed = streamingData["formats"] as? [[String: Any]] ?? []
            for fmt in muxed {
                let rawMime = (fmt["mimeType"] as? String) ?? ""
                let lowerMime = rawMime.lowercased()
                guard lowerMime.contains("mp4"),
                      let directUrl = (fmt["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !directUrl.isEmpty else { continue }
                candidates.append(AudioStreamCandidate(
                    url: directUrl,
                    mimeType: "video/mp4",
                    codec: "mp4a.40.2",
                    bitrateKbps: 96,
                    isOpus: false,
                    isM4aOrAac: true,
                    expiresAtEpochMs: AudioStreamSelector.parseExpiryEpochMs(streamUrl: directUrl, nowEpochMs: now),
                    isHls: false,
                    requestUserAgent: spec.userAgent,
                    clientName: spec.name
                ))
            }
        }

        if let hlsUrl = (streamingData["hlsManifestUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !hlsUrl.isEmpty {
            candidates.append(AudioStreamCandidate(
                url: hlsUrl,
                mimeType: "application/x-mpegURL",
                codec: "hls",
                bitrateKbps: 128,
                isOpus: false,
                isM4aOrAac: true,
                expiresAtEpochMs: AudioStreamSelector.parseExpiryEpochMs(streamUrl: hlsUrl, nowEpochMs: now),
                isHls: true,
                requestUserAgent: spec.userAgent,
                clientName: spec.name
            ))
        }

        return ("OK", candidates, videoCandidates, videoDetails)
    }

    private func pickCompactThumbnail(_ thumbnails: [[String: Any]], videoId: String) -> String {
        var bestUrl: String?
        var bestDiff = Int.max
        for img in thumbnails {
            guard let url = img["url"] as? String, !url.isEmpty else { continue }
            let w = (img["width"] as? NSNumber)?.intValue ?? 480
            let diff = abs((w > 0 ? w : 480) - 720)
            if diff < bestDiff {
                bestDiff = diff
                bestUrl = url
            }
        }
        return bestUrl ?? "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
    }

    private func parseDurationTextToMs(_ text: String) -> Int64 {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":").compactMap { Int64($0) }
        if parts.count == 2 { return (parts[0] * 60 + parts[1]) * 1000 }
        if parts.count == 3 { return (parts[0] * 3600 + parts[1] * 60 + parts[2]) * 1000 }
        return 0
    }

    private func extractRunsText(_ node: [String: Any]?) -> String {
        guard let node else { return "" }
        if let simple = node["simpleText"] as? String { return simple }
        if let runs = node["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return ""
    }

    private func collectSearchRenderers(_ node: Any, tracks: inout [Track], seenIds: inout Set<String>, nextTokens: inout [String]) {
        if let arr = node as? [Any] {
            for item in arr { collectSearchRenderers(item, tracks: &tracks, seenIds: &seenIds, nextTokens: &nextTokens) }
            return
        }
        guard let dict = node as? [String: Any] else { return }

        if let vr = dict["videoRenderer"] as? [String: Any],
           let videoId = (vr["videoId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !videoId.isEmpty {
            let lengthStr = extractRunsText(vr["lengthText"] as? [String: Any])
            let durationMs = parseDurationTextToMs(lengthStr)
            let badges = vr["badges"] as? [[String: Any]] ?? []
            let isLive = lengthStr.isEmpty || badges.contains {
                (try? JSONSerialization.data(withJSONObject: $0)).flatMap { String(data: $0, encoding: .utf8) }?.lowercased().contains("live") == true
            }
            if !isLive && durationMs > 0 && seenIds.insert(videoId).inserted {
                let title = extractRunsText(vr["title"] as? [String: Any])
                var artist = extractRunsText(vr["ownerText"] as? [String: Any])
                if artist.isEmpty { artist = extractRunsText(vr["longBylineText"] as? [String: Any]) }
                let thumbs = (vr["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]] ?? []
                tracks.append(Track(
                    source: .youtube,
                    sourceId: videoId,
                    title: title.isEmpty ? "Không rõ tiêu đề" : title.trimmingCharacters(in: .whitespacesAndNewlines),
                    artist: artist.isEmpty ? "YouTube" : artist.trimmingCharacters(in: .whitespacesAndNewlines),
                    durationMs: durationMs,
                    thumbnailUrl: pickCompactThumbnail(thumbs, videoId: videoId)
                ))
            }
        }

        if let cont = dict["continuationItemRenderer"] as? [String: Any],
           let ep = cont["continuationEndpoint"] as? [String: Any],
           let cmd = ep["continuationCommand"] as? [String: Any],
           let token = cmd["token"] as? String, !token.isEmpty {
            nextTokens.append(token)
        }

        for (_, val) in dict where val is [String: Any] || val is [Any] {
            collectSearchRenderers(val, tracks: &tracks, seenIds: &seenIds, nextTokens: &nextTokens)
        }
    }

    private func collectRelatedRenderers(_ node: Any, seedId: String, tracks: inout [Track], seenIds: inout Set<String>) {
        if let arr = node as? [Any] {
            for item in arr { collectRelatedRenderers(item, seedId: seedId, tracks: &tracks, seenIds: &seenIds) }
            return
        }
        guard let dict = node as? [String: Any] else { return }

        let renderer = (dict["playlistPanelVideoRenderer"] as? [String: Any]) ?? (dict["compactVideoRenderer"] as? [String: Any])
        if let r = renderer, let vid = (r["videoId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !vid.isEmpty {
            let lengthStr = extractRunsText(r["lengthText"] as? [String: Any])
            let durationMs = parseDurationTextToMs(lengthStr)
            if !lengthStr.isEmpty && durationMs > 0 && vid != seedId && seenIds.insert(vid).inserted {
                let title = extractRunsText(r["title"] as? [String: Any])
                var artist = extractRunsText(r["shortBylineText"] as? [String: Any])
                if artist.isEmpty { artist = extractRunsText(r["longBylineText"] as? [String: Any]) }
                let thumbs = (r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]] ?? []
                tracks.append(Track(
                    source: .youtube,
                    sourceId: vid,
                    title: title.isEmpty ? "Không rõ tiêu đề" : title.trimmingCharacters(in: .whitespacesAndNewlines),
                    artist: artist.isEmpty ? "YouTube" : artist.trimmingCharacters(in: .whitespacesAndNewlines),
                    durationMs: durationMs,
                    thumbnailUrl: pickCompactThumbnail(thumbs, videoId: vid)
                ))
            }
        }

        for (_, val) in dict where val is [String: Any] || val is [Any] {
            collectRelatedRenderers(val, seedId: seedId, tracks: &tracks, seenIds: &seenIds)
        }
    }
}
