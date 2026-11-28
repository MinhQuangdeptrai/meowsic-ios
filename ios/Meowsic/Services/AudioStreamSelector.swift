import Foundation
import Network

enum NetworkMonitor {
    static let shared = NetworkStatusObserver()
}

final class NetworkStatusObserver {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.nhaccuatoi.meowsic.network")
    private let lock = NSLock()
    private var _isOnline = true
    private var _isExpensive = false

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.lock()
            self._isOnline = (path.status == .satisfied)
            self._isExpensive = path.isExpensive
            self.lock.unlock()
        }
        monitor.start(queue: queue)
    }

    var isOnline: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isOnline
    }

    var isMetered: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isExpensive
    }
}

enum AudioStreamSelector {
    static let defaultStreamTtlMs: Int64 = 45 * 60 * 1000
    private static let expireRegex = try? NSRegularExpression(pattern: "(?:[?&]|/)expire[=/](\\d{9,11})", options: [.caseInsensitive])

    /// iOS AVPlayer cannot decode WebM/Opus or Ogg Vorbis/Opus containers natively.
    static func isPlayableOnIOS(_ candidate: AudioStreamCandidate) -> Bool {
        let combined = "\(candidate.mimeType) \(candidate.codec)".lowercased()
        if candidate.isOpus || combined.contains("webm") || combined.contains("opus") || combined.contains("ogg") {
            return false
        }
        return !candidate.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func codecPriority(_ candidate: AudioStreamCandidate) -> Int {
        if candidate.isM4aOrAac { return 2 }
        if candidate.mimeType.lowercased().contains("mpeg") || candidate.codec.lowercased() == "mp3" { return 1 }
        return 0
    }

    private static func sortByMode(_ candidates: [AudioStreamCandidate], mode: String) -> [AudioStreamCandidate] {
        guard candidates.count > 1 else { return candidates }

        if mode == "HIGH" {
            let maxBitrate = candidates.map(\.bitrateKbps).max() ?? 0
            let topTier = Int(Double(maxBitrate) * 0.80)
            return candidates.sorted { a, b in
                let aTop = a.bitrateKbps >= topTier ? 1 : 0
                let bTop = b.bitrateKbps >= topTier ? 1 : 0
                if aTop != bTop { return aTop > bTop }
                let cpA = codecPriority(a)
                let cpB = codecPriority(b)
                if cpA != cpB { return cpA > cpB }
                return a.bitrateKbps > b.bitrateKbps
            }
        }

        if mode == "DATA_SAVER" {
            return candidates.sorted { a, b in
                let aInBand = (a.bitrateKbps >= 64 && a.bitrateKbps <= 96) ? 1 : 0
                let bInBand = (b.bitrateKbps >= 64 && b.bitrateKbps <= 96) ? 1 : 0
                if aInBand != bInBand { return aInBand > bInBand }
                let aDist = a.bitrateKbps > 0 ? abs(a.bitrateKbps - 80) : Int.max
                let bDist = b.bitrateKbps > 0 ? abs(b.bitrateKbps - 80) : Int.max
                if aDist != bDist { return aDist < bDist }
                return codecPriority(a) > codecPriority(b)
            }
        }

        // AUTO_METERED
        let targetKbps = 96
        return candidates.sorted { a, b in
            let aDist = abs(a.bitrateKbps - targetKbps)
            let bDist = abs(b.bitrateKbps - targetKbps)
            if aDist != bDist { return aDist < bDist }
            return codecPriority(a) > codecPriority(b)
        }
    }

    static func rankStreams(
        trackId: String,
        candidates: [AudioStreamCandidate],
        quality: AudioQuality = .high,
        isMeteredNetwork: Bool = false
    ) throws -> [ResolvedAudioStream] {
        var seen = Set<String>()
        var valid: [AudioStreamCandidate] = []
        for c in candidates where isPlayableOnIOS(c) {
            if seen.insert(c.url).inserted {
                valid.append(c)
            }
        }
        guard !valid.isEmpty else {
            throw NSError(
                domain: "MeowsicStream",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy luồng âm thanh tương thích iOS cho bài hát này."]
            )
        }

        let effectiveMode: String
        switch quality {
        case .dataSaver: effectiveMode = "DATA_SAVER"
        case .auto: effectiveMode = isMeteredNetwork ? "AUTO_METERED" : "HIGH"
        case .high: effectiveMode = "HIGH"
        }

        let progressive = valid.filter { !$0.isHls }
        let hls = valid.filter { $0.isHls }
        let ordered = sortByMode(progressive, mode: effectiveMode) + sortByMode(hls, mode: effectiveMode)

        return ordered.map { chosen in
            ResolvedAudioStream(
                trackId: trackId,
                streamUrl: chosen.url,
                mimeType: chosen.mimeType,
                codec: chosen.codec,
                bitrateKbps: chosen.bitrateKbps,
                expiresAtEpochMs: chosen.expiresAtEpochMs,
                isLocalFile: false,
                isHls: chosen.isHls,
                requestUserAgent: chosen.requestUserAgent,
                clientName: chosen.clientName
            )
        }
    }

    static func parseExpiryEpochMs(streamUrl: String, nowEpochMs: Int64 = TimeFormatters.nowMs()) -> Int64 {
        guard let regex = expireRegex else { return nowEpochMs + defaultStreamTtlMs }
        let range = NSRange(streamUrl.startIndex..<streamUrl.endIndex, in: streamUrl)
        if let match = regex.firstMatch(in: streamUrl, options: [], range: range),
           let numRange = Range(match.range(at: 1), in: streamUrl),
           let sec = Int64(streamUrl[numRange]), sec > 1_000_000_000 {
            return sec * 1000
        }
        return nowEpochMs + defaultStreamTtlMs
    }
}
