import SwiftUI

struct RootTabView: View {
    @ObservedObject var container: AppContainer
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var syncService: FirebaseSyncService

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }

    var body: some View {
        ZStack(alignment: .bottom) {
            GlobalBackdropView()

            TabView(selection: $container.selectedTab) {
                HomeView()
                    .tabItem {
                        Label("Trang chủ", systemImage: "house.fill")
                    }
                    .tag(0)

                SearchView()
                    .tabItem {
                        Label("Tìm kiếm", systemImage: "magnifyingglass")
                    }
                    .tag(1)

                LibraryView()
                    .tabItem {
                        Label("Thư viện", systemImage: "music.note.list")
                    }
                    .tag(2)

                AccountSettingsView()
                    .tabItem {
                        Label("Tài khoản", systemImage: "person.crop.circle")
                    }
                    .tag(3)
            }
            .background(Color.clear)

            if let current = player.currentTrack {
                MiniPlayerBar(track: current)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 56)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let toast = container.toastMessage {
                Text(toast)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(MeowsicTheme.primaryTextColor(for: style))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    .padding(.bottom, player.currentTrack != nil ? 128 : 66)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }

            if container.showSplash {
                StartupSplashView()
                    .transition(.opacity)
                    .zIndex(50)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: player.currentTrack != nil)
        .animation(.easeInOut(duration: 0.2), value: container.toastMessage)
        .animation(.easeOut(duration: 0.35), value: container.showSplash)
        .sheet(isPresented: $container.isNowPlayingPresented) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $container.isPasteLinkPresented) {
            PasteLinkSheet()
                .presentationDetents([.medium])
        }
        .sheet(item: $container.playlistPickerTrack) { track in
            PlaylistPickerSheet(track: track)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $container.activeRadioPreview) { mix in
            RadioPreviewSheet(mix: mix)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("Gộp dữ liệu Khách?", isPresented: Binding(
            get: { syncService.pendingGuestMergeUid != nil },
            set: { if !$0 { syncService.resolveGuestMerge(agree: false) } }
        )) {
            Button("Gộp vào tài khoản") {
                syncService.resolveGuestMerge(agree: true)
            }
            Button("Bỏ qua", role: .cancel) {
                syncService.resolveGuestMerge(agree: false)
            }
        } message: {
            Text("Bạn có muốn gộp playlist, bài hát yêu thích và lịch sử đã lưu khi dùng chế độ Khách vào tài khoản Google này không?")
        }
        .alert("Nhập Playlist chia sẻ?", isPresented: Binding(
            get: { container.pendingImportPlaylist != nil },
            set: { if !$0 { container.pendingImportPlaylist = nil } }
        )) {
            Button("Lưu Playlist") {
                if let pl = container.pendingImportPlaylist {
                    container.importSharedPlaylist(pl)
                }
            }
            Button("Phát ngay") {
                if let pl = container.pendingImportPlaylist, let first = pl.tracks.first {
                    player.playTrack(first, inQueue: pl.tracks)
                    container.pendingImportPlaylist = nil
                    container.isNowPlayingPresented = true
                }
            }
            Button("Hủy", role: .cancel) {
                container.pendingImportPlaylist = nil
            }
        } message: {
            if let pl = container.pendingImportPlaylist {
                Text("Playlist \"\(pl.name)\" gồm \(pl.tracks.count) bài hát.")
            }
        }
        .alert("Hồ sơ bạn bè Meowsic", isPresented: Binding(
            get: { container.pendingFriendPayload != nil },
            set: { if !$0 { container.pendingFriendPayload = nil } }
        )) {
            Button("Lưu toàn bộ Playlist") {
                if let fr = container.pendingFriendPayload {
                    for pl in fr.playlists {
                        let created = storage.createPlaylist(name: "\(pl.name) (\(fr.displayName))")
                        for t in pl.tracks { storage.addTrack(t, toPlaylist: created.id) }
                    }
                    storage.addOrUpdateFriend(fr)
                    syncService.notifyLocalChange()
                    container.pendingFriendPayload = nil
                    container.showToast("Đã thêm \(fr.displayName) & lưu \(fr.playlists.count) playlist")
                }
            }
            Button("Đóng", role: .cancel) {
                container.pendingFriendPayload = nil
            }
        } message: {
            if let fr = container.pendingFriendPayload {
                Text("\(fr.displayName) chia sẻ \(fr.playlists.count) playlist.")
            }
        }
        .onChange(of: player.errorMessage) { msg in
            if let msg, !msg.isEmpty {
                container.showToast(msg)
                player.errorMessage = nil
            }
        }
    }
}

private struct MiniPlayerBar: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController

    let track: Track

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var fontDesign: Font.Design { storage.settings.uiCustom.fontChoice.design }

    private var progress: Double {
        guard player.durationMs > 0 else { return 0 }
        return min(1.0, max(0.0, Double(player.positionMs) / Double(player.durationMs)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ArtworkImage(urlString: track.thumbnailUrl, trackId: track.id, size: 42, cornerRadius: 8)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(.subheadline, design: fontDesign).weight(.semibold))
                        .foregroundColor(MeowsicTheme.primaryTextColor(for: style))
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundColor(MeowsicTheme.secondaryTextColor(for: style))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    container.toggleLike(track)
                } label: {
                    Image(systemName: storage.isLiked(track.id) ? "heart.fill" : "heart")
                        .font(.system(size: 17))
                        .foregroundColor(storage.isLiked(track.id) ? player.dynamicAccentColor : MeowsicTheme.secondaryTextColor(for: style))
                        .frame(width: 34, height: 34)
                }

                Button {
                    player.togglePlayPause()
                } label: {
                    if player.isBuffering {
                        ProgressView()
                            .tint(MeowsicTheme.primaryTextColor(for: style))
                            .frame(width: 36, height: 36)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(MeowsicTheme.primaryTextColor(for: style))
                            .frame(width: 36, height: 36)
                    }
                }

                Button {
                    player.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(MeowsicTheme.primaryTextColor(for: style))
                        .frame(width: 34, height: 34)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.08))
                    Rectangle()
                        .fill(player.dynamicAccentColor)
                        .frame(width: geo.size.width * progress)
                }
            }
            .frame(height: 2)
        }
        .background(.ultraThinMaterial)
        .background(MeowsicTheme.surfaceColor(for: style).opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: storage.settings.uiCustom.borderRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: storage.settings.uiCustom.borderRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(style == .warmGlass ? 0.45 : 0.12), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(style == .warmGlass ? 0.14 : 0.45), radius: 14, y: 6)
        .onTapGesture {
            container.isNowPlayingPresented = true
        }
    }
}
