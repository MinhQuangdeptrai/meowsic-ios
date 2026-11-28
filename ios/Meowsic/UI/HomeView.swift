import SwiftUI

struct HomeView: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var syncService: FirebaseSyncService

    @State private var showSleepSheet = false
    @State private var isOnline = NetworkMonitor.shared.isOnline

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var fontDesign: Font.Design { storage.settings.uiCustom.fontChoice.design }
    private var primaryText: Color { MeowsicTheme.primaryTextColor(for: style) }
    private var secondaryText: Color { MeowsicTheme.secondaryTextColor(for: style) }
    private var cardSurface: Color { MeowsicTheme.surfaceColor(for: style) }
    private var cardRadius: CGFloat { max(10, storage.settings.uiCustom.borderRadius * 0.72) }

    private var quickAccessTracks: [Track] {
        var seen = Set<String>()
        var combined: [Track] = []
        for t in (storage.activeHistoryTracks + storage.activeLikedTracks + container.discoverTracks) {
            if seen.insert(t.id).inserted {
                combined.append(t)
                if combined.count >= 5 { break }
            }
        }
        return combined
    }

    private var listenAgainTracks: [Track] {
        Array(storage.activeHistoryTracks.prefix(12))
    }

    private var offlineTracks: [Track] {
        storage.completedOfflineDownloads.compactMap { storage.track(for: $0.trackId) }
    }

    private var radioMixes: [RadioMix] {
        container.buildRadioMixes()
    }

    var body: some View {
        NavigationStack {
            ZStack {
                GlobalBackdropView()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        // Offline Banner when disconnected
                        if !isOnline {
                            offlineBanner
                        }

                        // Header quick action pills
                        HStack(spacing: 10) {
                            Button {
                                container.isPasteLinkPresented = true
                            } label: {
                                Label("Dán link / Mã", systemImage: "link.badge.plus")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(cardSurface)
                                    .foregroundColor(primaryText)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7))
                            }

                            Button {
                                showSleepSheet = true
                            } label: {
                                Label(
                                    player.sleepTimerMode == .off ? "Hẹn giờ" : player.sleepRemainingText,
                                    systemImage: "moon.zzz"
                                )
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(player.sleepTimerMode == .off ? cardSurface : player.dynamicAccentColor.opacity(0.22))
                                .foregroundColor(player.sleepTimerMode == .off ? primaryText : player.dynamicAccentColor)
                                .clipShape(Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7))
                            }

                            Spacer()

                            if syncService.isSignedIn {
                                Button {
                                    Task { await syncService.syncAll(reason: "Thủ công") }
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(syncDotColor)
                                            .frame(width: 8, height: 8)
                                        Text(syncService.syncState.kind == .syncing ? "Đang sync" : "Cloud")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(secondaryText)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(cardSurface)
                                    .clipShape(Capsule())
                                }
                            }
                        }

                        // Offline Playable Tracks block
                        if !isOnline && !offlineTracks.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("Nghe Offline sẵn có")
                                        .font(.system(.title3, design: fontDesign).bold())
                                        .foregroundColor(primaryText)
                                    Spacer()
                                    Button {
                                        if let first = offlineTracks.first {
                                            player.playTrack(first, inQueue: offlineTracks)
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

                                ForEach(offlineTracks.prefix(12)) { track in
                                    TrackRowView(track: track) {
                                        player.playTrack(track, inQueue: offlineTracks)
                                    }
                                }
                            }
                        }

                        // Quick Access Grid (includes Liked Songs special tile)
                        if !storage.activeLikedTracks.isEmpty || !quickAccessTracks.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Mở nhanh")
                                    .font(.system(.title3, design: fontDesign).bold())
                                    .foregroundColor(primaryText)

                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                    if !storage.activeLikedTracks.isEmpty {
                                        Button {
                                            let liked = storage.activeLikedTracks
                                            if let first = liked.first {
                                                player.playTrack(first, inQueue: liked)
                                            }
                                        } label: {
                                            HStack(spacing: 8) {
                                                ZStack {
                                                    LinearGradient(
                                                        colors: [player.dynamicAccentColor, Color(hex: "#60a5fa")],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                    Image(systemName: "heart.fill")
                                                        .font(.title3)
                                                        .foregroundColor(.white)
                                                }
                                                .frame(width: 48, height: 48)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text("Bài hát Đã thích")
                                                        .font(.caption.weight(.bold))
                                                        .foregroundColor(primaryText)
                                                        .lineLimit(1)
                                                    Text("\(storage.activeLikedTracks.count) bài")
                                                        .font(.caption2)
                                                        .foregroundColor(secondaryText)
                                                }
                                                Spacer(minLength: 2)
                                            }
                                            .padding(6)
                                            .background(cardSurface)
                                            .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    ForEach(quickAccessTracks) { track in
                                        Button {
                                            player.playTrack(track, inQueue: quickAccessTracks)
                                        } label: {
                                            HStack(spacing: 8) {
                                                ArtworkImage(urlString: track.thumbnailUrl, trackId: track.id, size: 48, cornerRadius: 8)
                                                Text(track.title)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundColor(primaryText)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                                Spacer(minLength: 2)
                                            }
                                            .padding(6)
                                            .background(cardSurface)
                                            .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        // Daily Mix 1..4 from 35-Genre Taste Engine
                        if !container.tasteProfile.clusters.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("Daily Mix theo gu của bạn")
                                        .font(.system(.title3, design: fontDesign).bold())
                                        .foregroundColor(primaryText)
                                    Spacer()
                                }

                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 14) {
                                        ForEach(Array(container.tasteProfile.clusters.enumerated()), id: \.element.id) { idx, cluster in
                                            Button {
                                                container.startDailyMix(cluster)
                                            } label: {
                                                VStack(alignment: .leading, spacing: 8) {
                                                    ZStack(alignment: .bottomTrailing) {
                                                        if let seed = cluster.seedTrack {
                                                            ArtworkImage(urlString: seed.thumbnailUrl, trackId: seed.id, size: 144, cornerRadius: 16)
                                                        } else {
                                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                                .fill(LinearGradient(
                                                                    colors: [player.dynamicAccentColor.opacity(0.65), MeowsicTheme.surfaceHigh],
                                                                    startPoint: .topLeading,
                                                                    endPoint: .bottomTrailing
                                                                ))
                                                                .frame(width: 144, height: 144)
                                                                .overlay(
                                                                    Image(systemName: "sparkles")
                                                                        .font(.largeTitle)
                                                                        .foregroundColor(.white)
                                                                )
                                                        }

                                                        Text("MIX \(idx + 1)")
                                                            .font(.system(size: 10, weight: .heavy))
                                                            .padding(.horizontal, 8)
                                                            .padding(.vertical, 4)
                                                            .background(player.dynamicAccentColor)
                                                            .foregroundColor(.black)
                                                            .clipShape(Capsule())
                                                            .padding(8)
                                                    }

                                                    Text(cluster.title)
                                                        .font(.subheadline.weight(.bold))
                                                        .foregroundColor(primaryText)
                                                        .lineLimit(1)
                                                    Text(cluster.subtitle)
                                                        .font(.caption)
                                                        .foregroundColor(secondaryText)
                                                        .lineLimit(1)
                                                }
                                                .frame(width: 144)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }

                        // Listen Again Carousel
                        if !listenAgainTracks.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Nghe lại gần đây")
                                    .font(.system(.title3, design: fontDesign).bold())
                                    .foregroundColor(primaryText)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 14) {
                                        ForEach(listenAgainTracks) { track in
                                            Button {
                                                player.playTrack(track, inQueue: listenAgainTracks)
                                            } label: {
                                                VStack(alignment: .leading, spacing: 6) {
                                                    ArtworkImage(urlString: track.thumbnailUrl, trackId: track.id, size: 132, cornerRadius: 14)
                                                    Text(track.title)
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundColor(primaryText)
                                                        .lineLimit(1)
                                                    Text(track.artist)
                                                        .font(.caption)
                                                        .foregroundColor(secondaryText)
                                                        .lineLimit(1)
                                                }
                                                .frame(width: 132)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }

                        // Radio Station Cards (tap to preview, play button for instant mix)
                        if !radioMixes.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Đài phát đề xuất")
                                    .font(.system(.title3, design: fontDesign).bold())
                                    .foregroundColor(primaryText)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 14) {
                                        ForEach(radioMixes) { mix in
                                            radioCard(mix)
                                        }
                                    }
                                }
                            }
                        }

                        // Personalized Taste Discovery ("Dành cho gu của bạn")
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Dành cho gu của bạn")
                                        .font(.system(.title3, design: fontDesign).bold())
                                        .foregroundColor(primaryText)
                                    Text(container.tasteProfile.summaryVi)
                                        .font(.caption)
                                        .foregroundColor(secondaryText)
                                        .lineLimit(2)
                                }
                                Spacer()

                                Button {
                                    Task { await container.loadDiscoverIfNeeded(force: true) }
                                } label: {
                                    if container.isLoadingDiscover {
                                        ProgressView().tint(player.dynamicAccentColor)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.subheadline.weight(.semibold))
                                            .padding(8)
                                            .background(cardSurface)
                                            .foregroundColor(player.dynamicAccentColor)
                                            .clipShape(Circle())
                                    }
                                }

                                if let first = container.discoverTracks.first {
                                    Button {
                                        player.playTrack(first, inQueue: container.discoverTracks)
                                    } label: {
                                        Label("Phát", systemImage: "play.fill")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(player.dynamicAccentColor)
                                            .foregroundColor(.black)
                                            .clipShape(Capsule())
                                    }
                                }
                            }

                            if !container.tasteProfile.topGenres.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(container.tasteProfile.topGenres.prefix(6), id: \.self) { genre in
                                            Text("# \(genre)")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(player.dynamicAccentColor.opacity(0.15))
                                                .foregroundColor(player.dynamicAccentColor)
                                                .clipShape(Capsule())
                                        }
                                    }
                                }
                            }

                            if container.discoverTracks.isEmpty && !container.isLoadingDiscover {
                                Button {
                                    Task { await container.loadDiscoverIfNeeded(force: true) }
                                } label: {
                                    Label("Tải gợi ý nhạc mới", systemImage: "arrow.clockwise")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 14)
                                        .background(cardSurface)
                                        .foregroundColor(primaryText)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            } else {
                                ForEach(container.discoverTracks) { track in
                                    TrackRowView(track: track) {
                                        player.playTrack(track, inQueue: container.discoverTracks)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, player.currentTrack != nil ? 132 : 80)
                }
            }
            .navigationTitle("Meowsic")
            .refreshable {
                isOnline = NetworkMonitor.shared.isOnline
                await container.refreshLocalTracks()
                await container.loadDiscoverIfNeeded(force: true)
            }
            .onAppear {
                isOnline = NetworkMonitor.shared.isOnline
            }
            .sheet(isPresented: $showSleepSheet) {
                SleepTimerSheet()
                    .presentationDetents([.medium])
            }
        }
    }

    private var offlineBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash")
                .font(.title3)
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Đang ở chế độ Ngoại tuyến")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(primaryText)
                Text("Bạn vẫn có thể nghe \(offlineTracks.count) bài nhạc đã tải và nhạc Trong máy.")
                    .font(.caption)
                    .foregroundColor(secondaryText)
            }
            Spacer()
        }
        .padding(12)
        .background(Color.orange.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.8)
        )
    }

    private func radioCard(_ mix: RadioMix) -> some View {
        let baseColor = Color(hex: mix.bgHex)
        let thumbs = mix.thumbs.isEmpty ? [mix.seedTrack.thumbnailUrl] : mix.thumbs

        return VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                HStack(spacing: -14) {
                    ForEach(Array(thumbs.prefix(3).enumerated()), id: \.offset) { idx, thumbUrl in
                        ArtworkImage(
                            urlString: thumbUrl,
                            trackId: idx == 0 ? mix.seedTrack.id : nil,
                            size: 56,
                            cornerRadius: 28,
                            respectShapePreference: false
                        )
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1.5))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)

                Button {
                    container.startRadioMix(mix, shuffled: true)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.caption.bold())
                        .padding(10)
                        .background(Color.black.opacity(0.78))
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(mix.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(Color(red: 0.12, green: 0.10, blue: 0.10))
                    .lineLimit(1)
                Text(mix.subtitle)
                    .font(.caption)
                    .foregroundColor(Color(red: 0.25, green: 0.22, blue: 0.22))
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(width: 190)
        .background(
            LinearGradient(
                colors: [baseColor, baseColor.opacity(0.76)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: cardRadius + 4, style: .continuous))
        .onTapGesture {
            container.activeRadioPreview = mix
        }
    }

    private var syncDotColor: Color {
        switch syncService.syncState.kind {
        case .synced: return MeowsicTheme.defaultAccent
        case .syncing: return .yellow
        case .offline: return .orange
        case .error: return .red
        case .idle: return secondaryText
        }
    }
}
