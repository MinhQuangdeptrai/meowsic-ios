import Foundation

actor SoundCloudService {
    static let shared = SoundCloudService()

    private let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private let thumbRegex = try? NSRegularExpression(pattern: "-(mini|tiny|small|badge|t67x67|large|t200x200|t300x300)\\.", options: [.caseInsensitive])
    private let scriptSrcRegex = try? NSRegularExpression(pattern: "https://a-v2\\.sndcdn\\.com/assets/[^\"']+\\.js", options: [])
    private let clientIdRegex = try? NSRegularExpression(pattern: "client_id\\s*:\\s*\"([a-zA-Z0-9]{32})\"", options: [])
    private let clientIdEqRegex = try? NSRegularExpression(pattern: "client_id=([a-zA-Z0-9]{32})", options: [])

    private var cachedClientId = ""
    private var clientIdFetchedAt: Int64 = 0
    private var numericIdBySource: [String: String] = [:]
    private var streamCache: [String: (candidates: [ResolvedAudioStream], quality: AudioQuality)] = [:]
    private var relatedCache: [String: (tracks: [Track], fetchedAt: Int64)] = [:]

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 25
        return URLSession(configuration: cfg)
    }()

    nonisolated func isSoundCloudHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "soundcloud.com" || h == "www.soundcloud.com" || h == "m.soundcloud.com" || h == "on.soundcloud.com"
    }

    nonisolated func upgradeThumbnail(_ rawUrl: String) -> String {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let regex = thumbRegex else { return trimmed }
        let r = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return regex.stringByReplacingMatches(in: trimmed, options: [], range: r, withTemplate: "-t500x500.")
    }

    func invalidateStream(trackId: String) {
        streamCache.removeValue(forKey: trackId)
    }

    func getDynamicClientId(customClientId: String = "") async throws -> String {
        let custom = customClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }

        let now = TimeFormatters.nowMs()
        if !cachedClientId.isEmpty && now - clientIdFetchedAt < 6 * 3600 * 1000 {
            return cachedClientId
        }

        var req = URLRequest(url: URL(string: "https://soundcloud.com")!)
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code), let html = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "SoundCloud", code: code, userInfo: [NSLocalizedDescriptionKey: "SoundCloud HTTP \(code)"])
        }

        var scriptUrls: [String] = []
        if let regex = scriptSrcRegex {
            let r = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in regex.matches(in: html, options: [], range: r) {
                if let gr = Range(match.range, in: html) {
                    scriptUrls.append(String(html[gr]))
                }
            }
        }

        for scriptUrlStr in scriptUrls.suffix(6).reversed() {
            guard let sUrl = URL(string: scriptUrlStr) else { continue }
            do {
                let (jsData, _) = try await session.data(from: sUrl)
                guard let js = String(data: jsData, encoding: .utf8) else { continue }
                let jr = NSRange(js.startIndex..<js.endIndex, in: js)
                if let m = clientIdRegex?.firstMatch(in: js, options: [], range: jr) ?? clientIdEqRegex?.firstMatch(in: js, options: [], range: jr),
                   let gr = Range(m.range(at: 1), in: js) {
                    cachedClientId = String(js[gr])
                    clientIdFetchedAt = now
                    return cachedClientId
                }
            } catch {
                continue
            }
        }

        throw NSError(domain: "SoundCloud", code: 500, userInfo: [NSLocalizedDescriptionKey: "Không lấy được SoundCloud client_id"])
    }

    func search(query: String, pageToken: String? = nil, customClientId: String = "") async throws -> SearchPage {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveQuery = (cleanQuery.isEmpty || cleanQuery == "*") ? "nhạc việt" : cleanQuery
        let clientId = try await getDynamicClientId(customClientId: customClientId)

        let url: URL
        if let pageToken, pageToken.hasPrefix("http"), var comp = URLComponents(string: pageToken) {
            var items = comp.queryItems ?? []
            if !items.contains(where: { $0.name == "client_id" }) {
                items.append(URLQueryItem(name: "client_id", value: clientId))
            }
            comp.queryItems = items
            url = comp.url!
        } else {
            var comp = URLComponents(string: "https://api-v2.soundcloud.com/search/tracks")!
            comp.queryItems = [
                URLQueryItem(name: "q", value: effectiveQuery),
                URLQueryItem(name: "limit", value: "20"),
                URLQueryItem(name: "offset", value: "0"),
                URLQueryItem(name: "client_id", value: clientId)
            ]
            url = comp.url!
        }

        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            if code == 401 || code == 403 { cachedClientId = "" }
            throw NSError(domain: "SoundCloud", code: code, userInfo: [NSLocalizedDescriptionKey: "Tìm kiếm SoundCloud HTTP \(code)"])
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let collection = json["collection"] as? [[String: Any]] ?? []
        let tracks = collection.compactMap { mapApiV2Track($0)?.track }
        let nextHref = json["next_href"] as? String
        return SearchPage(tracks: tracks, nextPageToken: nextHref)
    }

    func resolveTrackInfo(trackUrlOrSourceId: String, customClientId: String = "") async throws -> Track {
        let clientId = try await getDynamicClientId(customClientId: customClientId)
        let rawObj = try await fetchTrackObject(sourceIdOrUrl: trackUrlOrSourceId, clientId: clientId)
        guard let mapped = mapApiV2Track(rawObj) else {
            throw NSError(domain: "SoundCloud", code: 404, userInfo: [NSLocalizedDescriptionKey: "Bài hát SoundCloud không khả dụng để phát."])
        }
        return mapped.track
    }

    func resolveStreamCandidates(
        sourceId: String,
        quality: AudioQuality = .high,
        isMetered: Bool = false,
        forceRefresh: Bool = false,
        customClientId: String = ""
    ) async throws -> [ResolvedAudioStream] {
        let trackId = Track.buildId(source: .soundcloud, sourceId: sourceId)
        let now = TimeFormatters.nowMs()

        if !forceRefresh, let cached = streamCache[trackId],
           cached.quality == quality,
           let first = cached.candidates.first,
           now + 60_000 < first.expiresAtEpochMs {
            return cached.candidates
        }

        let clientId = try await getDynamicClientId(customClientId: customClientId)
        let rawObj = try await fetchTrackObject(sourceIdOrUrl: sourceId, clientId: clientId)
        guard let mapped = mapApiV2Track(rawObj) else {
            throw NSError(domain: "SoundCloud", code: 404, userInfo: [NSLocalizedDescriptionKey: "Bài hát SoundCloud không khả dụng."])
        }

        var candidates: [AudioStreamCandidate] = []
        for trans in mapped.transcodings {
            guard let transUrl = trans["url"] as? String, !transUrl.isEmpty else { continue }
            let preset = (trans["preset"] as? String) ?? ""
            if preset == "abr_sq" { continue }

            let fmt = trans["format"] as? [String: Any] ?? [:]
            let proto = (fmt["protocol"] as? String ?? "").lowercased()
            let mimeRaw = (fmt["mime_type"] as? String ?? "").lowercased()
            let isProgressive = proto == "progressive"
            let isHls = proto == "hls"
            if !isProgressive && !isHls { continue }

            let isOpus = mimeRaw.contains("opus") || mimeRaw.contains("ogg")
            if isOpus { continue }

            let sep = transUrl.contains("?") ? "&" : "?"
            guard let reqUrl = URL(string: "\(transUrl)\(sep)client_id=\(clientId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? clientId)") else {
                continue
            }

            do {
                var req = URLRequest(url: reqUrl)
                req.timeoutInterval = 8
                req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let streamUrl = obj["url"] as? String, !streamUrl.isEmpty else { continue }

                let isM4a = mimeRaw.contains("mp4") || mimeRaw.contains("aac")
                let kbps = preset.contains("256") ? 256 : (preset.contains("160") ? 160 : 128)
                candidates.append(AudioStreamCandidate(
                    url: streamUrl,
                    mimeType: isProgressive ? "audio/mpeg" : (isM4a ? "audio/mp4" : "application/x-mpegURL"),
                    codec: isM4a ? "mp4a.40.2" : "mp3",
                    bitrateKbps: kbps,
                    isOpus: false,
                    isM4aOrAac: isM4a,
                    expiresAtEpochMs: now + 20 * 60 * 1000,
                    isHls: isHls,
                    requestUserAgent: "Mozilla/5.0",
                    clientName: "SOUNDCLOUD"
                ))
            } catch {
                continue
            }
        }

        let ranked = try AudioStreamSelector.rankStreams(
            trackId: trackId,
            candidates: candidates,
            quality: quality,
            isMeteredNetwork: isMetered
        )
        if streamCache.count > 256 { streamCache.removeAll() }
        streamCache[trackId] = (ranked, quality)
        return ranked
    }

    /// Merges fMP4 AAC / MP3 HLS segments into a single Data blob for offline download.
    func fetchMergedHlsAudioData(m3u8Url: String) async throws -> Data {
        guard let baseUrl = URL(string: m3u8Url) else {
            throw NSError(domain: "SoundCloud", code: 400, userInfo: [NSLocalizedDescriptionKey: "URL HLS không hợp lệ."])
        }
        var req = URLRequest(url: baseUrl)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code), let text = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "SoundCloud", code: code, userInfo: [NSLocalizedDescriptionKey: "HLS manifest HTTP \(code)"])
        }

        var segmentUrls: [URL] = []
        if let mapRange = text.range(of: "#EXT-X-MAP:URI=\"([^\"]+)\"", options: .regularExpression) {
            let line = String(text[mapRange])
            if let q1 = line.firstIndex(of: "\""), let q2 = line.lastIndex(of: "\""), q1 < q2 {
                let uriStr = String(line[line.index(after: q1)..<q2])
                if let resolved = URL(string: uriStr, relativeTo: baseUrl)?.absoluteURL {
                    segmentUrls.append(resolved)
                }
            }
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let resolved = URL(string: line, relativeTo: baseUrl)?.absoluteURL {
                segmentUrls.append(resolved)
            }
        }

        guard !segmentUrls.isEmpty else {
            throw NSError(domain: "SoundCloud", code: 404, userInfo: [NSLocalizedDescriptionKey: "Playlist HLS trống."])
        }

        var buffers = Array<Data?>(repeating: nil, count: segmentUrls.count)
        let batchSize = 6
        for start in stride(from: 0, to: segmentUrls.count, by: batchSize) {
            let end = min(start + batchSize, segmentUrls.count)
            try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                for idx in start..<end {
                    let segUrl = segmentUrls[idx]
                    group.addTask {
                        var segReq = URLRequest(url: segUrl)
                        segReq.timeoutInterval = 15
                        segReq.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                        let (segData, segResp) = try await self.session.data(for: segReq)
                        let sc = (segResp as? HTTPURLResponse)?.statusCode ?? 0
                        guard (200..<300).contains(sc) else {
                            throw NSError(domain: "SoundCloud", code: sc, userInfo: [NSLocalizedDescriptionKey: "HLS segment HTTP \(sc)"])
                        }
                        return (idx, segData)
                    }
                }
                for try await (idx, segData) in group {
                    buffers[idx] = segData
                }
            }
        }

        var combined = Data()
        for chunk in buffers {
            if let chunk { combined.append(chunk) }
        }
        return combined
    }

    func fetchRelatedTracks(sourceId: String, customClientId: String = "") async -> [Track] {
        let cleanId = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return [] }

        let now = TimeFormatters.nowMs()
        if let cached = relatedCache[cleanId], now - cached.fetchedAt < 30 * 60 * 1000 {
            return cached.tracks
        }

        do {
            let clientId = try await getDynamicClientId(customClientId: customClientId)
            var numericId = numericIdBySource[cleanId] ?? (cleanId.allSatisfy(\.isNumber) ? cleanId : "")
            if numericId.isEmpty {
                _ = try await resolveTrackInfo(trackUrlOrSourceId: cleanId, customClientId: clientId)
                numericId = numericIdBySource[cleanId] ?? ""
            }
            guard !numericId.isEmpty,
                  let encodedCid = clientId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://api-v2.soundcloud.com/tracks/\(numericId)/related?limit=20&client_id=\(encodedCid)") else {
                return []
            }

            var req = URLRequest(url: url)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let collection = obj["collection"] as? [[String: Any]] else {
                return []
            }

            let tracks = collection
                .compactMap { mapApiV2Track($0)?.track }
                .filter { $0.sourceId != cleanId }
            if relatedCache.count >= 80 { relatedCache.removeAll() }
            relatedCache[cleanId] = (tracks, now)
            return tracks
        } catch {
            return []
        }
    }

    // MARK: - Private Helpers

    private func fetchTrackObject(sourceIdOrUrl: String, clientId: String) async throws -> [String: Any] {
        let trimmed = sourceIdOrUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL
        if trimmed.allSatisfy(\.isNumber) && !trimmed.isEmpty {
            var comp = URLComponents(string: "https://api-v2.soundcloud.com/tracks/\(trimmed)")!
            comp.queryItems = [URLQueryItem(name: "client_id", value: clientId)]
            url = comp.url!
        } else {
            let trackUrl = (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"))
                ? trimmed
                : "https://soundcloud.com/\(trimmed)"
            var comp = URLComponents(string: "https://api-v2.soundcloud.com/resolve")!
            comp.queryItems = [
                URLQueryItem(name: "url", value: trackUrl),
                URLQueryItem(name: "client_id", value: clientId)
            ]
            url = comp.url!
        }

        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if code == 401 || code == 403 { cachedClientId = "" }
            throw NSError(domain: "SoundCloud", code: code, userInfo: [NSLocalizedDescriptionKey: "Không lấy được thông tin bài hát SoundCloud (HTTP \(code))"])
        }
        if let kind = obj["kind"] as? String, kind != "track" {
            throw NSError(domain: "SoundCloud", code: 400, userInfo: [NSLocalizedDescriptionKey: "Link SoundCloud cần trỏ trực tiếp tới một bài hát cụ thể."])
        }
        return obj
    }

    private func mapApiV2Track(_ obj: [String: Any]) -> (track: Track, transcodings: [[String: Any]])? {
        if let streamable = obj["streamable"] as? Bool, streamable == false {
            return nil
        }
        let permalink = (obj["permalink_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let numericId: String = {
            if let n = obj["id"] as? NSNumber { return n.stringValue }
            if let s = obj["id"] as? String { return s }
            return ""
        }()
        let sourceId = !permalink.isEmpty ? permalink : numericId
        guard !sourceId.isEmpty else { return nil }

        if !numericId.isEmpty && numericId.allSatisfy(\.isNumber) {
            if numericIdBySource.count >= 400 { numericIdBySource.removeAll() }
            numericIdBySource[sourceId] = numericId
        }

        let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = obj["user"] as? [String: Any] ?? [:]
        let artist = (user["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let durationMs = max(0, (obj["duration"] as? NSNumber)?.int64Value ?? 0)
        let rawThumb = ((obj["artwork_url"] as? String) ?? (user["avatar_url"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let media = obj["media"] as? [String: Any] ?? [:]
        let transcodings = media["transcodings"] as? [[String: Any]] ?? []

        let track = Track(
            source: .soundcloud,
            sourceId: sourceId,
            title: (title?.isEmpty == false ? title! : "SoundCloud #\(sourceId)"),
            artist: (artist?.isEmpty == false ? artist! : "SoundCloud"),
            durationMs: durationMs,
            thumbnailUrl: upgradeThumbnail(rawThumb)
        )
        return (track, transcodings)
    }
}
