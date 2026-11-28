import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum LibrarySegment: String, CaseIterable, Identifiable {
    case favorites = "Yêu thích"
    case playlists = "Playlist"
    case offline = "Offline"
    case local = "Trong máy"
    case history = "Lịch sử"

    var id: String { rawValue }
}

struct LibraryView: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var offlineManager: OfflineDownloadManager

    @State private var segment: LibrarySegment = .favorites
    @State private var showCreatePlaylistAlert = false
    @State private var newPlaylistName = ""
    @State private var showFileImporter = false
    @State private var showClearHistoryConfirm = false

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var fontDesign: Font.Design { storage.settings.uiCustom.fontChoice.design }
    private var primaryText: Color { MeowsicTheme.primaryTextColor(for: style) }
    private var secondaryText: Color { MeowsicTheme.secondaryTextColor(for: style) }
    private var cardSurface: Color { MeowsicTheme.surfaceColor(for: style) }

    var body: some View {
        NavigationStack {
            ZStack {
                GlobalBackdropView()

                VStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(LibrarySegment.allCases) { seg in
                                let selected = seg == segment
                                Button {
                                    segment = seg
                                } label: {
                                    Text(seg.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(selected ? player.dynamicAccentColor : cardSurface)
                                        .foregroundColor(selected ? .black : primaryText)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            switch segment {
                            case .favorites:
                                favoritesSection
                            case .playlists:
                                playlistsSection
                            case .offline:
                                offlineSection
                            case .local:
                                localSection
                            case .history:
                                historySection
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, player.currentTrack != nil ? 132 : 80)
                    }
                }
            }
            .navigationTitle("Thư viện")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            container.isPasteLinkPresented = true
                        } label: {
                            Image(systemName: "link.badge.plus")
                        }
                        if segment == .playlists {
                            Button {
                                newPlaylistName = ""
                                showCreatePlaylistAlert = true
                            } label: {
                                Image(systemName: "plus")
                            }
                        }
                    }
                }
            }
            .alert("Tạo Playlist mới", isPresented: $showCreatePlaylistAlert) {
                TextField("Tên playlist...", text: $newPlaylistName)
                Button("Tạo") {
                    let clean = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        container.createPlaylist(name: clean)
                    }
                }
                Button("Hủy", role: .cancel) {}
            }
            .confirmationDialog("Xóa toàn bộ lịch sử nghe?", isPresented: $showClearHistoryConfirm, titleVisibility: .visible) {
                Button("Xóa lịch sử", role: .destructive) {
                    storage.clearHistory()
                    container.rebuildTasteProfile()
                    container.showToast("Đã xóa lịch sử nghe")
                }
                Button("Hủy", role: .cancel) {}
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.audio],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    Task { await container.importLocalFiles(urls: urls) }
                }
            }
        }
    }

    @ViewBuilder
    private var favoritesSection: some View {
        let tracks = storage.activeLikedTracks
        if tracks.isEmpty {
            emptyState(icon: "heart", title: "Chưa có bài hát yêu thích", subtitle: "Bấm biểu tượng trái tim khi nghe nhạc để lưu vào đây.")
        } else {
            HStack(spacing: 8) {
                Text("\(tracks.count) bài hát")
                    .font(.caption)
                    .foregroundColor(secondaryText)
                Spacer()
                Button {
                    let shuffled = tracks.shuffled()
                    if let first = shuffled.first {
                        player.playTrack(first, inQueue: shuffled)
                    }
                } label: {
                    Label("Trộn phát", systemImage: "shuffle")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(cardSurface)
                        .foregroundColor(primaryText)
                        .clipShape(Capsule())
                }
                Button {
                    if let first = tracks.first { player.playTrack(first, inQueue: tracks) }
                } label: {
                    Label("Phát tất cả", systemImage: "play.fill")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(player.dynamicAccentColor)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                }
            }
            .padding(.bottom, 4)

            ForEach(tracks) { track in
                TrackRowView(track: track) {
                    player.playTrack(track, inQueue: tracks)
                }
            }
        }
    }

    @ViewBuilder
    private var playlistsSection: some View {
        let pls = storage.activePlaylists
        Button {
            newPlaylistName = ""
            showCreatePlaylistAlert = true
        } label: {
            Label("Tạo Playlist mới", systemImage: "plus.circle.fill")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(cardSurface)
                .foregroundColor(player.dynamicAccentColor)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        if pls.isEmpty {
            emptyState(icon: "music.note.list", title: "Chưa có Playlist nào", subtitle: "Tạo playlist mới hoặc dán mã meowsic://playlist từ bạn bè.")
        } else {
            ForEach(pls) { pl in
                let tracks = storage.tracks(inPlaylist: pl.id)
                NavigationLink {
                    PlaylistDetailView(playlist: pl)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkImage(
                            urlString: tracks.first?.thumbnailUrl ?? "",
                            trackId: tracks.first?.id,
                            localCoverFileName: pl.coverFileName,
                            size: 54,
                            cornerRadius: 10
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pl.name)
                                .font(.system(.subheadline, design: fontDesign).weight(.semibold))
                                .foregroundColor(primaryText)
                            Text("\(tracks.count) bài hát")
                                .font(.caption)
                                .foregroundColor(secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(secondaryText)
                    }
                    .padding(10)
                    .background(cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var offlineSection: some View {
        let records = storage.allOfflineDownloads
        let completedTracks = storage.completedOfflineDownloads.compactMap { storage.track(for: $0.trackId) }
        let hasResumable = records.contains { $0.status == .paused || $0.status == .failed }

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dung lượng đã lưu")
                        .font(.caption)
                        .foregroundColor(secondaryText)
                    Text("\(completedTracks.count) bài hoàn tất · \(TimeFormatters.formatBytes(offlineManager.totalOfflineBytes))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(primaryText)
                }
                Spacer()
                if !records.isEmpty {
                    Button(role: .destructive) {
                        offlineManager.clearAllDownloads()
                        container.showToast("Đã xóa toàn bộ nhạc offline")
                    } label: {
                        Text("Xóa hết")
                            .font(.caption.weight(.semibold))
                    }
                }
            }

            if !completedTracks.isEmpty || hasResumable {
                HStack(spacing: 8) {
                    if let first = completedTracks.first {
                        Button {
                            player.playTrack(first, inQueue: completedTracks)
                        } label: {
                            Label("Phát nhạc offline", systemImage: "play.fill")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(player.dynamicAccentColor)
                                .foregroundColor(.black)
                                .clipShape(Capsule())
                        }
                    }

                    if hasResumable {
                        Button {
                            offlineManager.resumeAllPaused()
                            container.showToast("Đang tiếp tục tải tất cả...")
                        } label: {
                            Label("Tiếp tục tất cả", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(MeowsicTheme.surfaceHigh)
                                .foregroundColor(primaryText)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

        if records.isEmpty {
            emptyState(icon: "arrow.down.circle", title: "Chưa có bài nhạc Offline", subtitle: "Chọn ⋯ -> Tải nghe Offline hoặc tải nguyên Playlist để nghe không cần mạng.")
        } else {
            let nonCompleted = records.filter { $0.status != .completed }
            if !nonCompleted.isEmpty {
                ForEach(nonCompleted) { rec in
                    if let track = storage.track(for: rec.trackId) {
                        let liveProgress = offlineManager.activeProgress[rec.trackId] ?? Double(rec.progressPercent) / 100.0
                        HStack(spacing: 10) {
                            ArtworkImage(urlString: track.thumbnailUrl, trackId: track.id, size: 46, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(primaryText)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(statusLabel(for: rec, progress: liveProgress))
                                        .font(.caption2)
                                        .foregroundColor(rec.status == .failed ? .red : secondaryText)
                                }
                                if rec.status == .downloading || rec.status == .queued || rec.status == .paused {
                                    ProgressView(value: max(0.02, min(1.0, liveProgress)))
                                        .tint(rec.status == .paused ? .orange : player.dynamicAccentColor)
                                }
                            }
                            Spacer()
                            if rec.status == .downloading || rec.status == .queued {
                                Button {
                                    offlineManager.pauseDownload(trackId: rec.trackId)
                                } label: {
                                    Image(systemName: "pause.circle.fill")
                                        .font(.title3)
                                        .foregroundColor(.orange)
                                }
                            } else {
                                Button {
                                    offlineManager.resumeDownload(trackId: rec.trackId)
                                } label: {
                                    Image(systemName: "arrow.clockwise.circle.fill")
                                        .font(.title3)
                                        .foregroundColor(player.dynamicAccentColor)
                                }
                            }
                            Button(role: .destructive) {
                                offlineManager.removeDownload(trackId: rec.trackId)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.subheadline)
                                    .foregroundColor(secondaryText)
                            }
                        }
                        .padding(10)
                        .background(cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }

            ForEach(completedTracks) { track in
                TrackRowView(track: track) {
                    player.playTrack(track, inQueue: completedTracks)
                }
            }
        }
    }

    private func statusLabel(for rec: OfflineDownloadRecord, progress: Double) -> String {
        switch rec.status {
        case .queued: return "Đang chờ..."
        case .downloading: return "Đang tải \(Int(progress * 100))%"
        case .paused: return "Đã tạm dừng (\(Int(progress * 100))%)"
        case .failed: return rec.errorMessage ?? "Tải thất bại"
        case .completed: return "Hoàn tất"
        }
    }

    @ViewBuilder
    private var localSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    showFileImporter = true
                } label: {
                    Label("Nhập từ Tệp (Files)", systemImage: "folder.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(player.dynamicAccentColor)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    Task {
                        await container.refreshLocalTracks()
                        container.showToast("Đã quét \(storage.localTracks.count) file nhạc")
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .padding(12)
                        .background(cardSurface)
                        .foregroundColor(primaryText)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            Text("Mẹo: Bạn cũng có thể mở ứng dụng Tệp (Files) -> Trên iPhone của tôi -> Meowsic rồi chép thẳng file MP3/M4A/FLAC/WAV vào.")
                .font(.caption)
                .foregroundColor(secondaryText)
                .padding(10)
                .background(cardSurface)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        let locals = storage.localTracks
        if locals.isEmpty {
            emptyState(icon: "internaldrive", title: "Chưa có nhạc trong máy", subtitle: "Nhấn nút phía trên để chọn file âm thanh từ iPhone hoặc iCloud Drive.")
        } else {
            ForEach(locals) { track in
                TrackRowView(track: track) {
                    player.playTrack(track, inQueue: locals)
                }
            }
        }
    }

    @ViewBuilder
    private var historySection: some View {
        let hist = storage.activeHistoryTracks
        if hist.isEmpty {
            emptyState(icon: "clock.arrow.circlepath", title: "Chưa có lịch sử nghe", subtitle: "Các bài hát bạn mở sẽ tự động xuất hiện tại đây.")
        } else {
            HStack {
                Text("\(hist.count) bài gần đây")
                    .font(.caption)
                    .foregroundColor(secondaryText)
                Spacer()
                Button(role: .destructive) {
                    showClearHistoryConfirm = true
                } label: {
                    Label("Xóa hết", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                Button {
                    if let first = hist.first {
                        player.playTrack(first, inQueue: hist)
                    }
                } label: {
                    Label("Phát tất cả", systemImage: "play.fill")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(player.dynamicAccentColor)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                }
            }
            .padding(.bottom, 4)

            ForEach(hist) { track in
                TrackRowView(track: track) {
                    player.playTrack(track, inQueue: hist)
                }
            }
        }
    }

    private func emptyState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundColor(secondaryText.opacity(0.65))
            Text(title)
                .font(.headline)
                .foregroundColor(primaryText)
            Text(subtitle)
                .font(.caption)
                .foregroundColor(secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .padding(.horizontal, 24)
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var offlineManager: OfflineDownloadManager
    @EnvironmentObject var syncService: FirebaseSyncService
    @Environment(\.dismiss) private var dismiss

    let playlist: PlaylistRecord
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var pickedCoverItem: PhotosPickerItem? = nil

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var primaryText: Color { MeowsicTheme.primaryTextColor(for: style) }
    private var secondaryText: Color { MeowsicTheme.secondaryTextColor(for: style) }
    private var cardSurface: Color { MeowsicTheme.surfaceColor(for: style) }

    private var livePlaylist: PlaylistRecord {
        storage.activePlaylists.first(where: { $0.id == playlist.id }) ?? playlist
    }

    private var entries: [PlaylistTrackRecord] { storage.entries(inPlaylist: playlist.id) }
    private var tracks: [Track] { entries.compactMap { storage.track(for: $0.trackId) } }
    private var downloadableTracks: [Track] { tracks.filter { $0.source != .local } }
    private var downloadedCount: Int {
        downloadableTracks.filter { offlineManager.localAudioURL(for: $0.id) != nil }.count
    }

    var body: some View {
        ZStack {
            GlobalBackdropView()

            List {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 14) {
                            PhotosPicker(selection: $pickedCoverItem, matching: .images) {
                                ZStack(alignment: .bottomTrailing) {
                                    ArtworkImage(
                                        urlString: tracks.first?.thumbnailUrl ?? "",
                                        trackId: tracks.first?.id,
                                        localCoverFileName: livePlaylist.coverFileName,
                                        size: 80,
                                        cornerRadius: 14
                                    )
                                    Image(systemName: "photo.badge.plus")
                                        .font(.caption2.bold())
                                        .padding(5)
                                        .background(Color.black.opacity(0.75))
                                        .foregroundColor(.white)
                                        .clipShape(Circle())
                                        .padding(4)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(livePlaylist.name)
                                    .font(.title3.bold())
                                    .foregroundColor(primaryText)
                                Text("\(tracks.count) bài hát" + (downloadedCount > 0 ? " · \(downloadedCount) đã tải" : ""))
                                    .font(.caption)
                                    .foregroundColor(secondaryText)
                            }
                            Spacer()
                        }

                        if !tracks.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    Button {
                                        if let first = tracks.first {
                                            player.playTrack(first, inQueue: tracks)
                                        }
                                    } label: {
                                        Label("Phát tất cả", systemImage: "play.fill")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(player.dynamicAccentColor)
                                            .foregroundColor(.black)
                                            .clipShape(Capsule())
                                    }

                                    Button {
                                        let shuffled = tracks.shuffled()
                                        if let first = shuffled.first {
                                            player.playTrack(first, inQueue: shuffled)
                                        }
                                    } label: {
                                        Label("Trộn bài", systemImage: "shuffle")
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(cardSurface)
                                            .foregroundColor(primaryText)
                                            .clipShape(Capsule())
                                    }

                                    if !downloadableTracks.isEmpty {
                                        Button {
                                            offlineManager.downloadPlaylist(tracks: downloadableTracks)
                                            container.showToast("Đang tải \(downloadableTracks.count) bài trong playlist...")
                                        } label: {
                                            Label("Tải offline (\(downloadableTracks.count))", systemImage: "arrow.down.circle")
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .background(cardSurface)
                                                .foregroundColor(primaryText)
                                                .clipShape(Capsule())
                                        }

                                        if downloadedCount > 0 {
                                            Button(role: .destructive) {
                                                offlineManager.deletePlaylistDownloads(tracks: downloadableTracks)
                                                container.showToast("Đã xóa bản tải của playlist")
                                            } label: {
                                                Label("Xóa offline", systemImage: "trash")
                                                    .font(.caption.weight(.semibold))
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 8)
                                                    .background(cardSurface)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    ForEach(entries) { entry in
                        if let track = storage.track(for: entry.trackId) {
                            TrackRowView(track: track) {
                                player.playTrack(track, inQueue: tracks)
                            }
                            .listRowBackground(cardSurface)
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            container.removePlaylistEntry(entryId: entries[idx].id)
                        }
                    }
                    .onMove { from, to in
                        container.movePlaylistTrack(playlistId: playlist.id, fromOffsets: from, toOffset: to)
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(livePlaylist.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pickedCoverItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data),
                   let savedName = container.savePickedImageToCovers(img, prefix: "pl_\(playlist.id)", maxPixel: 720) {
                    storage.setPlaylistCover(playlistId: playlist.id, fileName: savedName)
                    syncService.notifyLocalChange()
                    container.showToast("Đã cập nhật ảnh bìa Playlist")
                }
                pickedCoverItem = nil
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                ShareLink(item: MeowsicShareCodec.buildPlaylistShareText(name: livePlaylist.name, tracks: tracks)) {
                    Image(systemName: "square.and.arrow.up")
                }
                Menu {
                    Button {
                        renameText = livePlaylist.name
                        showRenameAlert = true
                    } label: {
                        Label("Đổi tên playlist", systemImage: "pencil")
                    }
                    if livePlaylist.coverFileName != nil {
                        Button {
                            storage.setPlaylistCover(playlistId: playlist.id, fileName: nil)
                            container.showToast("Đã gỡ ảnh bìa tùy chỉnh")
                        } label: {
                            Label("Gỡ ảnh bìa tùy chỉnh", systemImage: "photo")
                        }
                    }
                    Button(role: .destructive) {
                        container.deletePlaylist(id: playlist.id)
                        dismiss()
                    } label: {
                        Label("Xóa playlist", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("Đổi tên Playlist", isPresented: $showRenameAlert) {
            TextField("Tên mới...", text: $renameText)
            Button("Lưu") {
                container.renamePlaylist(id: playlist.id, name: renameText)
            }
            Button("Hủy", role: .cancel) {}
        }
    }
}
