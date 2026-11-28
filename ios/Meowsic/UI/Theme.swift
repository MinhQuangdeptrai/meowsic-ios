import SwiftUI
import UIKit

enum MeowsicTheme {
    static let bg = Color(red: 0.043, green: 0.055, blue: 0.075)        // #0B0E13
    static let surface = Color(red: 0.071, green: 0.090, blue: 0.125)   // #121720
    static let surfaceHigh = Color(red: 0.114, green: 0.145, blue: 0.196) // #1D2532
    static let outline = Color(red: 0.184, green: 0.231, blue: 0.306)   // #2F3B4E
    static let textPrimary = Color(red: 0.933, green: 0.949, blue: 0.969) // #EEF2F7
    static let textSecondary = Color(red: 0.580, green: 0.631, blue: 0.706) // #94A1B4
    static let defaultAccent = Color(red: 0.204, green: 0.780, blue: 0.482) // #34C77B

    static func backgroundColor(for style: UiThemeStyle) -> Color {
        switch style {
        case .minimal: return Color.black
        case .warmGlass: return Color(red: 0.98, green: 0.94, blue: 0.89)
        case .standard, .liquidGlass, .spatial3D: return bg
        }
    }

    static func surfaceColor(for style: UiThemeStyle) -> Color {
        switch style {
        case .minimal: return Color(red: 0.07, green: 0.07, blue: 0.08)
        case .liquidGlass: return Color.white.opacity(0.08)
        case .spatial3D: return Color.white.opacity(0.10)
        case .warmGlass: return Color.white.opacity(0.68)
        case .standard: return surface
        }
    }

    static func primaryTextColor(for style: UiThemeStyle) -> Color {
        style == .warmGlass ? Color(red: 0.18, green: 0.11, blue: 0.08) : textPrimary
    }

    static func secondaryTextColor(for style: UiThemeStyle) -> Color {
        style == .warmGlass ? Color(red: 0.45, green: 0.34, blue: 0.28) : textSecondary
    }

    static func artworkRadius(shape: ArtworkShapeStyle, size: CGFloat, defaultRadius: CGFloat) -> CGFloat {
        switch shape {
        case .square: return 4
        case .rounded: return defaultRadius
        case .pill: return size * 0.28
        case .circle: return size / 2.0
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch cleaned.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 52, 199, 123)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }
}

final class ImageMemoryCache {
    static let shared = ImageMemoryCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 180
    }

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ img: UIImage, for key: String) {
        cache.setObject(img, forKey: key as NSString)
    }
}

struct ArtworkImage: View {
    let urlString: String
    var trackId: String? = nil
    var localCoverFileName: String? = nil
    var size: CGFloat = 52
    var cornerRadius: CGFloat = 10
    var respectShapePreference: Bool = true

    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var offlineManager: OfflineDownloadManager
    @State private var loadedImage: UIImage?

    private var effectiveRadius: CGFloat {
        guard respectShapePreference else { return cornerRadius }
        return MeowsicTheme.artworkRadius(
            shape: storage.settings.uiCustom.artworkShape,
            size: size,
            defaultRadius: cornerRadius
        )
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous)
                .fill(MeowsicTheme.surfaceHigh)

            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: max(14, size * 0.34), weight: .semibold))
                    .foregroundColor(MeowsicTheme.textSecondary.opacity(0.75))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
        )
        .task(id: "\(urlString)|\(trackId ?? "")|\(localCoverFileName ?? "")") {
            await load()
        }
    }

    private func load() async {
        // 1. Custom cover file in Documents/Covers/
        if let localCoverFileName, !localCoverFileName.isEmpty {
            let fileUrl = LocalStorageStore.coversDirectory.appendingPathComponent(localCoverFileName)
            if let img = UIImage(contentsOfFile: fileUrl.path) {
                loadedImage = img
                return
            }
        }

        // 2. Offline saved cover image
        if let trackId, let offUrl = offlineManager.localCoverURL(for: trackId),
           let img = UIImage(contentsOfFile: offUrl.path) {
            loadedImage = img
            return
        }

        // 3. Base64 data URI (synced profile avatar)
        if urlString.hasPrefix("data:image/"),
           let commaIdx = urlString.firstIndex(of: ",") {
            let b64 = String(urlString[urlString.index(after: commaIdx)...])
            if let data = Data(base64Encoded: b64), let img = UIImage(data: data) {
                loadedImage = img
                return
            }
        }

        guard !urlString.isEmpty else {
            loadedImage = nil
            return
        }
        if let cached = ImageMemoryCache.shared.image(for: urlString) {
            loadedImage = cached
            return
        }
        guard let url = URL(string: urlString) else { return }
        if url.isFileURL, let img = UIImage(contentsOfFile: url.path) {
            loadedImage = img
            return
        }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let img = UIImage(data: data) {
            ImageMemoryCache.shared.store(img, for: urlString)
            loadedImage = img
        }
    }
}

struct GlobalBackdropView: View {
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var custom: UiCustomSettings { storage.settings.uiCustom }

    var body: some View {
        ZStack {
            MeowsicTheme.backgroundColor(for: style)

            if custom.backdropVisible {
                if let bgFile = custom.customBackgroundFileName, !bgFile.isEmpty {
                    let bgUrl = LocalStorageStore.coversDirectory.appendingPathComponent(bgFile)
                    if let uiImg = UIImage(contentsOfFile: bgUrl.path) {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: custom.backdropBlur * 0.65)
                            .opacity(1.0 - (custom.backdropDim / 120.0))
                    }
                } else if let cur = player.currentTrack {
                    ArtworkImage(
                        urlString: cur.thumbnailUrl,
                        trackId: cur.id,
                        size: 520,
                        cornerRadius: 0,
                        respectShapePreference: false
                    )
                    .scaleEffect(1.35)
                    .blur(radius: custom.backdropBlur)
                    .opacity(style == .warmGlass ? 0.25 : max(0.08, (100.0 - custom.backdropDim) / 100.0))
                }
            }

            if style == .spatial3D {
                RadialGradient(
                    colors: [player.dynamicAccentColor.opacity(0.28), Color.clear],
                    center: .topLeading,
                    startRadius: 20,
                    endRadius: 420
                )
                RadialGradient(
                    colors: [player.dynamicAccentColor.opacity(0.20), Color.clear],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: 380
                )
            } else if style == .warmGlass {
                LinearGradient(
                    colors: [
                        Color(red: 0.99, green: 0.88, blue: 0.78).opacity(0.70),
                        Color(red: 0.97, green: 0.92, blue: 0.87).opacity(0.85)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .ignoresSafeArea()
    }
}

struct StartupSplashView: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            MeowsicTheme.bg.ignoresSafeArea()
            RadialGradient(
                colors: [MeowsicTheme.defaultAccent.opacity(0.22), Color.clear],
                center: .center,
                startRadius: 10,
                endRadius: 240
            )
            VStack(spacing: 16) {
                Image(systemName: "headphones.circle.fill")
                    .font(.system(size: 74))
                    .foregroundStyle(MeowsicTheme.defaultAccent)
                    .scaleEffect(pulse ? 1.06 : 0.96)
                    .animation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true), value: pulse)

                HStack(spacing: 8) {
                    Text("MEOWSIC")
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .foregroundColor(MeowsicTheme.textPrimary)
                    Text("iOS")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MeowsicTheme.defaultAccent.opacity(0.22))
                        .foregroundColor(MeowsicTheme.defaultAccent)
                        .clipShape(Capsule())
                }
                Text("Âm nhạc tinh gọn · Nghe theo gu riêng")
                    .font(.caption)
                    .foregroundColor(MeowsicTheme.textSecondary)
            }
        }
        .onAppear { pulse = true }
    }
}

struct SourceBadge: View {
    let source: MusicSource

    var body: some View {
        Text(source.shortBadge)
            .font(.system(size: 9, weight: .bold))
            .tracking(0.3)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(source.badgeColor.opacity(0.18))
            .foregroundColor(source.badgeColor)
            .clipShape(Capsule())
    }
}

struct TrackRowView: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var offlineManager: OfflineDownloadManager

    let track: Track
    var onTap: () -> Void

    private var isActive: Bool { player.currentTrack?.id == track.id }
    private var isLiked: Bool { storage.isLiked(track.id) }
    private var offlineRecord: OfflineDownloadRecord? { storage.offlineDownload(for: track.id) }
    private var style: UiThemeStyle { storage.settings.uiThemeStyle }

    private var rowPad: CGFloat {
        switch storage.settings.uiCustom.density {
        case .compact: return 3
        case .normal: return 6
        case .cozy: return 10
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ArtworkImage(urlString: track.thumbnailUrl, trackId: track.id, size: 52, cornerRadius: 10)
                    .overlay(alignment: .center) {
                        if isActive {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.black.opacity(0.45))
                            Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(player.dynamicAccentColor)
                        }
                    }

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.system(.subheadline, design: storage.settings.uiCustom.fontChoice.design).weight(.semibold))
                        .foregroundColor(isActive ? player.dynamicAccentColor : MeowsicTheme.primaryTextColor(for: style))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        SourceBadge(source: track.source)
                        if offlineRecord?.status == .completed {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(MeowsicTheme.defaultAccent)
                        }
                        Text(track.artist)
                            .font(.caption)
                            .foregroundColor(MeowsicTheme.secondaryTextColor(for: style))
                            .lineLimit(1)
                        if let reason = track.recoReason, !reason.isEmpty {
                            Text("· \(reason)")
                                .font(.caption2)
                                .foregroundColor(player.dynamicAccentColor.opacity(0.9))
                                .lineLimit(1)
                        } else if track.durationMs > 0 {
                            Text("· \(TimeFormatters.formatMs(track.durationMs))")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(MeowsicTheme.secondaryTextColor(for: style).opacity(0.85))
                        }
                    }
                }

                Spacer(minLength: 4)

                Menu {
                    Button {
                        player.playNext(track)
                        container.showToast("Sẽ phát tiếp theo")
                    } label: {
                        Label("Phát tiếp theo", systemImage: "text.insert")
                    }

                    Button {
                        player.addToQueue(track)
                        container.showToast("Đã thêm vào hàng chờ")
                    } label: {
                        Label("Thêm vào hàng chờ", systemImage: "text.badge.plus")
                    }

                    Button {
                        container.toggleLike(track)
                    } label: {
                        Label(isLiked ? "Bỏ yêu thích" : "Yêu thích", systemImage: isLiked ? "heart.slash" : "heart")
                    }

                    Button {
                        container.playlistPickerTrack = track
                    } label: {
                        Label("Thêm vào Playlist", systemImage: "music.note.list")
                    }

                    if track.source != .local {
                        if offlineRecord?.status == .completed {
                            Button(role: .destructive) {
                                offlineManager.removeDownload(trackId: track.id)
                                container.showToast("Đã xóa bản tải offline")
                            } label: {
                                Label("Xóa bản tải offline", systemImage: "trash")
                            }
                        } else {
                            Button {
                                offlineManager.download(track)
                                container.showToast("Đang tải nghe offline...")
                            } label: {
                                Label("Tải nghe Offline", systemImage: "arrow.down.circle")
                            }
                        }

                        ShareLink(item: MeowsicShareCodec.buildTrackShareText(track)) {
                            Label("Chia sẻ bài hát", systemImage: "square.and.arrow.up")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(MeowsicTheme.secondaryTextColor(for: style))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
            }
            .padding(.vertical, rowPad)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PlaylistPickerSheet: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @Environment(\.dismiss) private var dismiss

    let track: Track
    @State private var newName: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Tạo playlist mới") {
                    HStack {
                        TextField("Tên playlist mới...", text: $newName)
                        Button("Tạo") {
                            let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            container.createPlaylist(name: clean, initialTrack: track)
                            dismiss()
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("Chọn playlist hiện có") {
                    if storage.activePlaylists.isEmpty {
                        Text("Chưa có playlist nào.")
                            .foregroundColor(MeowsicTheme.textSecondary)
                    } else {
                        ForEach(storage.activePlaylists) { pl in
                            Button {
                                container.addTrack(track, toPlaylist: pl.id)
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "music.note.list")
                                        .foregroundColor(container.player.dynamicAccentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pl.name)
                                            .foregroundColor(MeowsicTheme.textPrimary)
                                        Text("\(storage.tracks(inPlaylist: pl.id).count) bài hát")
                                            .font(.caption)
                                            .foregroundColor(MeowsicTheme.textSecondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(MeowsicTheme.bg)
            .navigationTitle("Thêm vào Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

struct SleepTimerSheet: View {
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss

    @State private var customHours: Int = 0
    @State private var customMinutes: Int = 20

    private let presets = [15, 30, 45, 60]

    var body: some View {
        NavigationStack {
            List {
                Section("Chọn nhanh") {
                    ForEach(presets, id: \.self) { mins in
                        Button {
                            player.setSleepTimer(hours: 0, minutes: mins)
                            dismiss()
                        } label: {
                            HStack {
                                Text("\(mins) phút")
                                    .foregroundColor(MeowsicTheme.textPrimary)
                                Spacer()
                                Image(systemName: "moon.zzz")
                                    .foregroundColor(player.dynamicAccentColor)
                            }
                        }
                    }

                    Button {
                        player.setSleepTimerEndOfTrack()
                        dismiss()
                    } label: {
                        HStack {
                            Text("Tắt khi hết bài hát hiện tại")
                                .foregroundColor(MeowsicTheme.textPrimary)
                            Spacer()
                            if player.sleepTimerMode == .endOfTrack {
                                Image(systemName: "checkmark")
                                    .foregroundColor(player.dynamicAccentColor)
                            }
                        }
                    }
                }

                Section("Tùy chỉnh giờ & phút (tối đa 8 giờ)") {
                    Stepper("Giờ: \(customHours)", value: $customHours, in: 0...8)
                    Stepper("Phút: \(customMinutes)", value: $customMinutes, in: 0...59)
                    Button {
                        player.setSleepTimer(hours: customHours, minutes: customMinutes)
                        dismiss()
                    } label: {
                        Text("Đặt hẹn giờ (\(customHours)g \(customMinutes)p)")
                            .fontWeight(.semibold)
                            .foregroundColor(player.dynamicAccentColor)
                    }
                    .disabled(customHours == 0 && customMinutes == 0)
                }

                if player.sleepTimerMode != .off {
                    Section {
                        Button(role: .destructive) {
                            player.cancelSleepTimer()
                            dismiss()
                        } label: {
                            Text("Hủy hẹn giờ (\(player.sleepRemainingText))")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(MeowsicTheme.bg)
            .navigationTitle("Hẹn giờ tắt nhạc")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

struct PasteLinkSheet: View {
    @EnvironmentObject var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var inputText: String = ""
    @State private var isResolving: Bool = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Hỗ trợ link YouTube, SoundCloud, TikTok hoặc mã chia sẻ meowsic://")
                    .font(.subheadline)
                    .foregroundColor(MeowsicTheme.textSecondary)

                TextField("Dán link hoặc mã Meowsic...", text: $inputText, axis: .vertical)
                    .lineLimit(3...6)
                    .padding(12)
                    .background(MeowsicTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(MeowsicTheme.outline, lineWidth: 1)
                    )

                HStack(spacing: 12) {
                    Button {
                        if let clip = UIPasteboard.general.string {
                            inputText = clip
                        }
                    } label: {
                        Label("Dán từ Clipboard", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(MeowsicTheme.surfaceHigh)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Button {
                        Task {
                            isResolving = true
                            await container.handleIncomingInput(inputText)
                            isResolving = false
                            dismiss()
                        }
                    } label: {
                        HStack {
                            if isResolving { ProgressView().tint(.black) }
                            Text("Mở ngay")
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(container.player.dynamicAccentColor)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isResolving)
                }

                Spacer()
            }
            .padding()
            .background(MeowsicTheme.bg.ignoresSafeArea())
            .navigationTitle("Phát từ Link / Mã")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
            .onAppear {
                if inputText.isEmpty, let clip = UIPasteboard.general.string,
                   clip.contains("http") || clip.contains("meowsic://") {
                    inputText = clip
                }
            }
        }
    }
}
