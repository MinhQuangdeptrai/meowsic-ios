import SwiftUI

// MARK: - Radio Station Preview Sheet

struct RadioPreviewSheet: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss

    let mix: RadioMix

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var primaryText: Color { MeowsicTheme.primaryTextColor(for: style) }
    private var secondaryText: Color { MeowsicTheme.secondaryTextColor(for: style) }
    private var cardSurface: Color { MeowsicTheme.surfaceColor(for: style) }

    var body: some View {
        NavigationStack {
            ZStack {
                GlobalBackdropView()

                VStack(spacing: 0) {
                    // Header Hero
                    VStack(spacing: 12) {
                        let thumbs = mix.thumbs.isEmpty ? [mix.seedTrack.thumbnailUrl] : mix.thumbs
                        HStack(spacing: -14) {
                            ForEach(Array(thumbs.prefix(3).enumerated()), id: \.offset) { idx, t in
                                ArtworkImage(
                                    urlString: t,
                                    trackId: idx == 0 ? mix.seedTrack.id : nil,
                                    size: 68,
                                    cornerRadius: 34,
                                    respectShapePreference: false
                                )
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1.5))
                            }
                        }

                        Text(mix.title)
                            .font(.title3.bold())
                            .foregroundColor(primaryText)
                            .multilineTextAlignment(.center)
                        Text(mix.subtitle)
                            .font(.caption)
                            .foregroundColor(secondaryText)

                        HStack(spacing: 12) {
                            Button {
                                container.startRadioMix(mix, shuffled: false)
                                dismiss()
                            } label: {
                                Label("Phát tất cả", systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(player.dynamicAccentColor)
                                    .foregroundColor(.black)
                                    .clipShape(Capsule())
                            }

                            Button {
                                container.startRadioMix(mix, shuffled: true)
                                dismiss()
                            } label: {
                                Label("Trộn phát", systemImage: "shuffle")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(cardSurface)
                                    .foregroundColor(primaryText)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding()

                    if mix.tracks.isEmpty {
                        Spacer()
                        Text("Nhấn Phát tất cả để Meowsic tự động phối danh sách bài hát liên quan.")
                            .font(.subheadline)
                            .foregroundColor(secondaryText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(mix.tracks) { track in
                                    TrackRowView(track: track) {
                                        player.playTrack(track, inQueue: mix.tracks)
                                        dismiss()
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 24)
                        }
                    }
                }
            }
            .navigationTitle("Đài phát đề xuất")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Friends & Friend Playlists Sheet

struct FriendsSheet: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @Environment(\.dismiss) private var dismiss

    @State private var friendInput = ""

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var primaryText: Color { MeowsicTheme.primaryTextColor(for: style) }
    private var secondaryText: Color { MeowsicTheme.secondaryTextColor(for: style) }
    private var cardSurface: Color { MeowsicTheme.surfaceColor(for: style) }

    var body: some View {
        NavigationStack {
            List {
                Section("Thêm bạn bằng mã meowsic://friend") {
                    HStack(spacing: 8) {
                        TextField("Dán mã meowsic://friend...", text: $friendInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            if let clip = UIPasteboard.general.string {
                                friendInput = clip
                            }
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                                .foregroundColor(container.player.dynamicAccentColor)
                        }
                        Button("Thêm") {
                            if let payload = MeowsicShareCodec.decodeFriendProfile(friendInput) {
                                storage.addOrUpdateFriend(payload)
                                friendInput = ""
                                container.showToast("Đã thêm \(payload.displayName) vào danh sách bạn bè")
                            } else {
                                container.showToast("Mã bạn bè không hợp lệ")
                            }
                        }
                        .disabled(friendInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .listRowBackground(cardSurface)
                }

                Section("Danh sách bạn bè (\(storage.activeFriends.count))") {
                    if storage.activeFriends.isEmpty {
                        Text("Chưa có bạn bè nào. Hãy xin mã hồ sơ meowsic://friend từ bạn bè của bạn.")
                            .font(.caption)
                            .foregroundColor(secondaryText)
                            .listRowBackground(cardSurface)
                    } else {
                        ForEach(storage.activeFriends) { fr in
                            NavigationLink {
                                FriendPlaylistsSheet(friend: fr)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(urlString: fr.avatarUrl, size: 46, cornerRadius: 23, respectShapePreference: false)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(fr.displayName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(primaryText)
                                        Text("\(fr.playlists.count) playlist công khai")
                                            .font(.caption)
                                            .foregroundColor(secondaryText)
                                    }
                                }
                            }
                            .listRowBackground(cardSurface)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                storage.removeFriend(userId: storage.activeFriends[idx].userId)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(GlobalBackdropView())
            .navigationTitle("Bạn bè Meowsic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

struct FriendPlaylistsSheet: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var syncService: FirebaseSyncService

    let friend: FriendRecord

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var primaryText: Color { MeowsicTheme.primaryTextColor(for: style) }
    private var secondaryText: Color { MeowsicTheme.secondaryTextColor(for: style) }
    private var cardSurface: Color { MeowsicTheme.surfaceColor(for: style) }

    var body: some View {
        List {
            ForEach(friend.playlists, id: \.name) { pl in
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pl.name)
                                .font(.headline)
                                .foregroundColor(primaryText)
                            Text("\(pl.tracks.count) bài hát")
                                .font(.caption)
                                .foregroundColor(secondaryText)
                        }
                        Spacer()
                        Button("Lưu") {
                            let created = storage.createPlaylist(name: "\(pl.name) (\(friend.displayName))")
                            for t in pl.tracks { storage.addTrack(t, toPlaylist: created.id) }
                            syncService.notifyLocalChange()
                            container.showToast("Đã lưu playlist \"\(pl.name)\"")
                        }
                        .buttonStyle(.bordered)

                        if let first = pl.tracks.first {
                            Button {
                                player.playTrack(first, inQueue: pl.tracks)
                            } label: {
                                Image(systemName: "play.fill")
                                    .foregroundColor(.black)
                                    .padding(8)
                                    .background(player.dynamicAccentColor)
                                    .clipShape(Circle())
                            }
                        }
                    }
                    .listRowBackground(cardSurface)

                    ForEach(pl.tracks) { track in
                        TrackRowView(track: track) {
                            player.playTrack(track, inQueue: pl.tracks)
                        }
                        .listRowBackground(cardSurface)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(GlobalBackdropView())
        .navigationTitle(friend.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Dev Console Sheet

struct DevConsoleSheet: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var mediaCache: MediaCacheManager
    @Environment(\.dismiss) private var dismiss

    @State private var cmdInput = ""
    @State private var logs: [String] = [
        "Meowsic Dev Console v1.2.0",
        "Lệnh hỗ trợ: /help, /grant-pre, /revoke-pre, /status, /reset-ui, /clear-cache"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundColor(MeowsicTheme.defaultAccent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
                .background(Color.black.opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MeowsicTheme.outline, lineWidth: 1))

                HStack(spacing: 8) {
                    TextField("Nhập lệnh (/help)...", text: $cmdInput)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(10)
                        .background(MeowsicTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onSubmit { runCommand() }

                    Button("Chạy") { runCommand() }
                        .buttonStyle(.borderedProminent)
                }

                HStack(spacing: 8) {
                    ForEach(["/status", "/grant-pre", "/revoke-pre", "/reset-ui"], id: \.self) { quick in
                        Button(quick) {
                            cmdInput = quick
                            runCommand()
                        }
                        .font(.caption2.monospaced())
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding()
            .background(MeowsicTheme.bg.ignoresSafeArea())
            .navigationTitle("Dev Console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }

    private func runCommand() {
        let raw = cmdInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !raw.isEmpty else { return }
        logs.append("> \(raw)")
        cmdInput = ""

        switch raw {
        case "/help":
            logs.append("Commands: /grant-pre, /revoke-pre, /status, /reset-ui, /clear-cache")
        case "/grant-pre":
            storage.updateSettings {
                $0.premiumUnlocked = true
                $0.premiumTier = "DEV-GRANT"
                $0.premiumCodeMasked = "DEV-OVERRIDE"
            }
            logs.append("OK: Meowsic PRE unlocked locally.")
        case "/revoke-pre":
            storage.updateSettings {
                $0.premiumUnlocked = false
                $0.premiumTier = ""
                $0.premiumCodeMasked = ""
                $0.obsEnabled = false
                if $0.uiThemeStyle.isPremiumOnly { $0.uiThemeStyle = .standard }
            }
            container.syncObsServer()
            logs.append("OK: Meowsic PRE revoked.")
        case "/status":
            let s = storage.settings
            logs.append("Version: 1.2.0 | User: \(storage.activeUserId) | PRE: \(s.premiumUnlocked) (\(s.premiumTier))")
            logs.append("Style: \(s.uiThemeStyle.rawValue) | Quality: \(storage.effectiveAudioQuality.rawValue) | Cache: \(TimeFormatters.formatBytes(mediaCache.totalCachedBytes))")
        case "/reset-ui":
            storage.updateSettings {
                $0.uiThemeStyle = .standard
                $0.uiCustom = UiCustomSettings()
            }
            container.player.refreshAccentForCurrentTrack()
            logs.append("OK: UI Studio reset to default.")
        case "/clear-cache":
            mediaCache.clearAll()
            storage.clearCachesOnly()
            logs.append("OK: Cleared audio cache & lyrics cache.")
        default:
            logs.append("Unknown command: \(raw)")
        }
    }
}

// MARK: - OBS Preview Sheet

struct ObsPreviewSheet: View {
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var obsServer: ObsOverlayServer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Xem trước Widget OBS Browser Source")
                    .font(.caption)
                    .foregroundColor(MeowsicTheme.textSecondary)

                // Mockup widget card matching PC/OBS style
                HStack(spacing: 14) {
                    ArtworkImage(
                        urlString: player.currentTrack?.thumbnailUrl ?? "",
                        trackId: player.currentTrack?.id,
                        size: 64,
                        cornerRadius: 12,
                        respectShapePreference: false
                    )
                    VStack(alignment: .leading, spacing: 5) {
                        Text(player.currentTrack?.title ?? "Chưa phát nhạc")
                            .font(.headline)
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(player.currentTrack?.artist ?? "Meowsic iOS")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.75))
                            .lineLimit(1)
                        GeometryReader { g in
                            let ratio = player.durationMs > 0 ? min(1.0, max(0.0, Double(player.positionMs) / Double(player.durationMs))) : 0.35
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.18))
                                Capsule().fill(player.dynamicAccentColor).frame(width: g.size.width * ratio)
                            }
                        }
                        .frame(height: 5)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial)
                .background(Color.black.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.20), lineWidth: 1))
                .padding(.horizontal)

                VStack(alignment: .leading, spacing: 6) {
                    Text("URL cho OBS Studio (cùng mạng Wi-Fi / LAN):")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(MeowsicTheme.textSecondary)
                    Text(obsServer.overlayUrl)
                        .font(.footnote.monospaced())
                        .foregroundColor(player.dynamicAccentColor)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MeowsicTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 20)
            .background(MeowsicTheme.bg.ignoresSafeArea())
            .navigationTitle("OBS Overlay (\(storage.settings.obsStyle))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Searchable FAQ Sheet (Q1–Q10)

struct FaqSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private struct FaqItem: Identifiable {
        let id: String
        let q: String
        let a: String
    }

    private let items: [FaqItem] = [
        FaqItem(id: "Q1", q: "Q1. Meowsic iOS lấy nhạc từ đâu và có miễn phí không?", a: "Meowsic phát nhạc trực tiếp từ YouTube, SoundCloud, TikTok cùng file âm thanh có sẵn trên máy. Hoàn toàn miễn phí, không chèn quảng cáo giữa bài hát."),
        FaqItem(id: "Q2", q: "Q2. Vì sao bài hát mới tìm đôi lúc mất 1–2 giây đầu hoặc cần thử lại?", a: "Ứng dụng tự chọn định dạng âm thanh tương thích iOS AVPlayer (M4A/AAC/MP3) trực tiếp trên máy bạn mà không cần server trung gian. Nếu link hết hạn, nhấn Tiếp/Phát lại để tự làm mới."),
        FaqItem(id: "Q3", q: "Q3. Bộ nhớ đệm (Cache) 400 MB và Nhạc Offline khác nhau thế nào?", a: "Nhạc Offline bạn chủ động bấm Tải được lưu vĩnh viễn cùng ảnh bìa để nghe khi tắt mạng. Bộ nhớ đệm 400 MB tự động lưu tạm các bài vừa nghe và tự xoay vòng xóa bài cũ nhất khi vượt 400 MB."),
        FaqItem(id: "Q4", q: "Q4. Lời bài hát lấy từ đâu? Nếu không có trên LRCLIB thì sao?", a: "Meowsic ưu tiên lời karaoke đồng bộ từ LRCLIB. Nếu không có hoặc bạn bấm Tìm lời Web, app tự tìm trên Zing MP3 (kèm karaoke .lrc), Nhaccuatui và Genius."),
        FaqItem(id: "Q5", q: "Q5. Đồng bộ Cloud giữa iPhone, Android và Windows PC hoạt động ra sao?", a: "Chỉ cần dán cùng một file firebase-web-config.json / google-services.json và đăng nhập cùng tài khoản Google. Playlist, Yêu thích, Lịch sử và Cài đặt sẽ tự hợp nhất."),
        FaqItem(id: "Q6", q: "Q6. Meowsic PRE gồm những tính năng gì?", a: "Mở khóa giao diện LiquidGlass, Spatial 3D, Glassy Warm, font Bumble Tròn Bầu, chất lượng phát Cao (High Quality) và OBS / Streamer LAN Overlay."),
        FaqItem(id: "Q7", q: "Q7. Cách dùng OBS Browser Source trên iPhone?", a: "Bật OBS Overlay trong Tài khoản -> Cài đặt khi iPhone và máy tính chung mạng Wi-Fi, sao chép link http://<IP-iPhone>:48920/obs dán vào Browser Source trong OBS Studio."),
        FaqItem(id: "Q8", q: "Q8. Cách cài đặt file .ipa không cần App Store và gia hạn sau 7 ngày?", a: "Bạn có thể dùng Sideloadly, AltStore hoặc SideStore trên iPhone. Với SideStore, app tự gia hạn qua Wi-Fi mà không cần cắm lại máy tính."),
        FaqItem(id: "Q9", q: "Q9. Dán link YouTube, SoundCloud hoặc mã meowsic:// ở đâu?", a: "Vào Tìm kiếm -> dán link thẳng vào ô tìm kiếm hoặc nhấn nút Dán link / Mã ở Trang chủ & Thư viện để phát bài, nhập Playlist hoặc kết bạn."),
        FaqItem(id: "Q10", q: "Q10. Làm sao nhập file MP3/FLAC/WAV có sẵn trong iPhone?", a: "Vào Thư viện -> Trong máy -> Nhập từ Tệp (Files), hoặc chép file nhạc vào thư mục Trên iPhone của tôi -> Meowsic.")
    ]

    private var filtered: [FaqItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if q.isEmpty { return items }
        return items.filter {
            $0.q.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(q) ||
            $0.a.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.q)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(MeowsicTheme.textPrimary)
                    Text(item.a)
                        .font(.caption)
                        .foregroundColor(MeowsicTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                .listRowBackground(MeowsicTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(MeowsicTheme.bg.ignoresSafeArea())
            .searchable(text: $searchText, prompt: "Tìm câu hỏi FAQ...")
            .navigationTitle("Câu hỏi thường gặp (FAQ)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

// MARK: - License & Credits Sheet (Điều 1–5)

struct LicenseSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("THỎA THUẬN CẤP PHÉP NGƯỜI DÙNG CUỐI (EULA) — MEOWSIC")
                        .font(.headline)
                        .foregroundColor(MeowsicTheme.defaultAccent)

                    clause("Điều 1: Quyền sử dụng phần mềm", "Bạn được cấp quyền sử dụng ứng dụng Meowsic iOS miễn phí cho mục đích nghe nhạc cá nhân, phi thương mại.")
                    clause("Điều 2: Nguồn nội dung bên thứ ba", "Mọi luồng âm thanh/video, ảnh bìa và lời bài hát được truy xuất trực tiếp từ các dịch vụ công khai (YouTube, SoundCloud, TikTok, LRCLIB, Zing MP3, Nhaccuatui, Genius). Meowsic không lưu trữ nội dung có bản quyền trên máy chủ riêng.")
                    clause("Điều 3: Quyền riêng tư & Dữ liệu", "Lịch sử nghe, gu âm nhạc (Taste Engine), playlist và khóa kích hoạt được lưu cục bộ trên iPhone của bạn. Đồng bộ đám mây chỉ kích hoạt khi bạn chủ động đăng nhập Firebase riêng.")
                    clause("Điều 4: Giới hạn trách nhiệm", "Tác giả không chịu trách nhiệm đối với các gián đoạn phát sinh do thay đổi chính sách hoặc kết nối từ các nền tảng nguồn bên thứ ba.")
                    clause("Điều 5: Mã nguồn mở & Ghi nhận", "Phần mềm xây dựng bằng Swift, SwiftUI, AVFoundation, CryptoKit, Network Framework trên iOS 16+. Xin cảm ơn cộng đồng LRCLIB và tất cả người dùng đã đóng góp phản hồi cho Meowsic.")
                }
                .padding()
            }
            .background(MeowsicTheme.bg.ignoresSafeArea())
            .navigationTitle("Giấy phép & Credits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }

    private func clause(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundColor(MeowsicTheme.textPrimary)
            Text(body)
                .font(.caption)
                .foregroundColor(MeowsicTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MeowsicTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - What's New Sheet (v1.2.0)

struct WhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Meowsic iOS v1.2.0 — Bản cập nhật lớn")
                        .font(.title3.bold())
                        .foregroundColor(MeowsicTheme.defaultAccent)

                    feature("UI Studio & 5 Giao diện", "Hỗ trợ UI thường, Tối giản, LiquidGlass (PRE), Spatial 3D (PRE) và Glassy Warm (PRE) cùng 7 bộ Preset, chọn màu nhấn & ảnh nền cá nhân.")
                    feature("Taste Engine 35 thể loại & Daily Mix", "Phân tích gu nghe theo 3 khung thời gian, tự tạo Daily Mix 1..4 và Đài phát đề xuất xem trước danh sách.")
                    feature("Cinema Video & 3 chế độ Trộn bài", "Xem video YouTube/TikTok đồng bộ không tiếng trong trình phát (hỗ trợ xoay ngang Side-by-Side), trộn theo Tác giả/Gu (< 6 phút) và lọc nguồn hàng chờ.")
                    feature("Tìm lời Web đa nguồn", "Ngoài LRCLIB, tự động bổ sung lời bài hát từ Zing MP3, Nhaccuatui và Genius kèm nhãn nguồn.")
                    feature("Bộ nhớ đệm 400 MB & Offline nâng cấp", "Lưu cache nhạc thông minh xoay vòng LRU, tải ảnh bìa offline, tạm dừng/tiếp tục tải và tải nguyên Playlist.")
                    feature("Hồ sơ Bạn bè, Meowsic PRE & OBS Overlay", "Đổi avatar, kết nối bạn bè bằng mã meowsic://friend, phát trạng thái qua mạng LAN port 48920 cho OBS Studio.")
                }
                .padding()
            }
            .background(MeowsicTheme.bg.ignoresSafeArea())
            .navigationTitle("Có gì mới (v1.2.0)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }

    private func feature(_ title: String, _ desc: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("• \(title)")
                .font(.subheadline.weight(.bold))
                .foregroundColor(MeowsicTheme.textPrimary)
            Text(desc)
                .font(.caption)
                .foregroundColor(MeowsicTheme.textSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MeowsicTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Donate QR Sheet

struct DonateQrSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Cảm ơn bạn đã ủng hộ Meowsic!")
                    .font(.headline)
                    .foregroundColor(MeowsicTheme.textPrimary)

                Image("DonateQR")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 280, maxHeight: 380)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 6)

                Text("Quét mã VietQR trên bằng ứng dụng ngân hàng hoặc MoMo để tiếp thêm động lực cho tác giả duy trì app hoàn toàn miễn phí.")
                    .font(.caption)
                    .foregroundColor(MeowsicTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                Spacer()
            }
            .padding(.top, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MeowsicTheme.bg.ignoresSafeArea())
            .navigationTitle("Ủng hộ Meowsic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}
