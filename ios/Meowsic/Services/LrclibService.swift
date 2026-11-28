import CryptoKit
import Foundation

enum LrcParser {
    private static let timestampRegex = try? NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{2})(?:[.:](\\d{1,3}))?\\]", options: [])
    private static let offsetTagRegex = try? NSRegularExpression(pattern: "\\[offset:\\s*([+-]?\\d+)\\s*\\]", options: [.caseInsensitive])
    private static let bracketNoiseRegex = try? NSRegularExpression(
        pattern: "[\\(\\[\\{][^)\\]\\}]*(official|mv|m/v|music video|lyric|lyrics|audio|hd|4k|visualizer|remaster|live|prod\\.|feat\\.|ft\\.)[^)\\]\\}]*[\\)\\]\\}]",
        options: [.caseInsensitive]
    )

    static func parseLrc(_ content: String) -> [LyricsLine] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let tsRegex = timestampRegex else { return [] }

        var offsetMs: Int64 = 0
        if let offRegex = offsetTagRegex {
            let fullRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let m = offRegex.firstMatch(in: trimmed, options: [], range: fullRange),
               let gr = Range(m.range(at: 1), in: trimmed) {
                offsetMs = Int64(trimmed[gr]) ?? 0
            }
        }

        var result: [LyricsLine] = []
        for rawLine in trimmed.components(separatedBy: .newlines) {
            let lineRange = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
            let matches = tsRegex.matches(in: rawLine, options: [], range: lineRange)
            guard !matches.isEmpty else { continue }

            let cleanText = tsRegex.stringByReplacingMatches(in: rawLine, options: [], range: lineRange, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { continue }

            for m in matches {
                guard let minR = Range(m.range(at: 1), in: rawLine),
                      let secR = Range(m.range(at: 2), in: rawLine),
                      let mins = Int64(rawLine[minR]),
                      let secs = Int64(rawLine[secR]) else { continue }

                var millis: Int64 = 0
                if m.range(at: 3).location != NSNotFound, let fracR = Range(m.range(at: 3), in: rawLine) {
                    let frac = String(rawLine[fracR])
                    if frac.count == 1 { millis = (Int64(frac) ?? 0) * 100 }
                    else if frac.count == 2 { millis = (Int64(frac) ?? 0) * 10 }
                    else { millis = Int64(String(frac.prefix(3))) ?? 0 }
                }
                let total = max(0, mins * 60_000 + secs * 1000 + millis - offsetMs)
                result.append(LyricsLine(timeMs: total, text: cleanText))
            }
        }

        result.sort { $0.timeMs < $1.timeMs }
        return result
    }

    static func findActiveLineIndex(lines: [LyricsLine], positionMs: Int64) -> Int {
        guard !lines.isEmpty, positionMs >= lines[0].timeMs else { return -1 }
        var low = 0
        var high = lines.count - 1
        var answer = 0
        while low <= high {
            let mid = (low + high) >> 1
            if lines[mid].timeMs <= positionMs {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    static func augmentWithInstrumentalMarkers(_ lines: [LyricsLine]) -> [LyricsLine] {
        let real = lines.filter { !$0.isInstrumentalMarker }
        guard !real.isEmpty else { return [] }
        var out: [LyricsLine] = []
        if real[0].timeMs >= 5000 {
            out.append(LyricsLine(timeMs: 0, text: "...", isInstrumentalMarker: true))
        }
        for i in 0..<real.count {
            let cur = real[i]
            out.append(cur)
            if i + 1 < real.count {
                let next = real[i + 1]
                let gap = next.timeMs - cur.timeMs
                let insertAt = cur.timeMs + 4500
                if gap > 10_000 && insertAt < next.timeMs - 1500 {
                    out.append(LyricsLine(timeMs: insertAt, text: "...", isInstrumentalMarker: true))
                }
            }
        }
        out.sort { $0.timeMs < $1.timeMs }
        return out
    }

    static func cleanTrackMetadata(rawTitle: String, rawArtist: String) -> (title: String, artist: String) {
        var raw = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.contains("|") {
            let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let noise = ["lyrics", "lyric", "vietsub", "engsub", "karaoke", "official", "official mv", "mv", "full", "live", "cover"]
            raw = parts.first(where: { !noise.contains($0.lowercased()) }) ?? parts.first ?? raw
        }

        if let re = bracketNoiseRegex {
            let r = NSRange(raw.startIndex..<raw.endIndex, in: raw)
            raw = re.stringByReplacingMatches(in: raw, options: [], range: r, withTemplate: " ")
        }
        var title = raw
            .replacingOccurrences(of: "^\\s*[\\[\\(][^\\]\\)]{1,45}[\\]\\)]\\s*", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "^\\s*\\d{1,3}\\s*[.)\\-–—]\\s+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+(?:ft\\.?|feat\\.?|featuring)\\s+.*$", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-–—_ ").union(.whitespacesAndNewlines))

        var artist = rawArtist
            .replacingOccurrences(of: "\\s*-\\s*Topic$", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "official", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "vevo", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "\\b(?:records?|entertainment|channel|media|studio|music)\\b", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let sepRange = title.range(of: "\\s+[-–—]\\s+|\\s+_\\s+", options: .regularExpression),
           sepRange.lowerBound > title.startIndex && sepRange.upperBound < title.endIndex {
            let left = String(title[..<sepRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(title[sepRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if left.count >= 2 && right.count >= 2 {
                let la = artist.lowercased()
                let ll = left.lowercased()
                let lr = right.lowercased()
                if !la.isEmpty && (ll.contains(la) || la.contains(ll)) {
                    artist = left
                    title = right
                } else if !la.isEmpty && (lr.contains(la) || la.contains(lr)) {
                    artist = right
                    title = left
                } else if la.isEmpty || la == "youtube" || la == "soundcloud" {
                    artist = left
                    title = right
                } else {
                    title = left
                    artist = right
                }
            }
        }

        return (
            title.isEmpty ? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) : title,
            artist.isEmpty ? rawArtist.trimmingCharacters(in: .whitespacesAndNewlines) : artist
        )
    }
}

actor LrclibService {
    static let shared = LrclibService()

    private let userAgent = "Meowsic/1.2.0 (iOS)"
    private let cacheHitTtlMs: Int64 = 30 * 24 * 3600 * 1000
    private let cacheMissTtlMs: Int64 = 24 * 3600 * 1000

    private struct Record {
        let lrclibId: String
        let trackName: String
        let artistName: String
        let syncedLyrics: String
        let plainLyrics: String
        let instrumental: Bool
        let durationSec: Int
        let contentHash: String
        let candidateKey: String
    }

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    func getLyrics(
        for track: Track,
        cachedEntry: CachedLyricsEntry?,
        forceRefresh: Bool = false,
        forceWebFallback: Bool = false,
        googleCseApiKey: String = "",
        googleCseCx: String = "",
        excludeKeys: [String] = [],
        excludeHashes: [String] = []
    ) async -> (state: LyricsUiState, cacheToSave: CachedLyricsEntry?) {
        var rejKeys = Set((cachedEntry?.rejectedKeys ?? []) + excludeKeys)
        var rejHashes = Set((cachedEntry?.rejectedHashes ?? []) + excludeHashes)
        rejKeys.remove("")
        rejHashes.remove("")

        if !forceRefresh && !forceWebFallback, let cached = cachedEntry {
            let hasLyrics = !cached.syncedLrc.isEmpty || !cached.plainLyrics.isEmpty || cached.instrumental
            let ttl = hasLyrics ? cacheHitTtlMs : cacheMissTtlMs
            let rejected = (!cached.candidateKey.isEmpty && rejKeys.contains(cached.candidateKey))
                || (!cached.contentHash.isEmpty && rejHashes.contains(cached.contentHash))
            if !rejected && (TimeFormatters.nowMs() - cached.updatedAt) < ttl {
                return (entityToState(cached), nil)
            }
        }

        if forceWebFallback {
            if let web = await WebLyricsService.shared.searchWebLyrics(
                for: track,
                googleCseApiKey: googleCseApiKey,
                googleCseCx: googleCseCx
            ) {
                let entry = makeWebEntry(trackId: track.id, web: web, excludeKeys: rejKeys, excludeHashes: rejHashes)
                return (entityToState(entry), entry)
            }
            return (LyricsUiState(trackId: track.id, loaded: true, source: "web_none", sourceLabel: "Web"), nil)
        }

        var entry = await fetchFromLrclib(
            track: track,
            excludeKeys: rejKeys,
            excludeHashes: rejHashes,
            deepSearch: forceRefresh
        )

        // Automatic fallback to Google / Zing MP3 / Nhaccuatui / Genius when LRCLIB has no match
        if entry.syncedLrc.isEmpty && entry.plainLyrics.isEmpty && !entry.instrumental && !forceRefresh {
            if let web = await WebLyricsService.shared.searchWebLyrics(
                for: track,
                googleCseApiKey: googleCseApiKey,
                googleCseCx: googleCseCx
            ) {
                entry = makeWebEntry(trackId: track.id, web: web, excludeKeys: rejKeys, excludeHashes: rejHashes)
            }
        }

        return (entityToState(entry), entry)
    }

    private func makeWebEntry(
        trackId: String,
        web: WebLyricsResult,
        excludeKeys: Set<String>,
        excludeHashes: Set<String>
    ) -> CachedLyricsEntry {
        let norm = (!web.syncedLrc.isEmpty ? web.syncedLrc : web.plainLyrics).lowercased()
        let hash = String(Insecure.SHA1.hash(data: Data(norm.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
        return CachedLyricsEntry(
            trackId: trackId,
            syncedLrc: web.syncedLrc,
            plainLyrics: web.plainLyrics,
            instrumental: false,
            candidateKey: "web:\(web.source):\(hash)",
            contentHash: hash,
            matchedTrackName: web.matchedTrackName,
            matchedArtistName: web.matchedArtistName,
            remainingCandidates: 0,
            exhausted: false,
            rejectedKeys: Array(excludeKeys),
            rejectedHashes: Array(excludeHashes),
            source: web.source,
            sourceLabel: web.sourceLabel,
            updatedAt: TimeFormatters.nowMs()
        )
    }

    private func entityToState(_ entity: CachedLyricsEntry) -> LyricsUiState {
        let parsed = LrcParser.augmentWithInstrumentalMarkers(LrcParser.parseLrc(entity.syncedLrc))
        let src = entity.source ?? "lrclib"
        let label = entity.sourceLabel ?? (src == "lrclib" ? "LRCLIB" : src)
        return LyricsUiState(
            trackId: entity.trackId,
            isLoading: false,
            syncedLines: parsed,
            plainLyrics: entity.plainLyrics,
            instrumental: entity.instrumental,
            loaded: true,
            source: src,
            sourceLabel: label,
            candidateKey: entity.candidateKey,
            contentHash: entity.contentHash,
            matchedTrackName: entity.matchedTrackName,
            matchedArtistName: entity.matchedArtistName,
            remainingCandidates: entity.remainingCandidates,
            exhausted: entity.exhausted
        )
    }

    private func fetchFromLrclib(
        track: Track,
        excludeKeys: Set<String>,
        excludeHashes: Set<String>,
        deepSearch: Bool
    ) async -> CachedLyricsEntry {
        let pairs = extractPairs(rawTitle: track.title, rawArtist: track.artist)
        let primaryTitle = pairs.first?.0 ?? LrcParser.cleanTrackMetadata(rawTitle: track.title, rawArtist: track.artist).title
        let primaryArtist = pairs.first?.1 ?? LrcParser.cleanTrackMetadata(rawTitle: track.title, rawArtist: track.artist).artist
        let sec = Int(track.durationMs / 1000)
        let durationSec: Int? = (sec >= 1 && sec <= 3600) ? sec : nil

        func buildEntry(_ rec: Record?, remaining: Int = 0, exhausted: Bool = false) -> CachedLyricsEntry {
            CachedLyricsEntry(
                trackId: track.id,
                syncedLrc: rec?.syncedLyrics ?? "",
                plainLyrics: rec?.plainLyrics ?? "",
                instrumental: rec?.instrumental ?? false,
                candidateKey: rec?.candidateKey ?? "",
                contentHash: rec?.contentHash ?? "",
                matchedTrackName: rec?.trackName ?? "",
                matchedArtistName: rec?.artistName ?? "",
                remainingCandidates: remaining,
                exhausted: exhausted,
                rejectedKeys: Array(excludeKeys),
                rejectedHashes: Array(excludeHashes),
                source: rec != nil ? "lrclib" : "lrclib_none",
                sourceLabel: rec != nil ? "LRCLIB" : "",
                updatedAt: TimeFormatters.nowMs()
            )
        }

        if !deepSearch && !primaryTitle.isEmpty && !primaryArtist.isEmpty {
            if let exact = await queryGet(trackName: primaryTitle, artistName: primaryArtist, albumName: track.album, durationSec: durationSec) {
                let ranked = rankCandidates([exact], targetDurationSec: durationSec, targetTitle: primaryTitle, targetArtist: primaryArtist, excludeKeys: excludeKeys, excludeHashes: excludeHashes)
                if let best = ranked.best {
                    return buildEntry(best, remaining: ranked.remaining)
                }
            }
        }

        var collected: [Record] = []
        if !primaryTitle.isEmpty && !primaryArtist.isEmpty {
            async let s1 = querySearch(trackName: primaryTitle, artistName: primaryArtist)
            async let s2 = querySearch(q: "\(primaryTitle) \(primaryArtist)")
            let (r1, r2) = await (s1, s2)
            collected.append(contentsOf: r1 + r2)
        } else if !primaryTitle.isEmpty {
            collected.append(contentsOf: await querySearch(q: primaryTitle))
        }

        if deepSearch || rankCandidates(collected, targetDurationSec: durationSec, targetTitle: primaryTitle, targetArtist: primaryArtist, excludeKeys: excludeKeys, excludeHashes: excludeHashes).best == nil {
            for pair in pairs.dropFirst().prefix(2) {
                let query = [pair.0, pair.1].filter { !$0.isEmpty }.joined(separator: " ")
                if !query.isEmpty {
                    collected.append(contentsOf: await querySearch(q: query))
                }
            }
            if !primaryTitle.isEmpty {
                collected.append(contentsOf: await querySearch(trackName: primaryTitle, artistName: ""))
                let folded = foldText("\(primaryTitle) \(primaryArtist)")
                if !folded.isEmpty {
                    collected.append(contentsOf: await querySearch(q: folded))
                }
            }
        }

        let ranked = rankCandidates(collected, targetDurationSec: durationSec, targetTitle: primaryTitle, targetArtist: primaryArtist, excludeKeys: excludeKeys, excludeHashes: excludeHashes)
        if let best = ranked.best {
            return buildEntry(best, remaining: ranked.remaining, exhausted: false)
        }
        return buildEntry(nil, remaining: 0, exhausted: ranked.total > 0 || !excludeKeys.isEmpty || !excludeHashes.isEmpty)
    }

    private func queryGet(trackName: String, artistName: String, albumName: String, durationSec: Int?) async -> Record? {
        var comp = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [
            URLQueryItem(name: "track_name", value: trackName),
            URLQueryItem(name: "artist_name", value: artistName)
        ]
        if !albumName.isEmpty { items.append(URLQueryItem(name: "album_name", value: albumName)) }
        if let durationSec { items.append(URLQueryItem(name: "duration", value: String(durationSec))) }
        comp.queryItems = items
        guard let url = comp.url else { return nil }

        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(userAgent, forHTTPHeaderField: "Lrclib-Client")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return parseRecord(obj)
    }

    private func querySearch(trackName: String = "", artistName: String = "", q: String = "") async -> [Record] {
        var comp = URLComponents(string: "https://lrclib.net/api/search")!
        let cleanQ = q.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanT = trackName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanA = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanQ.isEmpty {
            comp.queryItems = [URLQueryItem(name: "q", value: cleanQ)]
        } else if !cleanT.isEmpty {
            var items = [URLQueryItem(name: "track_name", value: cleanT)]
            if !cleanA.isEmpty { items.append(URLQueryItem(name: "artist_name", value: cleanA)) }
            comp.queryItems = items
        } else {
            return []
        }
        guard let url = comp.url else { return [] }

        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(userAgent, forHTTPHeaderField: "Lrclib-Client")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return arr.compactMap { parseRecord($0) }
    }

    private func parseRecord(_ obj: [String: Any]) -> Record? {
        let synced = (obj["syncedLyrics"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = (obj["plainLyrics"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let instrumental = (obj["instrumental"] as? Bool) ?? false
        guard !synced.isEmpty || !plain.isEmpty || instrumental else { return nil }

        let norm = (!synced.isEmpty ? synced : (!plain.isEmpty ? plain : "__instrumental__"))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let digest = Insecure.SHA1.hash(data: Data(norm.utf8))
        let contentHash = digest.map { String(format: "%02x", $0) }.joined().prefix(16)
        let lrclibId = obj["id"].map { "\($0)" } ?? ""
        let candidateKey = !lrclibId.isEmpty ? "lrclib:\(lrclibId)" : "hash:\(contentHash)"

        return Record(
            lrclibId: lrclibId,
            trackName: (obj["trackName"] as? String ?? obj["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            artistName: (obj["artistName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            syncedLyrics: synced,
            plainLyrics: plain,
            instrumental: instrumental,
            durationSec: (obj["duration"] as? NSNumber)?.intValue ?? 0,
            contentHash: String(contentHash),
            candidateKey: candidateKey
        )
    }

    private func extractPairs(rawTitle: String, rawArtist: String) -> [(String, String)] {
        var pairs: [(String, String)] = []
        var seen = Set<String>()
        func push(_ t: String, _ a: String) {
            let ct = t.trimmingCharacters(in: .whitespacesAndNewlines)
            let ca = a.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ct.isEmpty else { return }
            let key = "\(foldText(ct))::\(foldText(ca))"
            if seen.insert(key).inserted { pairs.append((ct, ca)) }
        }

        let cleaned = LrcParser.cleanTrackMetadata(rawTitle: rawTitle, rawArtist: rawArtist)
        push(cleaned.title, cleaned.artist)

        let stripped = rawTitle
            .replacingOccurrences(of: "\\s*\\|.*$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[\\(\\[\\{][^)\\]\\}]*[\\)\\]\\}]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = stripped.components(separatedBy: " - ")
            .map { $0.replacingOccurrences(of: "\\s+(?:ft\\.?|feat\\.?|featuring)\\s+.*$", with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if parts.count == 2 {
            push(parts[1], parts[0])
            push(parts[0], parts[1])
            if !cleaned.artist.isEmpty {
                push(parts[1], cleaned.artist)
                push(parts[0], cleaned.artist)
            }
        }
        return pairs
    }

    private func foldText(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
            .lowercased()
    }

    private func tokenize(_ s: String) -> [String] {
        foldText(s)
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .split(separator: " ")
            .map(String.init)
    }

    private func scoreMatch(_ rec: Record, title: String, artist: String) -> Int {
        var score = 0
        let tToks = tokenize(title)
        let rToks = tokenize(rec.trackName)
        if !tToks.isEmpty && !rToks.isEmpty {
            if tToks.joined() == rToks.joined() {
                score += 60
            } else {
                let ts = Set(tToks), rs = Set(rToks)
                let shared = ts.intersection(rs).count
                if shared == 0 && ts.count >= 2 {
                    score -= 25
                } else {
                    let ratio = Double(shared) / Double(max(ts.count, rs.count))
                    let cover = Double(shared) / Double(min(ts.count, rs.count))
                    score += Int(round(ratio * 42 + cover * 12))
                }
            }
        }

        let aToks = tokenize(artist)
        let raToks = tokenize(rec.artistName)
        if !aToks.isEmpty && !raToks.isEmpty {
            let astr = aToks.joined(), rstr = raToks.joined()
            if astr == rstr { score += 32 }
            else if rstr.contains(astr) || astr.contains(rstr) { score += 24 }
            else {
                let ts = Set(aToks), rs = Set(raToks)
                let shared = ts.intersection(rs).count
                score += shared > 0 ? Int(round((Double(shared) / Double(max(ts.count, rs.count))) * 22)) : -8
            }
        }
        return score
    }

    private func rankCandidates(
        _ records: [Record],
        targetDurationSec: Int?,
        targetTitle: String,
        targetArtist: String,
        excludeKeys: Set<String>,
        excludeHashes: Set<String>
    ) -> (best: Record?, remaining: Int, total: Int) {
        var deduped: [Record] = []
        var byKey: [String: Int] = [:]
        var byHash: [String: Int] = [:]

        for rec in records {
            if let idx = byKey[rec.candidateKey] ?? byHash[rec.contentHash] {
                if deduped[idx].syncedLyrics.isEmpty && !rec.syncedLyrics.isEmpty {
                    deduped[idx] = rec
                }
                continue
            }
            let idx = deduped.count
            deduped.append(rec)
            if !rec.candidateKey.isEmpty { byKey[rec.candidateKey] = idx }
            if !rec.contentHash.isEmpty { byHash[rec.contentHash] = idx }
        }

        let eligible = deduped.filter {
            !excludeKeys.contains($0.candidateKey) && !excludeHashes.contains($0.contentHash)
        }

        let sorted = eligible.sorted { a, b in
            if !targetTitle.isEmpty {
                let ma = scoreMatch(a, title: targetTitle, artist: targetArtist) / 15
                let mb = scoreMatch(b, title: targetTitle, artist: targetArtist) / 15
                if ma != mb { return ma > mb }
            }
            let aExact = !a.syncedLyrics.isEmpty && targetDurationSec != nil && a.durationSec > 0 && abs(a.durationSec - targetDurationSec!) <= 3
            let bExact = !b.syncedLyrics.isEmpty && targetDurationSec != nil && b.durationSec > 0 && abs(b.durationSec - targetDurationSec!) <= 3
            if aExact != bExact { return aExact }

            let aClose = !a.syncedLyrics.isEmpty && (targetDurationSec == nil || a.durationSec <= 0 || abs(a.durationSec - targetDurationSec!) <= 15)
            let bClose = !b.syncedLyrics.isEmpty && (targetDurationSec == nil || b.durationSec <= 0 || abs(b.durationSec - targetDurationSec!) <= 15)
            if aClose != bClose { return aClose }

            if a.syncedLyrics.isEmpty != b.syncedLyrics.isEmpty { return !a.syncedLyrics.isEmpty }
            if a.plainLyrics.isEmpty != b.plainLyrics.isEmpty { return !a.plainLyrics.isEmpty }

            let aDiff = (targetDurationSec != nil && a.durationSec > 0) ? abs(a.durationSec - targetDurationSec!) : Int.max
            let bDiff = (targetDurationSec != nil && b.durationSec > 0) ? abs(b.durationSec - targetDurationSec!) : Int.max
            return aDiff < bDiff
        }

        return (sorted.first, max(0, sorted.count - 1), deduped.count)
    }
}
