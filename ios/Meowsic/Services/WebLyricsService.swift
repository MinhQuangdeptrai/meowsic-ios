import Foundation

struct WebLyricsResult {
    let source: String
    let sourceLabel: String
    let matchedTrackName: String
    let matchedArtistName: String
    let syncedLrc: String
    let plainLyrics: String
}

actor WebLyricsService {
    static let shared = WebLyricsService()

    private let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        return URLSession(configuration: cfg)
    }()

    /// Priority order matching pc/lib/webLyrics.js:
    /// 1. Google (CSE API if configured or direct HTML; immediately skip if rate-limited/sorry)
    /// 2. Zing MP3 (.lrc synced or HTML lyric block)
    /// 3. Nhaccuatui
    /// 4. Genius
    func searchWebLyrics(
        for track: Track,
        googleCseApiKey: String = "",
        googleCseCx: String = ""
    ) async -> WebLyricsResult? {
        let cleaned = LrcParser.cleanTrackMetadata(rawTitle: track.title, rawArtist: track.artist)
        let title = cleaned.title.isEmpty ? track.title : cleaned.title
        let artist = cleaned.artist
        let query = artist.isEmpty ? "\(title) lyric" : "\(title) \(artist) lyric"

        if let g = await searchGoogleLyrics(title: title, artist: artist, query: query, apiKey: googleCseApiKey, cx: googleCseCx) {
            return g
        }
        if let z = await searchZingMp3Lyrics(title: title, artist: artist, query: query) {
            return z
        }
        if let n = await searchNhaccuatuiLyrics(title: title, artist: artist, query: query) {
            return n
        }
        if let ge = await searchGeniusLyrics(title: title, artist: artist, query: query) {
            return ge
        }
        return nil
    }

    // MARK: - 1. Google Search / CSE

    private func searchGoogleLyrics(title: String, artist: String, query: String, apiKey: String, cx: String) async -> WebLyricsResult? {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cxClean = cx.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty && !cxClean.isEmpty else { return nil }

        var comp = URLComponents(string: "https://www.googleapis.com/customsearch/v1")!
        comp.queryItems = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "cx", value: cxClean),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "num", value: "5")
        ]
        guard let url = comp.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["items"] as? [[String: Any]] else {
            return nil
        }

        let preferred = ["zingmp3.vn", "nhaccuatui.com", "genius.com", "azlyrics.com", "lyrics.com"]
        let sortedLinks = items.compactMap { $0["link"] as? String }
            .sorted { a, b in
                let ra = preferred.firstIndex(where: { a.lowercased().contains($0) }) ?? 99
                let rb = preferred.firstIndex(where: { b.lowercased().contains($0) }) ?? 99
                return ra < rb
            }

        for link in sortedLinks.prefix(3) {
            guard let pageUrl = URL(string: link) else { continue }
            var pageReq = URLRequest(url: pageUrl)
            pageReq.setValue(browserUA, forHTTPHeaderField: "User-Agent")
            guard let (pData, pResp) = try? await session.data(for: pageReq),
                  let pHttp = pResp as? HTTPURLResponse, (200..<300).contains(pHttp.statusCode),
                  let html = String(data: pData, encoding: .utf8) else { continue }
            if let extracted = extractGenericLyrics(from: html, urlLower: link.lowercased(), source: "google", label: "Google", title: title, artist: artist) {
                return extracted
            }
        }
        return nil
    }

    // MARK: - 2. Zing MP3

    private func searchZingMp3Lyrics(title: String, artist: String, query: String) async -> WebLyricsResult? {
        let kw = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
        guard let encoded = (kw.isEmpty ? query : kw).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let acUrl = URL(string: "https://ac.zingmp3.vn/v1/web/ac-suggestions?query=\(encoded)&num=5") else { return nil }

        var req = URLRequest(url: acUrl)
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://zingmp3.vn/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any],
              let items = d["items"] as? [[String: Any]] else { return nil }

        var songs: [[String: Any]] = []
        for grp in items {
            if let sugs = grp["suggestions"] as? [[String: Any]] {
                songs.append(contentsOf: sugs.filter { ($0["link"] as? String)?.isEmpty == false })
            }
        }

        for song in songs.prefix(2) {
            guard let link = song["link"] as? String else { continue }
            let full = link.hasPrefix("http") ? link : "https://zingmp3.vn\(link.hasPrefix("/") ? "" : "/")\(link)"
            guard let pageUrl = URL(string: full) else { continue }
            var pReq = URLRequest(url: pageUrl)
            pReq.setValue(browserUA, forHTTPHeaderField: "User-Agent")
            guard let (pData, pResp) = try? await session.data(for: pReq),
                  let pHttp = pResp as? HTTPURLResponse, (200..<300).contains(pHttp.statusCode),
                  let html = String(data: pData, encoding: .utf8) else { continue }

            let songTitle = (song["title"] as? String) ?? title
            let songArtist = (song["artistsNames"] as? String) ?? artist

            // Check embedded .lrc URL
            if let lrcRange = html.range(of: "https?://[^\\s\"'<>\\\\]+\\.lrc(?:\\?[^\\s\"'<>\\\\]*)?", options: [.regularExpression, .caseInsensitive]),
               let lrcUrl = URL(string: String(html[lrcRange])),
               let (lrcData, lrcResp) = try? await session.data(from: lrcUrl),
               let lrcHttp = lrcResp as? HTTPURLResponse, (200..<300).contains(lrcHttp.statusCode),
               let lrcText = String(data: lrcData, encoding: .utf8),
               let res = buildResult(from: lrcText, source: "zingmp3", label: "Zing MP3", title: songTitle, artist: songArtist) {
                return res
            }

            if let res = extractGenericLyrics(from: html, urlLower: full.lowercased(), source: "zingmp3", label: "Zing MP3", title: songTitle, artist: songArtist) {
                return res
            }
        }
        return nil
    }

    // MARK: - 3. Nhaccuatui

    private func searchNhaccuatuiLyrics(title: String, artist: String, query: String) async -> WebLyricsResult? {
        let kw = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
        guard let encoded = (kw.isEmpty ? query : kw).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let searchUrl = URL(string: "https://www.nhaccuatui.com/tim-kiem/bai-hat?q=\(encoded)") else { return nil }

        var req = URLRequest(url: searchUrl)
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else { return nil }

        let regex = try? NSRegularExpression(pattern: "href=[\"']((?:https?://www\\.nhaccuatui\\.com)?(?:/bai-hat/[^\"'#?]+\\.html|/song/[A-Za-z0-9]{6,}))(?:\\?[^\"']*)?[\"']", options: [.caseInsensitive])
        var urls: [String] = []
        if let regex {
            let r = NSRange(html.startIndex..<html.endIndex, in: html)
            for m in regex.matches(in: html, options: [], range: r).prefix(5) {
                if let gr = Range(m.range(at: 1), in: html) {
                    let href = String(html[gr])
                    let abs = href.hasPrefix("http") ? href : "https://www.nhaccuatui.com\(href)"
                    if !urls.contains(abs) { urls.append(abs) }
                }
            }
        }

        for songUrlStr in urls.prefix(3) {
            guard let url = URL(string: songUrlStr) else { continue }
            var pReq = URLRequest(url: url)
            pReq.setValue(browserUA, forHTTPHeaderField: "User-Agent")
            guard let (pData, pResp) = try? await session.data(for: pReq),
                  let pHttp = pResp as? HTTPURLResponse, (200..<300).contains(pHttp.statusCode),
                  let pageHtml = String(data: pData, encoding: .utf8) else { continue }
            if let res = extractGenericLyrics(from: pageHtml, urlLower: songUrlStr.lowercased(), source: "nhaccuatui", label: "Nhaccuatui", title: title, artist: artist) {
                return res
            }
        }
        return nil
    }

    // MARK: - 4. Genius

    private func searchGeniusLyrics(title: String, artist: String, query: String) async -> WebLyricsResult? {
        let kw = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
        guard let encoded = (kw.isEmpty ? query : kw).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://genius.com/api/search/multi?q=\(encoded)&per_page=5") else { return nil }

        var req = URLRequest(url: url)
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = json["response"] as? [String: Any],
              let sections = response["sections"] as? [[String: Any]] else { return nil }

        var hits: [[String: Any]] = []
        for sec in sections {
            if let items = sec["hits"] as? [[String: Any]] {
                for h in items where (h["type"] as? String) == "song" {
                    if let res = h["result"] as? [String: Any], res["url"] is String {
                        hits.append(res)
                    }
                }
            }
        }

        for hit in hits.prefix(2) {
            guard let urlStr = hit["url"] as? String, let pageUrl = URL(string: urlStr) else { continue }
            var pReq = URLRequest(url: pageUrl)
            pReq.setValue(browserUA, forHTTPHeaderField: "User-Agent")
            guard let (pData, pResp) = try? await session.data(for: pReq),
                  let pHttp = pResp as? HTTPURLResponse, (200..<300).contains(pHttp.statusCode),
                  let pageHtml = String(data: pData, encoding: .utf8) else { continue }

            let hitTitle = (hit["title"] as? String) ?? title
            let hitArtist = (hit["artist_names"] as? String) ?? artist
            if let res = parseGeniusHtml(pageHtml, title: hitTitle, artist: hitArtist) {
                return res
            }
        }
        return nil
    }

    // MARK: - HTML Extraction Helpers

    private func parseGeniusHtml(_ html: String, title: String, artist: String) -> WebLyricsResult? {
        let regex = try? NSRegularExpression(pattern: "<div\\b[^>]*data-lyrics-container=[\"']true[\"'][^>]*>", options: [.caseInsensitive])
        guard let regex else { return nil }
        let r = NSRange(html.startIndex..<html.endIndex, in: html)
        var parts: [String] = []
        for m in regex.matches(in: html, options: [], range: r) {
            let inner = extractBalancedTag(html, startIndex: m.range.location, tagName: "div")
            let clean = htmlToPlainText(inner)
            if !clean.isEmpty { parts.append(clean) }
        }
        guard !parts.isEmpty else { return nil }
        return buildResult(from: parts.joined(separator: "\n"), source: "genius", label: "Genius", title: title, artist: artist)
    }

    private func extractGenericLyrics(from html: String, urlLower: String, source: String, label: String, title: String, artist: String) -> WebLyricsResult? {
        if urlLower.contains("genius.com") || html.contains("data-lyrics-container") {
            if let g = parseGeniusHtml(html, title: title, artist: artist) {
                return g
            }
        }

        if source == "zingmp3" {
            if let m = html.range(of: "\"lyric\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\]){40,})\"", options: [.regularExpression, .caseInsensitive]) {
                let raw = String(html[m])
                if let colon = raw.firstIndex(of: ":") {
                    let jsonStr = "{\(raw[raw.startIndex..<colon]): \(raw[raw.index(after: colon)...])}"
                    if let d = jsonStr.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: d) as? [String: String],
                       let val = obj["lyric"], !val.lowercased().hasPrefix("http"),
                       let res = buildResult(from: val, source: source, label: label, title: title, artist: artist) {
                        return res
                    }
                }
            }
        }

        let patterns = [
            "<(div|p)\\b[^>]*(?:id=[\"']divLyric[\"']|class=[\"'][^\"']*(?:lyric[_-]?content|fn-lyrics|box_lyrics|lyrics-box|pd_lyric)[^\"']*[\"'])[^>]*>",
            "<(div|p|section)\\b[^>]*(?:id|class|data-testid)=[\"'][^\"']*(?:lyrics?[-_ ]?(?:body|content|text|container)|lyricbox)[^\"']*[\"'][^>]*>"
        ]
        for pat in patterns {
            guard let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { continue }
            let r = NSRange(html.startIndex..<html.endIndex, in: html)
            if let match = regex.firstMatch(in: html, options: [], range: r),
               let tagRange = Range(match.range(at: 1), in: html) {
                let tag = String(html[tagRange])
                let inner = extractBalancedTag(html, startIndex: match.range.location, tagName: tag)
                let text = htmlToPlainText(inner)
                if let res = buildResult(from: text, source: source, label: label, title: title, artist: artist) {
                    return res
                }
            }
        }
        return nil
    }

    private func extractBalancedTag(_ html: String, startIndex: Int, tagName: String) -> String {
        let ns = html as NSString
        guard startIndex >= 0 && startIndex < ns.length else { return "" }
        let openRange = ns.range(of: ">", options: [], range: NSRange(location: startIndex, length: ns.length - startIndex))
        guard openRange.location != NSNotFound else { return "" }
        let contentStart = openRange.location + 1
        let pat = "<(/)?\(tagName)\\b[^>]*>"
        guard let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { return "" }
        let matches = regex.matches(in: html, options: [], range: NSRange(location: contentStart, length: ns.length - contentStart))
        var depth = 1
        for m in matches {
            let full = ns.substring(with: m.range)
            if m.range(at: 1).location != NSNotFound {
                depth -= 1
                if depth == 0 {
                    return ns.substring(with: NSRange(location: contentStart, length: m.range.location - contentStart))
                }
            } else if !full.hasSuffix("/>") {
                depth += 1
            }
        }
        return ""
    }

    private func htmlToPlainText(_ fragment: String) -> String {
        var s = fragment
        let blockStrips = [
            "<script\\b[^>]*>[\\s\\S]*?</script>",
            "<style\\b[^>]*>[\\s\\S]*?</style>",
            "<noscript\\b[^>]*>[\\s\\S]*?</noscript>",
            "<svg\\b[^>]*>[\\s\\S]*?</svg>"
        ]
        for pat in blockStrips {
            s = s.replacingOccurrences(of: pat, with: "", options: [.regularExpression, .caseInsensitive])
        }
        s = s
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</(?:p|div|li|h[1-6]|tr|section|article)>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
            .replacingOccurrences(of: "&lt;", with: "<", options: .caseInsensitive)
            .replacingOccurrences(of: "&gt;", with: ">", options: .caseInsensitive)
            .replacingOccurrences(of: "&quot;", with: "\"", options: .caseInsensitive)
            .replacingOccurrences(of: "&#0*39;|&apos;", with: "'", options: [.regularExpression, .caseInsensitive])

        let noisePrefixes = ["đóng góp:", "gửi bởi:", "sáng tác:", "ca sĩ:", "nhạc sĩ:", "you might also like", "embed"]
        let lines = s.components(separatedBy: .newlines).compactMap { line -> String? in
            let clean = line.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if clean == "♪" { return nil }
            let low = clean.lowercased()
            if noisePrefixes.contains(where: { low.hasPrefix($0) }) { return nil }
            return clean
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func buildResult(from text: String, source: String, label: String, title: String, artist: String) -> WebLyricsResult? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let synced = LrcParser.parseLrc(clean)
        if synced.count >= 3 {
            return WebLyricsResult(
                source: source,
                sourceLabel: label,
                matchedTrackName: title,
                matchedArtistName: artist,
                syncedLrc: clean,
                plainLyrics: synced.map(\.text).joined(separator: "\n")
            )
        }
        let nonEmpty = clean.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard nonEmpty.count >= 4 && clean.count >= 50 else { return nil }
        return WebLyricsResult(
            source: source,
            sourceLabel: label,
            matchedTrackName: title,
            matchedArtistName: artist,
            syncedLrc: "",
            plainLyrics: clean
        )
    }
}
