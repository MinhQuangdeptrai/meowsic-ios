import Foundation
import SwiftUI

enum MusicSource: String, Codable, CaseIterable, Hashable, Identifiable {
    case youtube = "YOUTUBE"
    case soundcloud = "SOUNDCLOUD"
    case tiktok = "TIKTOK"
    case local = "LOCAL"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .youtube: return "YouTube"
        case .soundcloud: return "SoundCloud"
        case .tiktok: return "TikTok"
        case .local: return "Trong máy"
        }
    }

    var shortBadge: String {
        switch self {
        case .youtube: return "YT"
        case .soundcloud: return "SC"
        case .tiktok: return "TT"
        case .local: return "MÁY"
        }
    }

    var badgeColor: Color {
        switch self {
        case .youtube: return Color(red: 0.94, green: 0.27, blue: 0.27)
        case .soundcloud: return Color(red: 1.00, green: 0.45, blue: 0.14)
        case .tiktok: return Color(red: 0.16, green: 0.87, blue: 0.82)
        case .local: return Color(red: 0.49, green: 0.65, blue: 0.85)
        }
    }
}

enum SourceFilter: String, CaseIterable, Identifiable {
    case all = "ALL"
    case youtube = "YOUTUBE"
    case soundcloud = "SOUNDCLOUD"
    case tiktok = "TIKTOK"
    case local = "LOCAL"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Tất cả"
        case .youtube: return "YouTube"
        case .soundcloud: return "SoundCloud"
        case .tiktok: return "TikTok"
        case .local: return "Trong máy"
        }
    }

    var musicSource: MusicSource? {
        switch self {
        case .all: return nil
        case .youtube: return .youtube
        case .soundcloud: return .soundcloud
        case .tiktok: return .tiktok
        case .local: return .local
        }
    }
}

enum QueueSourceFilter: String, Codable, CaseIterable, Identifiable {
    case all = "ALL"
    case youtube = "YOUTUBE"
    case soundcloud = "SOUNDCLOUD"
    case tiktok = "TIKTOK"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Tất cả nguồn"
        case .youtube: return "Chỉ YouTube"
        case .soundcloud: return "Chỉ SoundCloud"
        case .tiktok: return "Chỉ TikTok"
        }
    }

    func matches(_ track: Track) -> Bool {
        switch self {
        case .all: return true
        case .youtube: return track.source == .youtube
        case .soundcloud: return track.source == .soundcloud
        case .tiktok: return track.source == .tiktok
        }
    }
}

enum AudioQuality: String, Codable, CaseIterable, Identifiable {
    case auto = "AUTO"
    case high = "HIGH"
    case dataSaver = "DATA_SAVER"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Tự động"
        case .high: return "Chất lượng cao"
        case .dataSaver: return "Tiết kiệm dữ liệu"
        }
    }
}

enum RepeatMode: String, Codable, CaseIterable {
    case off = "OFF"
    case all = "ALL"
    case one = "ONE"
}

enum ShuffleMode: String, Codable, CaseIterable, Identifiable {
    case off = "OFF"
    case queue = "QUEUE"
    case artist = "ARTIST"
    case taste = "TASTE"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Tắt trộn bài"
        case .queue: return "Trộn hàng đợi"
        case .artist: return "Trộn theo tác giả (< 6 phút)"
        case .taste: return "Trộn theo gu (< 6 phút)"
        }
    }
}

// MARK: - UI Studio Theme & Customization Models (Ported from Meowsic PC)

enum UiThemeStyle: String, Codable, CaseIterable, Identifiable {
    case standard = "STANDARD"
    case minimal = "MINIMAL"
    case liquidGlass = "LIQUID_GLASS"
    case spatial3D = "SPATIAL_3D"
    case warmGlass = "WARM_GLASS"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return "UI thường"
        case .minimal: return "Tối giản"
        case .liquidGlass: return "LiquidGlass"
        case .spatial3D: return "Spatial 3D"
        case .warmGlass: return "Glassy Warm"
        }
    }

    var descriptionVi: String {
        switch self {
        case .standard: return "Giao diện chuẩn với nền làm mờ cân bằng và thẻ tối hiện đại."
        case .minimal: return "Màu tối thuần sạch mắt, ít hiệu ứng rối, tối đa tốc độ."
        case .liquidGlass: return "Hiệu ứng kính mờ trong suốt, viền sáng và chuyển động mượt mà (Meowsic PRE)."
        case .spatial3D: return "Kính không gian đa lớp lấy cảm hứng visionOS, đồng bộ ánh sáng màu bài hát (Meowsic PRE)."
        case .warmGlass: return "Kính mờ ấm áp lấy cảm hứng Glassy Dashboard: bokeh cam đất nung dịu mắt và điểm nhấn san hô (Meowsic PRE)."
        }
    }

    var isPremiumOnly: Bool {
        switch self {
        case .liquidGlass, .spatial3D, .warmGlass: return true
        case .standard, .minimal: return false
        }
    }
}

enum AppFontChoice: String, Codable, CaseIterable, Identifiable {
    case beVietnam = "be-vietnam"
    case system = "system"
    case rounded = "rounded"
    case bumble = "bumble"
    case serif = "serif"
    case mono = "mono"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .beVietnam: return "Mặc định hiện đại"
        case .system: return "Hệ thống iOS (SF Pro)"
        case .rounded: return "Tròn mềm (Rounded)"
        case .bumble: return "Bumble Tròn Bầu"
        case .serif: return "Cổ điển (Serif)"
        case .mono: return "Kỹ thuật (Monospace)"
        }
    }

    var isPremiumOnly: Bool { self == .bumble }

    var design: Font.Design {
        switch self {
        case .beVietnam, .system: return .default
        case .rounded, .bumble: return .rounded
        case .serif: return .serif
        case .mono: return .monospaced
        }
    }
}

enum ArtworkShapeStyle: String, Codable, CaseIterable, Identifiable {
    case rounded = "rounded"
    case pill = "pill"
    case square = "square"
    case circle = "circle"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rounded: return "Bo góc"
        case .pill: return "Bo tròn mềm"
        case .square: return "Vuông sắc nét"
        case .circle: return "Đĩa tròn"
        }
    }
}

enum ListDensityStyle: String, Codable, CaseIterable, Identifiable {
    case compact = "compact"
    case normal = "normal"
    case cozy = "cozy"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: return "Gọn (Compact)"
        case .normal: return "Cân bằng"
        case .cozy: return "Thoáng (Cozy)"
        }
    }
}

enum LyricAlignmentStyle: String, Codable, CaseIterable, Identifiable {
    case left = "left"
    case center = "center"
    case right = "right"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .left: return "Căn trái"
        case .center: return "Căn giữa"
        case .right: return "Căn phải"
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    var unitPointAnchor: UnitPoint {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }
}

struct UiCustomSettings: Codable, Equatable {
    var accentMode: String = "DYNAMIC" // "DYNAMIC" | "CUSTOM"
    var customAccentHex: String = "#34c77b"
    var fontChoice: AppFontChoice = .beVietnam
    var density: ListDensityStyle = .normal
    var artworkShape: ArtworkShapeStyle = .rounded
    var borderRadius: Double = 18
    var cardScale: Double = 1.0
    var backdropVisible: Bool = true
    var backdropBlur: Double = 44
    var backdropDim: Double = 72
    var glassBlur: Double = 22
    var lyricFontSize: Double = 18
    var lyricGap: Double = 14
    var lyricAlign: LyricAlignmentStyle = .center
    var lyricGlow: Bool = true
    var reduceMotion: Bool = false
    var customBackgroundFileName: String? = nil

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accentMode = (try? c.decodeIfPresent(String.self, forKey: .accentMode)) ?? "DYNAMIC"
        customAccentHex = (try? c.decodeIfPresent(String.self, forKey: .customAccentHex)) ?? "#34c77b"
        fontChoice = (try? c.decodeIfPresent(AppFontChoice.self, forKey: .fontChoice)) ?? .beVietnam
        density = (try? c.decodeIfPresent(ListDensityStyle.self, forKey: .density)) ?? .normal
        artworkShape = (try? c.decodeIfPresent(ArtworkShapeStyle.self, forKey: .artworkShape)) ?? .rounded
        borderRadius = (try? c.decodeIfPresent(Double.self, forKey: .borderRadius)) ?? 18
        cardScale = (try? c.decodeIfPresent(Double.self, forKey: .cardScale)) ?? 1.0
        backdropVisible = (try? c.decodeIfPresent(Bool.self, forKey: .backdropVisible)) ?? true
        backdropBlur = (try? c.decodeIfPresent(Double.self, forKey: .backdropBlur)) ?? 44
        backdropDim = (try? c.decodeIfPresent(Double.self, forKey: .backdropDim)) ?? 72
        glassBlur = (try? c.decodeIfPresent(Double.self, forKey: .glassBlur)) ?? 22
        lyricFontSize = (try? c.decodeIfPresent(Double.self, forKey: .lyricFontSize)) ?? 18
        lyricGap = (try? c.decodeIfPresent(Double.self, forKey: .lyricGap)) ?? 14
        lyricAlign = (try? c.decodeIfPresent(LyricAlignmentStyle.self, forKey: .lyricAlign)) ?? .center
        lyricGlow = (try? c.decodeIfPresent(Bool.self, forKey: .lyricGlow)) ?? true
        reduceMotion = (try? c.decodeIfPresent(Bool.self, forKey: .reduceMotion)) ?? false
        customBackgroundFileName = try? c.decodeIfPresent(String.self, forKey: .customBackgroundFileName)
    }
}

struct AccentSwatch: Identifiable {
    let id: String
    let name: String
    let hex: String

    init(name: String, hex: String) {
        self.id = hex
        self.name = name
        self.hex = hex
    }

    static let presets: [AccentSwatch] = [
        AccentSwatch(name: "Xanh Meowsic", hex: "#34c77b"),
        AccentSwatch(name: "Xanh Ngọc", hex: "#22d3ee"),
        AccentSwatch(name: "Xanh Dương", hex: "#60a5fa"),
        AccentSwatch(name: "Tím Lavender", hex: "#a78bfa"),
        AccentSwatch(name: "Hồng Pastel", hex: "#f472b6"),
        AccentSwatch(name: "Cam Hoàng Hôn", hex: "#fb923c"),
        AccentSwatch(name: "Vàng Hổ Phách", hex: "#fbbf24"),
        AccentSwatch(name: "Đỏ San Hô", hex: "#f87171")
    ]
}

struct UiStudioPreset: Identifiable {
    let id: String
    let label: String
    let premiumOnly: Bool
    let themeStyle: UiThemeStyle
    let custom: UiCustomSettings

    static let all: [UiStudioPreset] = {
        var def = UiCustomSettings()

        var minimal = UiCustomSettings()
        minimal.density = .compact
        minimal.cardScale = 0.90
        minimal.borderRadius = 12
        minimal.backdropVisible = false

        var dreamy = UiCustomSettings()
        dreamy.borderRadius = 24
        dreamy.artworkShape = .pill
        dreamy.backdropBlur = 56
        dreamy.backdropDim = 48
        dreamy.glassBlur = 28
        dreamy.lyricGlow = true

        var large = UiCustomSettings()
        large.density = .cozy
        large.cardScale = 1.12
        large.lyricFontSize = 22
        large.lyricGap = 18

        var cinema = UiCustomSettings()
        cinema.accentMode = "CUSTOM"
        cinema.customAccentHex = "#a78bfa"
        cinema.artworkShape = .circle
        cinema.backdropBlur = 36
        cinema.backdropDim = 58
        cinema.lyricFontSize = 24
        cinema.lyricGlow = true

        var spatial = UiCustomSettings()
        spatial.accentMode = "DYNAMIC"
        spatial.customAccentHex = "#34c77b"
        spatial.borderRadius = 22
        spatial.artworkShape = .rounded
        spatial.backdropBlur = 44
        spatial.backdropDim = 56
        spatial.glassBlur = 24
        spatial.lyricGlow = true

        var warm = UiCustomSettings()
        warm.accentMode = "CUSTOM"
        warm.customAccentHex = "#d96b4e"
        warm.borderRadius = 22
        warm.backdropBlur = 52
        warm.backdropDim = 40
        warm.glassBlur = 24

        return [
            UiStudioPreset(id: "default", label: "Mặc định Meowsic", premiumOnly: false, themeStyle: .standard, custom: def),
            UiStudioPreset(id: "compact-minimal", label: "Tối giản Gọn gàng", premiumOnly: false, themeStyle: .minimal, custom: minimal),
            UiStudioPreset(id: "large-readable", label: "Chữ lớn Dễ đọc", premiumOnly: false, themeStyle: .standard, custom: large),
            UiStudioPreset(id: "dreamy-glass", label: "Kính mờ Mộng mơ", premiumOnly: true, themeStyle: .liquidGlass, custom: dreamy),
            UiStudioPreset(id: "cinema-bold", label: "Rạp hát Đậm chất", premiumOnly: true, themeStyle: .liquidGlass, custom: cinema),
            UiStudioPreset(id: "spatial-3d-pre", label: "Không gian Spatial 3D", premiumOnly: true, themeStyle: .spatial3D, custom: spatial),
            UiStudioPreset(id: "warm-glass-pre", label: "Glassy Warm", premiumOnly: true, themeStyle: .warmGlass, custom: warm)
        ]
    }()
}

// MARK: - Core Track & Stream Models

struct Track: Codable, Identifiable, Hashable, Equatable {
    let id: String
    let source: MusicSource
    let sourceId: String
    var title: String
    var artist: String
    var durationMs: Int64
    var thumbnailUrl: String
    var album: String
    var localFileName: String?
    var downloadAllowed: Bool
    var recoReason: String?

    init(
        id: String? = nil,
        source: MusicSource,
        sourceId: String,
        title: String,
        artist: String,
        durationMs: Int64 = 0,
        thumbnailUrl: String = "",
        album: String = "",
        localFileName: String? = nil,
        downloadAllowed: Bool? = nil,
        recoReason: String? = nil
    ) {
        self.id = id ?? Track.buildId(source: source, sourceId: sourceId)
        self.source = source
        self.sourceId = sourceId
        self.title = title
        self.artist = artist
        self.durationMs = max(0, durationMs)
        self.thumbnailUrl = thumbnailUrl
        self.album = album
        self.localFileName = localFileName
        self.downloadAllowed = downloadAllowed ?? (source != .local)
        self.recoReason = recoReason
    }

    static func buildId(source: MusicSource, sourceId: String) -> String {
        "\(source.rawValue):\(sourceId)"
    }
}

struct SearchPage {
    let tracks: [Track]
    let nextPageToken: String?
}

struct AudioStreamCandidate: Codable, Hashable {
    let url: String
    let mimeType: String
    let codec: String
    let bitrateKbps: Int
    let isOpus: Bool
    let isM4aOrAac: Bool
    let expiresAtEpochMs: Int64
    let isHls: Bool
    let requestUserAgent: String?
    let clientName: String?
}

struct ResolvedAudioStream: Codable, Hashable {
    let trackId: String
    let streamUrl: String
    let mimeType: String
    let codec: String
    let bitrateKbps: Int
    let expiresAtEpochMs: Int64
    let isLocalFile: Bool
    let isHls: Bool
    let requestUserAgent: String?
    let clientName: String?
}

struct ResolvedVideoStream: Codable, Hashable {
    let trackId: String
    let streamUrl: String
    let mimeType: String
    let codec: String
    let width: Int
    let height: Int
    let bitrateKbps: Int
    let expiresAtEpochMs: Int64
    let requestUserAgent: String?
}

// MARK: - Library & Sync Entities (SYNC_CONTRACT v1)

struct UserProfile: Codable, Equatable {
    var userId: String
    var email: String
    var displayName: String
    var avatar: String
    var isGoogleAccount: Bool
    var editedAt: Int64
    var updatedAt: Int64
    var deleted: Bool
    var schemaVersion: Int
    var deviceId: String
    var pendingSync: Bool
}

struct PlaylistRecord: Codable, Identifiable, Equatable {
    var id: String
    var userId: String
    var name: String
    var coverFileName: String?
    var createdAt: Int64
    var editedAt: Int64
    var updatedAt: Int64
    var deleted: Bool
    var schemaVersion: Int
    var deviceId: String
    var pendingSync: Bool

    init(
        id: String,
        userId: String,
        name: String,
        coverFileName: String? = nil,
        createdAt: Int64,
        editedAt: Int64,
        updatedAt: Int64,
        deleted: Bool,
        schemaVersion: Int,
        deviceId: String,
        pendingSync: Bool
    ) {
        self.id = id
        self.userId = userId
        self.name = name
        self.coverFileName = coverFileName
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.updatedAt = updatedAt
        self.deleted = deleted
        self.schemaVersion = schemaVersion
        self.deviceId = deviceId
        self.pendingSync = pendingSync
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = try c.decode(String.self, forKey: .userId)
        name = try c.decode(String.self, forKey: .name)
        coverFileName = try? c.decodeIfPresent(String.self, forKey: .coverFileName)
        createdAt = try c.decode(Int64.self, forKey: .createdAt)
        editedAt = try c.decode(Int64.self, forKey: .editedAt)
        updatedAt = try c.decode(Int64.self, forKey: .updatedAt)
        deleted = try c.decode(Bool.self, forKey: .deleted)
        schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        deviceId = (try? c.decodeIfPresent(String.self, forKey: .deviceId)) ?? ""
        pendingSync = (try? c.decodeIfPresent(Bool.self, forKey: .pendingSync)) ?? false
    }
}

struct PlaylistTrackRecord: Codable, Identifiable, Equatable {
    var id: String
    var playlistId: String
    var trackId: String
    var position: Double
    var addedAt: Int64
    var editedAt: Int64
    var updatedAt: Int64
    var deleted: Bool
    var schemaVersion: Int
    var deviceId: String
    var pendingSync: Bool
}

struct LikedTrackRecord: Codable, Identifiable, Equatable {
    var id: String { "\(userId):\(trackId)" }
    var trackId: String
    var syncId: String
    var userId: String
    var likedAt: Int64
    var editedAt: Int64
    var updatedAt: Int64
    var deleted: Bool
    var schemaVersion: Int
    var deviceId: String
    var pendingSync: Bool
}

struct HistoryRecord: Codable, Identifiable, Equatable {
    var id: String
    var trackId: String
    var userId: String
    var playedAt: Int64
    var editedAt: Int64
    var updatedAt: Int64
    var deleted: Bool
    var schemaVersion: Int
    var deviceId: String
    var pendingSync: Bool
}

enum DownloadStatus: String, Codable {
    case queued = "QUEUED"
    case downloading = "DOWNLOADING"
    case paused = "PAUSED"
    case completed = "COMPLETED"
    case failed = "FAILED"
}

struct OfflineDownloadRecord: Codable, Identifiable, Equatable {
    var id: String { trackId }
    var trackId: String
    var fileName: String
    var coverFileName: String?
    var byteSize: Int64
    var downloadedAt: Int64
    var status: DownloadStatus
    var progressPercent: Int
    var errorMessage: String?

    init(
        trackId: String,
        fileName: String,
        coverFileName: String? = nil,
        byteSize: Int64,
        downloadedAt: Int64,
        status: DownloadStatus,
        progressPercent: Int = 0,
        errorMessage: String? = nil
    ) {
        self.trackId = trackId
        self.fileName = fileName
        self.coverFileName = coverFileName
        self.byteSize = byteSize
        self.downloadedAt = downloadedAt
        self.status = status
        self.progressPercent = progressPercent
        self.errorMessage = errorMessage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackId = try c.decode(String.self, forKey: .trackId)
        fileName = (try? c.decodeIfPresent(String.self, forKey: .fileName)) ?? ""
        coverFileName = try? c.decodeIfPresent(String.self, forKey: .coverFileName)
        byteSize = (try? c.decodeIfPresent(Int64.self, forKey: .byteSize)) ?? 0
        downloadedAt = (try? c.decodeIfPresent(Int64.self, forKey: .downloadedAt)) ?? 0
        status = (try? c.decodeIfPresent(DownloadStatus.self, forKey: .status)) ?? .failed
        progressPercent = (try? c.decodeIfPresent(Int.self, forKey: .progressPercent)) ?? (status == .completed ? 100 : 0)
        errorMessage = try? c.decodeIfPresent(String.self, forKey: .errorMessage)
    }
}

struct ListeningSignalRecord: Codable, Equatable {
    var trackId: String
    var title: String
    var artist: String
    var artistKey: String
    var source: MusicSource
    var durationMs: Int64
    var playCount: Int
    var completeCount: Int
    var repeatCount: Int
    var lateSkipCount: Int
    var midSkipCount: Int
    var earlySkipCount: Int
    var lastPlayedAt: Int64
}

struct ArtistTransitionRecord: Codable, Equatable {
    var fromArtistKey: String
    var toArtistKey: String
    var count: Int
    var updatedAt: Int64
}

struct LastPlaybackSnapshot: Codable, Equatable {
    var currentTrack: Track
    var queue: [Track]
    var currentIndex: Int
    var positionMs: Int64
    var savedAt: Int64
}

struct AppSettings: Codable, Equatable {
    var audioQuality: AudioQuality = .auto
    var dataSaverEnabled: Bool = false
    var autoPlayRelated: Bool = true
    var dynamicAccent: Bool = true
    var playbackRate: Double = 1.0
    var volume: Double = 1.0
    var customSoundCloudClientId: String = ""
    var googleCseApiKey: String = ""
    var googleCseCx: String = ""
    var lyricsOffsetsMs: [String: Int] = [:]
    var uiThemeStyle: UiThemeStyle = .standard
    var uiCustom: UiCustomSettings = UiCustomSettings()
    var cinemaLyricsVisible: Bool = true
    var cinemaVideoScale: Double = 1.0
    var showLyricsOffsetControls: Bool = false
    var queueSourceFilter: QueueSourceFilter = .all
    var premiumUnlocked: Bool = false
    var premiumCodeMasked: String = ""
    var premiumActivatedAt: Int64 = 0
    var premiumExpiresAt: Int64 = 0
    var premiumKeyId: String = ""
    var premiumTier: String = ""
    var devModeUnlocked: Bool = false
    var obsEnabled: Bool = false
    var obsStyle: String = "SYNC"
    var obsHideWhenPaused: Bool = false
    var obsShowRemainingTime: Bool = true
    var editedAt: Int64 = 0
    var deviceId: String = ""
    var pendingSync: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        audioQuality = (try? c.decodeIfPresent(AudioQuality.self, forKey: .audioQuality)) ?? .auto
        dataSaverEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .dataSaverEnabled)) ?? false
        autoPlayRelated = (try? c.decodeIfPresent(Bool.self, forKey: .autoPlayRelated)) ?? true
        dynamicAccent = (try? c.decodeIfPresent(Bool.self, forKey: .dynamicAccent)) ?? true
        playbackRate = (try? c.decodeIfPresent(Double.self, forKey: .playbackRate)) ?? 1.0
        volume = (try? c.decodeIfPresent(Double.self, forKey: .volume)) ?? 1.0
        customSoundCloudClientId = (try? c.decodeIfPresent(String.self, forKey: .customSoundCloudClientId)) ?? ""
        googleCseApiKey = (try? c.decodeIfPresent(String.self, forKey: .googleCseApiKey)) ?? ""
        googleCseCx = (try? c.decodeIfPresent(String.self, forKey: .googleCseCx)) ?? ""
        lyricsOffsetsMs = (try? c.decodeIfPresent([String: Int].self, forKey: .lyricsOffsetsMs)) ?? [:]
        uiThemeStyle = (try? c.decodeIfPresent(UiThemeStyle.self, forKey: .uiThemeStyle)) ?? .standard
        uiCustom = (try? c.decodeIfPresent(UiCustomSettings.self, forKey: .uiCustom)) ?? UiCustomSettings()
        cinemaLyricsVisible = (try? c.decodeIfPresent(Bool.self, forKey: .cinemaLyricsVisible)) ?? true
        cinemaVideoScale = (try? c.decodeIfPresent(Double.self, forKey: .cinemaVideoScale)) ?? 1.0
        showLyricsOffsetControls = (try? c.decodeIfPresent(Bool.self, forKey: .showLyricsOffsetControls)) ?? false
        queueSourceFilter = (try? c.decodeIfPresent(QueueSourceFilter.self, forKey: .queueSourceFilter)) ?? .all
        premiumUnlocked = (try? c.decodeIfPresent(Bool.self, forKey: .premiumUnlocked)) ?? false
        premiumCodeMasked = (try? c.decodeIfPresent(String.self, forKey: .premiumCodeMasked)) ?? ""
        premiumActivatedAt = (try? c.decodeIfPresent(Int64.self, forKey: .premiumActivatedAt)) ?? 0
        premiumExpiresAt = (try? c.decodeIfPresent(Int64.self, forKey: .premiumExpiresAt)) ?? 0
        premiumKeyId = (try? c.decodeIfPresent(String.self, forKey: .premiumKeyId)) ?? ""
        premiumTier = (try? c.decodeIfPresent(String.self, forKey: .premiumTier)) ?? ""
        devModeUnlocked = (try? c.decodeIfPresent(Bool.self, forKey: .devModeUnlocked)) ?? false
        obsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .obsEnabled)) ?? false
        obsStyle = (try? c.decodeIfPresent(String.self, forKey: .obsStyle)) ?? "SYNC"
        obsHideWhenPaused = (try? c.decodeIfPresent(Bool.self, forKey: .obsHideWhenPaused)) ?? false
        obsShowRemainingTime = (try? c.decodeIfPresent(Bool.self, forKey: .obsShowRemainingTime)) ?? true
        editedAt = (try? c.decodeIfPresent(Int64.self, forKey: .editedAt)) ?? 0
        deviceId = (try? c.decodeIfPresent(String.self, forKey: .deviceId)) ?? ""
        pendingSync = (try? c.decodeIfPresent(Bool.self, forKey: .pendingSync)) ?? false
    }
}

struct LyricsLine: Identifiable, Hashable, Codable {
    var id: String { "\(timeMs)_\(text)_\(isInstrumentalMarker ? 1 : 0)" }
    let timeMs: Int64
    let text: String
    let isInstrumentalMarker: Bool

    init(timeMs: Int64, text: String, isInstrumentalMarker: Bool = false) {
        self.timeMs = max(0, timeMs)
        self.text = text
        self.isInstrumentalMarker = isInstrumentalMarker
    }
}

struct CachedLyricsEntry: Codable, Equatable {
    var trackId: String
    var syncedLrc: String
    var plainLyrics: String
    var instrumental: Bool
    var candidateKey: String
    var contentHash: String
    var matchedTrackName: String
    var matchedArtistName: String
    var remainingCandidates: Int
    var exhausted: Bool
    var rejectedKeys: [String]
    var rejectedHashes: [String]
    var source: String?
    var sourceLabel: String?
    var updatedAt: Int64
}

struct LyricsUiState: Equatable {
    var trackId: String = ""
    var isLoading: Bool = false
    var syncedLines: [LyricsLine] = []
    var plainLyrics: String = ""
    var instrumental: Bool = false
    var loaded: Bool = false
    var source: String = "lrclib"
    var sourceLabel: String = ""
    var candidateKey: String = ""
    var contentHash: String = ""
    var matchedTrackName: String = ""
    var matchedArtistName: String = ""
    var remainingCandidates: Int = 0
    var exhausted: Bool = false

    var isSynced: Bool { !syncedLines.isEmpty }
}

enum SyncStatusKind: String {
    case idle
    case syncing
    case synced
    case offline
    case error
}

struct SyncUiState: Equatable {
    var kind: SyncStatusKind = .idle
    var message: String = ""
    var lastSyncedAtMs: Int64 = 0
}

struct SharedPlaylistPayload: Codable, Equatable, Hashable {
    let name: String
    let tracks: [Track]
}

struct SharedFriendPayload: Codable, Equatable {
    let userId: String
    let email: String
    let displayName: String
    let avatarUrl: String
    let playlists: [SharedPlaylistPayload]
}

struct FriendRecord: Codable, Identifiable, Equatable {
    var id: String { userId }
    var userId: String
    var email: String
    var displayName: String
    var avatarUrl: String
    var playlists: [SharedPlaylistPayload]
    var addedAt: Int64
}

struct DailyMixCluster: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let artists: [String]
    let moods: [String]
    let query: String
    let seedTrack: Track?
}

struct TasteProfile: Equatable {
    var topArtists: [String] = []
    var topGenres: [String] = []
    var topMoods: [String] = []
    var seedCount: Int = 0
    var summaryVi: String = "Nghe vài bài đầu để Meowsic học gu nhạc của bạn"
    var artistScores: [String: Double] = [:]
    var genreScores: [String: Double] = [:]
    var moodScores: [String: Double] = [:]
    var dislikedArtistKeys: Set<String> = []
    var coListenNeighbors: [String: [String: Double]] = [:]
    var clusters: [DailyMixCluster] = []
    var seedTracks: [Track] = []
}

struct RadioMix: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let seedTrack: Track
    let query: String
    let tracks: [Track]
    let thumbs: [String]
    let bgHex: String
}

enum TimeFormatters {
    static func formatMs(_ ms: Int64) -> String {
        let totalSec = max(0, Int(ms / 1000))
        let h = totalSec / 3600
        let m = (totalSec % 3600) / 60
        let s = totalSec % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let mb = Double(bytes) / (1024.0 * 1024.0)
        if mb >= 1.0 {
            return String(format: "%.1f MB", mb)
        }
        return "\(max(1, Int(round(Double(bytes) / 1024.0)))) KB"
    }

    static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }
}
