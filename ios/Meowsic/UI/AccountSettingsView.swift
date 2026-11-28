import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct AccountSettingsView: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var offlineManager: OfflineDownloadManager
    @EnvironmentObject var mediaCache: MediaCacheManager
    @EnvironmentObject var syncService: FirebaseSyncService
    @EnvironmentObject var obsServer: ObsOverlayServer

    @State private var searchQuery = ""
    @State private var showFirebaseSheet = false
    @State private var showDeleteAlert = false
    @State private var showEditNameAlert = false
    @State private var editNameText = ""
    @State private var pickedAvatarItem: PhotosPickerItem? = nil
    @State private var pickedBgItem: PhotosPickerItem? = nil

    @State private var showFriendsSheet = false
    @State private var showDevConsole = false
    @State private var showObsPreview = false
    @State private var showFaqSheet = false
    @State private var showLicenseSheet = false
    @State private var showWhatsNewSheet = false
    @State private var showDonateSheet = false

    @State private var preCodeInput = ""
    @State private var isRedeemingPre = false
    @State private var isCheckingUpdate = false
    @State private var customScId = ""
    @State private var googleCseKey = ""
    @State private var googleCseCx = ""
    @State private var customAccentPickerColor: Color = MeowsicTheme.defaultAccent
    @State private var expandAdvancedUi = false

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var primaryText: Color { MeowsicTheme.primaryTextColor(for: style) }
    private var secondaryText: Color { MeowsicTheme.secondaryTextColor(for: style) }
    private var cardSurface: Color { MeowsicTheme.surfaceColor(for: style) }

    private let obsStyles = ["SYNC", "SPATIAL_3D", "WARM_GLASS", "LIQUID_GLASS", "GLASS", "DARK", "COMPACT"]
    private let defaultRates: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private func matches(_ terms: String...) -> Bool {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if q.isEmpty { return true }
        return terms.contains {
            $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                GlobalBackdropView()

                List {
                    if matches("tài khoản", "hồ sơ", "avatar", "google", "cloud", "firebase", "bạn bè", "đồng bộ") {
                        profileAndCloudSection
                    }

                    if matches("pre", "premium", "mã kích hoạt", "dev", "console", "key") {
                        premiumAndDevSection
                    }

                    if matches("giao diện", "ui studio", "theme", "preset", "màu", "font", "ảnh nền", "nền", "lời bài hát", "cinema", "video", "hiệu ứng") {
                        uiStudioSection
                    }

                    if matches("âm thanh", "chất lượng", "tiết kiệm", "tự động phát", "tốc độ", "soundcloud", "google cse", "lời web") {
                        audioAndSourceSection
                    }

                    if matches("obs", "overlay", "stream", "browser source", "48920") {
                        obsSection
                    }

                    if matches("bộ nhớ", "cache", "400 mb", "offline", "lưu trữ") {
                        cacheAndStorageSection
                    }

                    if matches("cập nhật", "phiên bản", "v1.2.0", "có gì mới", "faq", "giấy phép", "ủng hộ", "qr", "thông tin") {
                        infoAndSupportSection
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .searchable(text: $searchQuery, prompt: "Tìm cài đặt, theme, PRE, OBS...")
            .navigationTitle("Tài khoản & Cài đặt")
            .onAppear {
                customScId = storage.settings.customSoundCloudClientId
                googleCseKey = storage.settings.googleCseApiKey
                googleCseCx = storage.settings.googleCseCx
                customAccentPickerColor = Color(hex: storage.settings.uiCustom.customAccentHex)
            }
            .onChange(of: pickedAvatarItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data),
                       let uri = container.encodeAvatarDataUri(img) {
                        storage.updateProfileAvatar(uri)
                        syncService.notifyLocalChange()
                        container.showToast("Đã cập nhật ảnh đại diện")
                    }
                    pickedAvatarItem = nil
                }
            }
            .onChange(of: pickedBgItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data),
                       let file = container.savePickedImageToCovers(img, prefix: "bg", maxPixel: 1400) {
                        storage.updateSettings { $0.uiCustom.customBackgroundFileName = file }
                        syncService.notifyLocalChange()
                        container.showToast("Đã áp dụng ảnh nền tùy chỉnh")
                    }
                    pickedBgItem = nil
                }
            }
            .onChange(of: syncService.authErrorMessage) { err in
                if let err, !err.isEmpty {
                    container.showToast(err)
                    syncService.authErrorMessage = nil
                }
            }
            .sheet(isPresented: $showFirebaseSheet) { FirebaseConfigSheet().presentationDetents([.large]) }
            .sheet(isPresented: $showFriendsSheet) { FriendsSheet().presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showDevConsole) { DevConsoleSheet().presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showObsPreview) { ObsPreviewSheet().presentationDetents([.medium]) }
            .sheet(isPresented: $showFaqSheet) { FaqSheet().presentationDetents([.large]) }
            .sheet(isPresented: $showLicenseSheet) { LicenseSheet().presentationDetents([.large]) }
            .sheet(isPresented: $showWhatsNewSheet) { WhatsNewSheet().presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showDonateSheet) { DonateQrSheet().presentationDetents([.medium, .large]) }
            .alert("Đổi tên hiển thị", isPresented: $showEditNameAlert) {
                TextField("Tên của bạn...", text: $editNameText)
                Button("Lưu") {
                    let clean = editNameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        storage.updateProfileDisplayName(clean)
                        syncService.notifyLocalChange()
                        container.showToast("Đã cập nhật tên hiển thị")
                    }
                }
                Button("Hủy", role: .cancel) {}
            }
            .alert("Xóa vĩnh viễn tài khoản?", isPresented: $showDeleteAlert) {
                Button("Xóa tài khoản", role: .destructive) {
                    Task {
                        let res = await syncService.deleteAccount()
                        switch res {
                        case .success:
                            container.showToast("Đã xóa tài khoản và dữ liệu đám mây")
                        case .failure(let err):
                            container.showToast(err.localizedDescription)
                        }
                    }
                }
                Button("Hủy", role: .cancel) {}
            } message: {
                Text("Thao tác này xóa toàn bộ playlist, yêu thích và lịch sử trên Firebase cũng như trên iPhone này.")
            }
        }
    }

    // MARK: - Section 1: Profile, Friends & Cloud

    private var profileAndCloudSection: some View {
        Section("Hồ sơ, Bạn bè & Đồng bộ Cloud") {
            HStack(spacing: 12) {
                PhotosPicker(selection: $pickedAvatarItem, matching: .images) {
                    ZStack(alignment: .bottomTrailing) {
                        ArtworkImage(urlString: storage.activeProfile.avatar, size: 56, cornerRadius: 28, respectShapePreference: false)
                        Image(systemName: "camera.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(player.dynamicAccentColor)
                            .background(Color.black.clipShape(Circle()))
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(storage.activeProfile.displayName)
                            .font(.headline)
                            .foregroundColor(primaryText)
                        Button {
                            editNameText = storage.activeProfile.displayName
                            showEditNameAlert = true
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption)
                                .foregroundColor(player.dynamicAccentColor)
                        }
                    }
                    Text(syncService.isSignedIn ? storage.activeProfile.email : "Chế độ Khách (lưu trên iPhone)")
                        .font(.caption)
                        .foregroundColor(secondaryText)
                    if syncService.isSignedIn && !syncService.syncState.message.isEmpty {
                        Text(syncService.syncState.message)
                            .font(.caption2)
                            .foregroundColor(player.dynamicAccentColor)
                    }
                }
            }
            .listRowBackground(cardSurface)

            Button {
                showFriendsSheet = true
            } label: {
                HStack {
                    Label("Bạn bè Meowsic", systemImage: "person.2.fill")
                        .foregroundColor(primaryText)
                    Spacer()
                    Text("\(storage.activeFriends.count) người")
                        .font(.caption)
                        .foregroundColor(secondaryText)
                }
            }
            .listRowBackground(cardSurface)

            if let friendCode = buildFriendShareText() {
                ShareLink(item: friendCode) {
                    Label("Chia sẻ hồ sơ bạn bè (meowsic://)", systemImage: "square.and.arrow.up")
                }
                .listRowBackground(cardSurface)
            }

            if syncService.isSignedIn {
                Button {
                    Task { await syncService.syncAll(reason: "Thủ công") }
                } label: {
                    Label("Đồng bộ ngay với Android & PC", systemImage: "arrow.triangle.2.circlepath")
                }
                .listRowBackground(cardSurface)

                Button(role: .destructive) {
                    syncService.signOut()
                    container.showToast("Đã đăng xuất, chuyển về Khách")
                } label: {
                    Label("Đăng xuất", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .listRowBackground(cardSurface)

                Button(role: .destructive) {
                    showDeleteAlert = true
                } label: {
                    Label("Xóa vĩnh viễn tài khoản", systemImage: "trash")
                }
                .listRowBackground(cardSurface)
            } else {
                Button {
                    syncService.signInWithGoogle()
                } label: {
                    HStack {
                        Label(
                            syncService.isSigningIn ? "Đang mở Google..." : "Đăng nhập với Google",
                            systemImage: "person.badge.key.fill"
                        )
                        .foregroundColor(player.dynamicAccentColor)
                        Spacer()
                        if syncService.isSigningIn { ProgressView() }
                    }
                }
                .disabled(syncService.isSigningIn)
                .listRowBackground(cardSurface)
            }

            Button {
                showFirebaseSheet = true
            } label: {
                HStack {
                    Label("Cấu hình Firebase JSON", systemImage: "gearshape.2")
                        .foregroundColor(primaryText)
                    Spacer()
                    Text(syncService.isFirebaseConfigured ? "Đã cấu hình" : "Chưa có")
                        .font(.caption)
                        .foregroundColor(syncService.isFirebaseConfigured ? player.dynamicAccentColor : .orange)
                }
            }
            .listRowBackground(cardSurface)
        }
    }

    // MARK: - Section 2: Meowsic PRE & Dev Console

    private var premiumAndDevSection: some View {
        Section("Meowsic PRE & Mở khóa tính năng") {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(storage.settings.premiumUnlocked ? "Meowsic PRE Đang Kích Hoạt" : "Meowsic Tiêu chuẩn")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(storage.settings.premiumUnlocked ? player.dynamicAccentColor : primaryText)
                    if storage.settings.premiumUnlocked {
                        let mask = storage.settings.premiumCodeMasked.isEmpty ? "PRE" : storage.settings.premiumCodeMasked
                        Text("Gói: \(storage.settings.premiumTier.isEmpty ? "LIFETIME" : storage.settings.premiumTier) · \(mask)")
                            .font(.caption)
                            .foregroundColor(secondaryText)
                    } else {
                        Text("Mở khóa LiquidGlass, Spatial 3D, Glassy Warm, High Quality & OBS Overlay")
                            .font(.caption)
                            .foregroundColor(secondaryText)
                    }
                }
                Spacer()
                Image(systemName: storage.settings.premiumUnlocked ? "crown.fill" : "lock.fill")
                    .foregroundColor(storage.settings.premiumUnlocked ? .yellow : secondaryText)
            }
            .listRowBackground(cardSurface)

            HStack(spacing: 8) {
                TextField("Nhập mã MEOW-PRE hoặc MEOWKEY...", text: $preCodeInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task {
                        isRedeemingPre = true
                        let res = await container.redeemPremiumCode(preCodeInput)
                        isRedeemingPre = false
                        switch res {
                        case .success(let msg):
                            preCodeInput = ""
                            container.showToast(msg)
                        case .failure(let err):
                            container.showToast(err.localizedDescription)
                        }
                    }
                } label: {
                    if isRedeemingPre {
                        ProgressView()
                    } else {
                        Text("Kích hoạt")
                            .fontWeight(.bold)
                    }
                }
                .disabled(preCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isRedeemingPre)
            }
            .listRowBackground(cardSurface)

            if storage.settings.devModeUnlocked {
                Button {
                    showDevConsole = true
                } label: {
                    Label(">_ Mở Dev Console", systemImage: "terminal.fill")
                        .foregroundColor(player.dynamicAccentColor)
                }
                .listRowBackground(cardSurface)
            }
        }
    }

    // MARK: - Section 3: UI Studio & Customization

    private var uiStudioSection: some View {
        Section("UI Studio & Giao diện") {
            Picker("Phong cách giao diện", selection: Binding(
                get: { storage.settings.uiThemeStyle },
                set: { newStyle in
                    if newStyle.isPremiumOnly && !storage.settings.premiumUnlocked {
                        container.showToast("\(newStyle.label) yêu cầu Meowsic PRE")
                        return
                    }
                    storage.updateSettings { $0.uiThemeStyle = newStyle }
                    player.refreshAccentForCurrentTrack()
                    syncService.notifyLocalChange()
                }
            )) {
                ForEach(UiThemeStyle.allCases) { st in
                    Text(st.isPremiumOnly && !storage.settings.premiumUnlocked ? "\(st.label) (PRE)" : st.label).tag(st)
                }
            }
            .listRowBackground(cardSurface)

            VStack(alignment: .leading, spacing: 8) {
                Text("Bộ Preset nhanh")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(secondaryText)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(UiStudioPreset.all) { preset in
                            Button {
                                if preset.premiumOnly && !storage.settings.premiumUnlocked {
                                    container.showToast("\(preset.label) yêu cầu Meowsic PRE")
                                    return
                                }
                                container.applyUiPreset(preset)
                                syncService.notifyLocalChange()
                            } label: {
                                Text(preset.premiumOnly && !storage.settings.premiumUnlocked ? "\(preset.label) (PRE)" : preset.label)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(player.dynamicAccentColor.opacity(0.16))
                                    .foregroundColor(primaryText)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listRowBackground(cardSurface)

            Toggle("Màu nhấn động theo ảnh bìa bài hát", isOn: Binding(
                get: { storage.settings.dynamicAccent && storage.settings.uiCustom.accentMode == "DYNAMIC" },
                set: { val in
                    storage.updateSettings {
                        $0.dynamicAccent = val
                        $0.uiCustom.accentMode = val ? "DYNAMIC" : "CUSTOM"
                    }
                    player.refreshAccentForCurrentTrack()
                    syncService.notifyLocalChange()
                }
            ))
            .listRowBackground(cardSurface)

            if !(storage.settings.dynamicAccent && storage.settings.uiCustom.accentMode == "DYNAMIC") {
                VStack(alignment: .leading, spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(AccentSwatch.presets) { sw in
                                let selected = storage.settings.uiCustom.customAccentHex.lowercased() == sw.hex.lowercased()
                                Button {
                                    customAccentPickerColor = Color(hex: sw.hex)
                                    storage.updateSettings {
                                        $0.dynamicAccent = false
                                        $0.uiCustom.accentMode = "CUSTOM"
                                        $0.uiCustom.customAccentHex = sw.hex
                                    }
                                    player.refreshAccentForCurrentTrack()
                                    syncService.notifyLocalChange()
                                } label: {
                                    Circle()
                                        .fill(Color(hex: sw.hex))
                                        .frame(width: 28, height: 28)
                                        .overlay(Circle().strokeBorder(Color.white, lineWidth: selected ? 2.5 : 0))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    ColorPicker("Màu nhấn tự chọn", selection: $customAccentPickerColor, supportsOpacity: false)
                        .onChange(of: customAccentPickerColor) { newColor in
                            let hex = colorToHex(newColor)
                            storage.updateSettings {
                                $0.dynamicAccent = false
                                $0.uiCustom.accentMode = "CUSTOM"
                                $0.uiCustom.customAccentHex = hex
                            }
                            player.refreshAccentForCurrentTrack()
                        }
                }
                .listRowBackground(cardSurface)
            }

            Picker("Kiểu chữ", selection: Binding(
                get: { storage.settings.uiCustom.fontChoice },
                set: { val in
                    if val.isPremiumOnly && !storage.settings.premiumUnlocked {
                        container.showToast("Font \(val.label) yêu cầu Meowsic PRE")
                        return
                    }
                    storage.updateSettings { $0.uiCustom.fontChoice = val }
                    syncService.notifyLocalChange()
                }
            )) {
                ForEach(AppFontChoice.allCases) { f in
                    Text(f.isPremiumOnly && !storage.settings.premiumUnlocked ? "\(f.label) (PRE)" : f.label).tag(f)
                }
            }
            .listRowBackground(cardSurface)

            HStack {
                PhotosPicker(selection: $pickedBgItem, matching: .images) {
                    Label("Chọn ảnh nền tùy chỉnh", systemImage: "photo.on.rectangle.angled")
                }
                Spacer()
                if storage.settings.uiCustom.customBackgroundFileName != nil {
                    Button("Gỡ ảnh", role: .destructive) {
                        storage.updateSettings { $0.uiCustom.customBackgroundFileName = nil }
                        container.showToast("Đã gỡ ảnh nền tùy chỉnh")
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            .listRowBackground(cardSurface)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Tỷ lệ Video Cinema")
                    Spacer()
                    Text("\(Int(storage.settings.cinemaVideoScale * 100))%")
                        .foregroundColor(secondaryText)
                        .monospacedDigit()
                }
                Slider(value: Binding(
                    get: { storage.settings.cinemaVideoScale },
                    set: { val in storage.updateSettings { $0.cinemaVideoScale = val } }
                ), in: 0.70...1.40, step: 0.05)
                .tint(player.dynamicAccentColor)
            }
            .listRowBackground(cardSurface)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Cỡ chữ Lời bài hát")
                    Spacer()
                    Text("\(Int(storage.settings.uiCustom.lyricFontSize)) pt")
                        .foregroundColor(secondaryText)
                }
                Slider(value: Binding(
                    get: { storage.settings.uiCustom.lyricFontSize },
                    set: { val in storage.updateSettings { $0.uiCustom.lyricFontSize = val } }
                ), in: 14...28, step: 1)
                .tint(player.dynamicAccentColor)

                HStack {
                    Text("Khoảng cách dòng")
                    Spacer()
                    Text("\(Int(storage.settings.uiCustom.lyricGap)) px")
                        .foregroundColor(secondaryText)
                }
                Slider(value: Binding(
                    get: { storage.settings.uiCustom.lyricGap },
                    set: { val in storage.updateSettings { $0.uiCustom.lyricGap = val } }
                ), in: 8...26, step: 1)
                .tint(player.dynamicAccentColor)
            }
            .listRowBackground(cardSurface)

            Picker("Căn lề Lời bài hát", selection: Binding(
                get: { storage.settings.uiCustom.lyricAlign },
                set: { val in storage.updateSettings { $0.uiCustom.lyricAlign = val } }
            )) {
                ForEach(LyricAlignmentStyle.allCases) { a in
                    Text(a.label).tag(a)
                }
            }
            .listRowBackground(cardSurface)

            Toggle("Phát sáng dòng lời đang hát", isOn: Binding(
                get: { storage.settings.uiCustom.lyricGlow },
                set: { val in storage.updateSettings { $0.uiCustom.lyricGlow = val } }
            ))
            .listRowBackground(cardSurface)

            Toggle("Giảm chuyển động (Reduce Motion)", isOn: Binding(
                get: { storage.settings.uiCustom.reduceMotion },
                set: { val in storage.updateSettings { $0.uiCustom.reduceMotion = val } }
            ))
            .listRowBackground(cardSurface)

            DisclosureGroup("Tùy chỉnh bố cục nâng cao", isExpanded: $expandAdvancedUi) {
                Picker("Độ thoáng danh sách", selection: Binding(
                    get: { storage.settings.uiCustom.density },
                    set: { val in storage.updateSettings { $0.uiCustom.density = val } }
                )) {
                    ForEach(ListDensityStyle.allCases) { d in
                        Text(d.label).tag(d)
                    }
                }

                Picker("Hình dáng ảnh bìa", selection: Binding(
                    get: { storage.settings.uiCustom.artworkShape },
                    set: { val in storage.updateSettings { $0.uiCustom.artworkShape = val } }
                )) {
                    ForEach(ArtworkShapeStyle.allCases) { sh in
                        Text(sh.label).tag(sh)
                    }
                }

                VStack(alignment: .leading) {
                    Text("Độ bo góc thẻ: \(Int(storage.settings.uiCustom.borderRadius)) pt")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { storage.settings.uiCustom.borderRadius },
                        set: { val in storage.updateSettings { $0.uiCustom.borderRadius = val } }
                    ), in: 8...28, step: 1)
                }

                Toggle("Hiện nền mờ Backdrop", isOn: Binding(
                    get: { storage.settings.uiCustom.backdropVisible },
                    set: { val in storage.updateSettings { $0.uiCustom.backdropVisible = val } }
                ))

                VStack(alignment: .leading) {
                    Text("Độ mờ nền (Blur): \(Int(storage.settings.uiCustom.backdropBlur))")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { storage.settings.uiCustom.backdropBlur },
                        set: { val in storage.updateSettings { $0.uiCustom.backdropBlur = val } }
                    ), in: 0...80, step: 2)
                }

                VStack(alignment: .leading) {
                    Text("Độ tối nền (Dim): \(Int(storage.settings.uiCustom.backdropDim))%")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { storage.settings.uiCustom.backdropDim },
                        set: { val in storage.updateSettings { $0.uiCustom.backdropDim = val } }
                    ), in: 20...95, step: 2)
                }
            }
            .listRowBackground(cardSurface)
        }
    }

    // MARK: - Section 4: Audio & Sources

    private var audioAndSourceSection: some View {
        Section("Âm thanh, Tự động phát & Nguồn") {
            Picker("Chất lượng phát", selection: Binding(
                get: { storage.settings.audioQuality },
                set: { newVal in
                    if newVal == .high && !storage.settings.premiumUnlocked {
                        container.showToast("Chất lượng cao yêu cầu Meowsic PRE (tự phát Chuẩn)")
                    }
                    storage.updateSettings { $0.audioQuality = newVal }
                    syncService.notifyLocalChange()
                }
            )) {
                ForEach(AudioQuality.allCases) { q in
                    Text(q == .high && !storage.settings.premiumUnlocked ? "\(q.title) (PRE)" : q.title).tag(q)
                }
            }
            .listRowBackground(cardSurface)

            Toggle("Tiết kiệm dữ liệu 4G/5G", isOn: Binding(
                get: { storage.settings.dataSaverEnabled },
                set: { val in
                    storage.updateSettings { $0.dataSaverEnabled = val }
                    syncService.notifyLocalChange()
                }
            ))
            .listRowBackground(cardSurface)

            Toggle("Tự động phát bài liên quan (Radio)", isOn: Binding(
                get: { storage.settings.autoPlayRelated },
                set: { val in
                    storage.updateSettings { $0.autoPlayRelated = val }
                    syncService.notifyLocalChange()
                }
            ))
            .listRowBackground(cardSurface)

            Picker("Tốc độ phát mặc định", selection: Binding(
                get: { storage.settings.playbackRate },
                set: { val in
                    player.setPlaybackRate(val)
                }
            )) {
                ForEach(defaultRates, id: \.self) { r in
                    Text(String(format: "%.2gx", r)).tag(r)
                }
            }
            .listRowBackground(cardSurface)

            VStack(alignment: .leading, spacing: 6) {
                Text("SoundCloud Client ID tùy chỉnh (để trống nếu tự động)")
                    .font(.caption)
                    .foregroundColor(secondaryText)
                HStack {
                    TextField("Tự động lấy từ SoundCloud", text: $customScId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Lưu") {
                        storage.updateSettings { $0.customSoundCloudClientId = customScId.trimmingCharacters(in: .whitespacesAndNewlines) }
                        container.showToast("Đã lưu SoundCloud Client ID")
                    }
                }
            }
            .listRowBackground(cardSurface)

            VStack(alignment: .leading, spacing: 6) {
                Text("Google CSE (tùy chọn cho tìm lời nâng cao)")
                    .font(.caption)
                    .foregroundColor(secondaryText)
                TextField("Google CSE API Key...", text: $googleCseKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    TextField("Search Engine CX ID...", text: $googleCseCx)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Lưu") {
                        storage.updateSettings {
                            $0.googleCseApiKey = googleCseKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            $0.googleCseCx = googleCseCx.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        container.showToast("Đã lưu khóa Google CSE")
                    }
                }
            }
            .listRowBackground(cardSurface)
        }
    }

    // MARK: - Section 5: OBS LAN Overlay (PRE)

    private var obsSection: some View {
        Section("OBS & Streamer Overlay (PRE · Port 48920)") {
            Toggle("Bật máy chủ OBS Overlay qua Wi-Fi", isOn: Binding(
                get: { storage.settings.obsEnabled },
                set: { val in
                    if val && !storage.settings.premiumUnlocked {
                        container.showToast("OBS Overlay yêu cầu Meowsic PRE")
                        return
                    }
                    storage.updateSettings { $0.obsEnabled = val }
                    container.syncObsServer()
                }
            ))
            .listRowBackground(cardSurface)

            if storage.settings.obsEnabled && storage.settings.premiumUnlocked {
                VStack(alignment: .leading, spacing: 6) {
                    Text(obsServer.isRunning ? "Đang phát Browser Source tại:" : "Đang khởi động cổng 48920...")
                        .font(.caption)
                        .foregroundColor(secondaryText)
                    HStack {
                        Text(obsServer.overlayUrl)
                            .font(.caption.monospaced())
                            .foregroundColor(player.dynamicAccentColor)
                            .lineLimit(1)
                        Spacer()
                        Button("Chép") {
                            UIPasteboard.general.string = obsServer.overlayUrl
                            container.showToast("Đã sao chép URL OBS")
                        }
                        .font(.caption.weight(.bold))
                    }
                }
                .listRowBackground(cardSurface)

                Button {
                    showObsPreview = true
                } label: {
                    Label("Xem trước Widget OBS", systemImage: "tv")
                }
                .listRowBackground(cardSurface)
            }

            Picker("Kiểu Widget OBS", selection: Binding(
                get: { storage.settings.obsStyle },
                set: { val in
                    storage.updateSettings { $0.obsStyle = val }
                    container.syncObsServer()
                }
            )) {
                ForEach(obsStyles, id: \.self) { st in
                    Text(st).tag(st)
                }
            }
            .listRowBackground(cardSurface)

            Toggle("Ẩn Widget OBS khi tạm dừng", isOn: Binding(
                get: { storage.settings.obsHideWhenPaused },
                set: { val in storage.updateSettings { $0.obsHideWhenPaused = val } }
            ))
            .listRowBackground(cardSurface)

            Toggle("Hiện thời gian còn lại trên OBS", isOn: Binding(
                get: { storage.settings.obsShowRemainingTime },
                set: { val in storage.updateSettings { $0.obsShowRemainingTime = val } }
            ))
            .listRowBackground(cardSurface)
        }
    }

    // MARK: - Section 6: 400 MB LRU Cache & Offline Storage

    private var cacheAndStorageSection: some View {
        let maxCacheBytes: Double = 400 * 1024 * 1024
        let usedRatio = min(1.0, max(0.0, Double(mediaCache.totalCachedBytes) / maxCacheBytes))

        return Section("Bộ nhớ đệm 400 MB & Lưu trữ") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Cache nhạc tự động (LRU)")
                        .foregroundColor(primaryText)
                    Spacer()
                    Text("\(TimeFormatters.formatBytes(mediaCache.totalCachedBytes)) / 400 MB")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(secondaryText)
                }
                ProgressView(value: usedRatio)
                    .tint(player.dynamicAccentColor)
            }
            .listRowBackground(cardSurface)

            Button {
                mediaCache.clearAll()
                container.showToast("Đã dọn bộ nhớ đệm nhạc")
            } label: {
                Label("Dọn bộ nhớ đệm nhạc (400 MB)", systemImage: "trash.slash")
            }
            .listRowBackground(cardSurface)

            Button {
                storage.clearCachesOnly()
                container.showToast("Đã xóa bộ nhớ đệm lời bài hát")
            } label: {
                Label("Xóa cache lời bài hát", systemImage: "broom")
            }
            .listRowBackground(cardSurface)

            HStack {
                Text("Nhạc Offline đã lưu")
                    .foregroundColor(primaryText)
                Spacer()
                Text("\(storage.completedOfflineDownloads.count) bài (\(TimeFormatters.formatBytes(offlineManager.totalOfflineBytes)))")
                    .font(.caption)
                    .foregroundColor(secondaryText)
            }
            .listRowBackground(cardSurface)
        }
    }

    // MARK: - Section 7: Updates & App Info

    private var infoAndSupportSection: some View {
        Section("Cập nhật & Thông tin ứng dụng") {
            HStack {
                Text("Phiên bản Meowsic iOS")
                    .foregroundColor(primaryText)
                Spacer()
                Text("1.2.0 (Build 2 · SwiftUI)")
                    .font(.caption)
                    .foregroundColor(secondaryText)
            }
            .listRowBackground(cardSurface)

            Button {
                showWhatsNewSheet = true
            } label: {
                Label("Có gì mới ở v1.2.0", systemImage: "sparkles.rectangle.stack")
            }
            .listRowBackground(cardSurface)

            Button {
                Task { await checkGitHubReleaseUpdate() }
            } label: {
                HStack {
                    Label(isCheckingUpdate ? "Đang kiểm tra..." : "Kiểm tra cập nhật (.ipa)", systemImage: "arrow.down.app")
                    Spacer()
                    if isCheckingUpdate { ProgressView() }
                }
            }
            .disabled(isCheckingUpdate)
            .listRowBackground(cardSurface)

            Button {
                showFaqSheet = true
            } label: {
                Label("Câu hỏi thường gặp (FAQ)", systemImage: "questionmark.circle")
            }
            .listRowBackground(cardSurface)

            Button {
                showLicenseSheet = true
            } label: {
                Label("Giấy phép & Credits", systemImage: "doc.text")
            }
            .listRowBackground(cardSurface)

            Button {
                showDonateSheet = true
            } label: {
                Label("Ủng hộ tác giả (Mã QR)", systemImage: "qrcode")
                    .foregroundColor(player.dynamicAccentColor)
            }
            .listRowBackground(cardSurface)
        }
    }

    // MARK: - Helpers

    private func buildFriendShareText() -> String? {
        let pls = storage.activePlaylists.map { pl in
            (name: pl.name, tracks: storage.tracks(inPlaylist: pl.id))
        }
        guard let code = MeowsicShareCodec.encodeFriendProfile(profile: storage.activeProfile, playlists: pls) else {
            return nil
        }
        return "Kết bạn Meowsic với \(storage.activeProfile.displayName):\n\(code)"
    }

    private func colorToHex(_ color: Color) -> String {
        let ui = UIColor(color)
        var r: CGFloat = 0.2
        var g: CGFloat = 0.78
        var b: CGFloat = 0.48
        var a: CGFloat = 1.0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }

    private func checkGitHubReleaseUpdate() async {
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }
        container.showToast("Bạn đang dùng bản Meowsic iOS v1.2.0 mới nhất")
    }
}

private struct FirebaseConfigSheet: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var syncService: FirebaseSyncService
    @Environment(\.dismiss) private var dismiss

    @State private var jsonText = ""
    @State private var showJsonPicker = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Dán nội dung file `firebase-web-config.json` (bản PC) hoặc `google-services.json` (bản Android) để đồng bộ cùng một dự án Firebase.")
                    .font(.caption)
                    .foregroundColor(MeowsicTheme.textSecondary)

                HStack(spacing: 10) {
                    Button {
                        showJsonPicker = true
                    } label: {
                        Label("Chọn file .json", systemImage: "doc.badge.plus")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(MeowsicTheme.surfaceHigh)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Button {
                        if let clip = UIPasteboard.general.string {
                            jsonText = clip
                        }
                    } label: {
                        Label("Dán Clipboard", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(MeowsicTheme.surfaceHigh)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                TextEditor(text: $jsonText)
                    .font(.caption.monospaced())
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(MeowsicTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(MeowsicTheme.outline, lineWidth: 0.8)
                    )

                Button {
                    let res = syncService.saveConfigFromJSON(jsonText)
                    switch res {
                    case .success:
                        container.showToast("Đã lưu cấu hình Firebase")
                        dismiss()
                    case .failure(let err):
                        container.showToast(err.localizedDescription)
                    }
                } label: {
                    Text("Lưu cấu hình")
                        .fontWeight(.bold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(container.player.dynamicAccentColor)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
            .background(MeowsicTheme.bg.ignoresSafeArea())
            .navigationTitle("Cấu hình Firebase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showJsonPicker,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url), let str = String(data: data, encoding: .utf8) {
                        jsonText = str
                    }
                }
            }
        }
    }
}
