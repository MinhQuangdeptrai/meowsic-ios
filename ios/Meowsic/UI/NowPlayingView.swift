import SwiftUI

enum NowPlayingPage: String, CaseIterable, Identifiable {
    case artwork = "Đĩa nhạc"
    case lyrics = "Lời bài hát"
    case queue = "Hàng chờ"

    var id: String { rawValue }
}

struct NowPlayingView: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var offlineManager: OfflineDownloadManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPage: NowPlayingPage = .artwork
    @State private var isScrubbing = false
    @State private var scrubMs: Double = 0
    @State private var showSleepSheet = false

    private let rates: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }
    private var fontDesign: Font.Design { storage.settings.uiCustom.fontChoice.design }
    private var primaryText: Color { MeowsicTheme.primaryTextColor(for: style) }
    private var secondaryText: Color { MeowsicTheme.secondaryTextColor(for: style) }
    private var surfaceFill: Color { MeowsicTheme.surfaceColor(for: style) }

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height && geo.size.width > 560

            ZStack {
                GlobalBackdropView()

                if let track = player.currentTrack {
                    // Ambient cover wash matching current song
                    ArtworkImage(
                        urlString: track.thumbnailUrl,
                        trackId: track.id,
                        size: 520,
                        cornerRadius: 0,
                        respectShapePreference: false
                    )
                    .scaleEffect(1.45)
                    .blur(radius: 68)
                    .opacity(style == .warmGlass ? 0.16 : 0.28)
                    .ignoresSafeArea()

                    LinearGradient(
                        colors: [
                            player.dynamicAccentColor.opacity(style == .warmGlass ? 0.14 : 0.22),
                            MeowsicTheme.backgroundColor(for: style).opacity(0.84),
                            MeowsicTheme.backgroundColor(for: style)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea()

                    if isLandscape {
                        landscapeLayout(track, geo: geo)
                    } else {
                        portraitLayout(track)
                    }
                } else {
                    VStack(spacing: 12) {
                        Text("Chưa có bài hát đang phát")
                            .foregroundColor(secondaryText)
                        Button("Đóng") { dismiss() }
                    }
                }
            }
        }
        .sheet(isPresented: $showSleepSheet) {
            SleepTimerSheet()
                .presentationDetents([.medium])
        }
    }

    // MARK: - Portrait & Landscape Cinema Layouts

    private func portraitLayout(_ track: Track) -> some View {
        VStack(spacing: 12) {
            headerBar(track)

            Group {
                switch selectedPage {
                case .artwork:
                    artworkStage(track)
                case .lyrics:
                    lyricsStage(track)
                case .queue:
                    queueStage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            transportControls(track)
                .padding(.horizontal, 22)
                .padding(.bottom, 16)
        }
    }

    private func landscapeLayout(_ track: Track, geo: GeometryProxy) -> some View {
        let cardSide = min(220.0, geo.size.height * 0.44)
        return VStack(spacing: 8) {
            headerBar(track)

            HStack(spacing: 20) {
                VStack(spacing: 12) {
                    Spacer(minLength: 2)
                    cinemaVisualStage(track, side: cardSide)
                    trackMetaRow(track)
                    transportControls(track)
                    Spacer(minLength: 2)
                }
                .frame(width: geo.size.width * 0.46)
                .padding(.leading, 16)

                Group {
                    if selectedPage == .queue {
                        queueStage
                    } else {
                        lyricsStage(track)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(surfaceFill.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.trailing, 16)
                .padding(.bottom, 12)
            }
        }
    }

    private func headerBar(_ track: Track) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(primaryText)
                    .frame(width: 36, height: 36)
            }

            Spacer()

            Picker("Chế độ", selection: $selectedPage) {
                ForEach(NowPlayingPage.allCases) { p in
                    Text(p.rawValue).tag(p)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 250)

            Spacer()

            HStack(spacing: 4) {
                Button {
                    container.playlistPickerTrack = track
                } label: {
                    Image(systemName: "text.badge.plus")
                        .font(.title3)
                        .foregroundColor(primaryText)
                        .frame(width: 34, height: 34)
                }

                Menu {
                    if player.canPlayCinemaVideo {
                        Button {
                            player.toggleCinemaVideo()
                        } label: {
                            Label(
                                player.isCinemaVideoEnabled ? "Tắt Video YouTube/TikTok" : "Hiện Video YouTube/TikTok",
                                systemImage: player.isCinemaVideoEnabled ? "video.slash" : "video"
                            )
                        }
                    }

                    Button {
                        selectedPage = (selectedPage == .lyrics) ? .artwork : .lyrics
                    } label: {
                        Label(selectedPage == .lyrics ? "Quay về Đĩa nhạc" : "Xem Lời bài hát", systemImage: "text.quote")
                    }

                    Button {
                        storage.updateSettings { $0.showLyricsOffsetControls.toggle() }
                    } label: {
                        Label(
                            storage.settings.showLyricsOffsetControls ? "Ẩn thanh căn chỉnh ±" : "Hiện thanh căn chỉnh ±",
                            systemImage: "slider.horizontal.3"
                        )
                    }

                    Divider()

                    Button {
                        player.reloadLyrics(forceAlternate: true)
                        container.showToast("Đang tìm bản lời khác...")
                    } label: {
                        Label("Đổi bản lời khác", systemImage: "arrow.triangle.2.circlepath")
                    }

                    Button {
                        selectedPage = .lyrics
                        player.reloadLyrics(forceAlternate: false, forceWebFallback: true)
                        container.showToast("Đang tìm lời trên Zing / NCT / Genius...")
                    } label: {
                        Label("Tìm lời Web (Zing / NCT / Genius)", systemImage: "globe")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundColor(primaryText)
                        .frame(width: 34, height: 34)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    // MARK: - Artwork / Synced Cinema Video Stage

    @ViewBuilder
    private func cinemaVisualStage(_ track: Track, side: CGFloat) -> some View {
        let videoScale = CGFloat(max(0.70, min(1.40, storage.settings.cinemaVideoScale)))
        let corner = MeowsicTheme.artworkRadius(
            shape: storage.settings.uiCustom.artworkShape,
            size: side,
            defaultRadius: 24
        )

        if player.isCinemaVideoEnabled && player.canPlayCinemaVideo {
            ZStack {
                CinemaVideoLayerView(player: player.videoPlayer)
                    .scaleEffect(videoScale)
                    .frame(width: min(330, side * 1.15), height: min(260, side * 0.86))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 20, y: 10)

                if player.isCinemaVideoLoading {
                    ProgressView("Đang tải video...")
                        .tint(player.dynamicAccentColor)
                        .padding(10)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                }
            }
        } else {
            ArtworkImage(urlString: track.thumbnailUrl, trackId: track.id, size: side, cornerRadius: corner)
                .shadow(color: .black.opacity(style == .warmGlass ? 0.25 : 0.55), radius: 24, y: 12)
                .scaleEffect(player.isPlaying ? 1.0 : 0.93)
                .animation(
                    storage.settings.uiCustom.reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78),
                    value: player.isPlaying
                )
        }
    }

    private func trackMetaRow(_ track: Track) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    SourceBadge(source: track.source)
                    if player.canPlayCinemaVideo {
                        Button {
                            player.toggleCinemaVideo()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: player.isCinemaVideoEnabled ? "video.fill" : "video")
                                Text(player.isCinemaVideoEnabled ? "Video ON" : "Video")
                            }
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(player.isCinemaVideoEnabled ? player.dynamicAccentColor : surfaceFill)
                            .foregroundColor(player.isCinemaVideoEnabled ? .black : secondaryText)
                            .clipShape(Capsule())
                        }
                    }
                }
                Text(track.title)
                    .font(.system(.title3, design: fontDesign).bold())
                    .foregroundColor(primaryText)
                    .lineLimit(2)
                Text(track.artist)
                    .font(.subheadline)
                    .foregroundColor(secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                container.toggleLike(track)
            } label: {
                Image(systemName: storage.isLiked(track.id) ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundColor(storage.isLiked(track.id) ? player.dynamicAccentColor : secondaryText)
            }
        }
    }

    private func artworkStage(_ track: Track) -> some View {
        VStack(spacing: 20) {
            Spacer(minLength: 6)
            cinemaVisualStage(track, side: 280)
            trackMetaRow(track)
                .padding(.horizontal, 24)
            Spacer(minLength: 4)
        }
    }

    // MARK: - Synced & Web Fallback Lyrics Stage

    private func lyricsStage(_ track: Track) -> some View {
        let state = player.lyricsState
        let activeIdx = player.activeLyricLineIndex()
        let offsetMs = storage.lyricOffsetMs(for: track.id)
        let custom = storage.settings.uiCustom
        let baseSize = CGFloat(max(14, min(28, custom.lyricFontSize)))
        let lineSpacing = CGFloat(max(8, min(26, custom.lyricGap)))

        return VStack(spacing: 10) {
            if !state.sourceLabel.isEmpty || !state.matchedTrackName.isEmpty {
                HStack(spacing: 6) {
                    if !state.sourceLabel.isEmpty {
                        Text(state.sourceLabel)
                            .font(.caption2.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(player.dynamicAccentColor.opacity(0.20))
                            .foregroundColor(player.dynamicAccentColor)
                            .clipShape(Capsule())
                    }
                    if !state.matchedTrackName.isEmpty {
                        Text(state.matchedTrackName)
                            .font(.caption2)
                            .foregroundColor(secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
            }

            if state.isLoading {
                Spacer()
                ProgressView("Đang tìm lời bài hát...")
                    .tint(player.dynamicAccentColor)
                Spacer()
            } else if state.isSynced {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: lineSpacing) {
                            ForEach(Array(state.syncedLines.enumerated()), id: \.element.id) { idx, line in
                                let isCurrent = idx == activeIdx
                                Button {
                                    let target = max(0, line.timeMs - Int64(offsetMs))
                                    player.seek(toMs: target)
                                } label: {
                                    Text(line.text)
                                        .font(.system(
                                            size: isCurrent ? baseSize + 5 : baseSize,
                                            weight: isCurrent ? .bold : .medium,
                                            design: fontDesign
                                        ))
                                        .foregroundColor(
                                            isCurrent
                                            ? (style == .warmGlass ? primaryText : .white)
                                            : secondaryText.opacity(idx < activeIdx ? 0.45 : 0.68)
                                        )
                                        .shadow(
                                            color: (isCurrent && custom.lyricGlow) ? player.dynamicAccentColor.opacity(0.65) : .clear,
                                            radius: (isCurrent && custom.lyricGlow) ? 10 : 0
                                        )
                                        .multilineTextAlignment(custom.lyricAlign.textAlignment)
                                        .frame(maxWidth: .infinity, alignment: custom.lyricAlign.frameAlignment)
                                        .scaleEffect(isCurrent ? 1.02 : 1.0, anchor: custom.lyricAlign.unitPointAnchor)
                                        .animation(custom.reduceMotion ? nil : .easeOut(duration: 0.2), value: activeIdx)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 32)
                    }
                    .onChange(of: activeIdx) { newIdx in
                        if newIdx >= 0 {
                            withAnimation(custom.reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85)) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                    }
                }
            } else if !state.plainLyrics.isEmpty {
                ScrollView {
                    Text(state.plainLyrics)
                        .font(.system(size: max(15, baseSize - 1), design: fontDesign))
                        .lineSpacing(6)
                        .foregroundColor(primaryText)
                        .multilineTextAlignment(custom.lyricAlign.textAlignment)
                        .frame(maxWidth: .infinity, alignment: custom.lyricAlign.frameAlignment)
                        .padding(24)
                }
            } else {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: state.instrumental ? "pianokeys" : "text.quote")
                        .font(.system(size: 36))
                        .foregroundColor(secondaryText)
                    Text(state.instrumental ? "Bản nhạc không lời (Instrumental)" : "Chưa tìm thấy lời cho bài hát này")
                        .font(.subheadline)
                        .foregroundColor(secondaryText)

                    if !state.instrumental {
                        Button {
                            player.reloadLyrics(forceAlternate: false, forceWebFallback: true)
                        } label: {
                            Label("Thử tìm trên Zing / NCT / Genius", systemImage: "globe")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(player.dynamicAccentColor.opacity(0.2))
                                .foregroundColor(player.dynamicAccentColor)
                                .clipShape(Capsule())
                        }
                    }
                }
                Spacer()
            }

            if selectedPage == .lyrics || storage.settings.showLyricsOffsetControls {
                HStack(spacing: 8) {
                    Button {
                        storage.setLyricOffset(trackId: track.id, offsetMs: offsetMs - 250)
                    } label: {
                        Text("-0.25s")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(surfaceFill)
                            .clipShape(Capsule())
                    }

                    Button {
                        storage.setLyricOffset(trackId: track.id, offsetMs: 0)
                    } label: {
                        let sec = Double(offsetMs) / 1000.0
                        Text(String(format: "%+.2fs", sec))
                            .font(.caption.monospacedDigit())
                            .foregroundColor(offsetMs == 0 ? secondaryText : player.dynamicAccentColor)
                    }

                    Button {
                        storage.setLyricOffset(trackId: track.id, offsetMs: offsetMs + 250)
                    } label: {
                        Text("+0.25s")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(surfaceFill)
                            .clipShape(Capsule())
                    }

                    Spacer()

                    Button {
                        player.reloadLyrics(forceAlternate: true)
                        container.showToast("Đang tìm bản lời khác...")
                    } label: {
                        Label("Đổi lời", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(surfaceFill)
                            .clipShape(Capsule())
                    }

                    Button {
                        player.reloadLyrics(forceAlternate: false, forceWebFallback: true)
                        container.showToast("Đang tìm lời Web...")
                    } label: {
                        Image(systemName: "globe")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(surfaceFill)
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    // MARK: - Filtered Queue Stage

    private var queueStage: some View {
        let filtered = player.filteredQueue
        return VStack(spacing: 6) {
            HStack(spacing: 10) {
                Text("Hàng chờ (\(filtered.count)/\(player.queue.count))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(secondaryText)

                Menu {
                    ForEach(QueueSourceFilter.allCases) { f in
                        Button {
                            player.setQueueSourceFilter(f)
                        } label: {
                            HStack {
                                Text(f.title)
                                if f == player.queueSourceFilter {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                        Text(player.queueSourceFilter.title)
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(surfaceFill)
                    .foregroundColor(player.queueSourceFilter == .all ? secondaryText : player.dynamicAccentColor)
                    .clipShape(Capsule())
                }

                Spacer()

                if player.queueSourceFilter == .all {
                    EditButton()
                        .font(.caption.weight(.semibold))
                }

                if !player.queue.isEmpty {
                    Button(role: .destructive) {
                        player.clearQueue()
                        container.showToast("Đã xóa toàn bộ hàng chờ")
                    } label: {
                        Text("Xóa hết")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)

            if filtered.isEmpty {
                Spacer()
                Text("Không có bài hát nào thuộc bộ lọc \"\(player.queueSourceFilter.title)\"")
                    .font(.caption)
                    .foregroundColor(secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Spacer()
            } else {
                List {
                    ForEach(filtered, id: \.index) { item in
                        let idx = item.index
                        let t = item.track
                        HStack(spacing: 10) {
                            ArtworkImage(urlString: t.thumbnailUrl, trackId: t.id, size: 44, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(idx == player.currentIndex ? player.dynamicAccentColor : primaryText)
                                    .lineLimit(1)
                                HStack(spacing: 5) {
                                    SourceBadge(source: t.source)
                                    Text(t.artist)
                                        .font(.caption)
                                        .foregroundColor(secondaryText)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if idx == player.currentIndex {
                                Image(systemName: "waveform")
                                    .foregroundColor(player.dynamicAccentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            player.playTrack(t, inQueue: player.queue)
                        }
                        .listRowBackground(Color.clear)
                    }
                    .onDelete { offsets in
                        let realIndices = IndexSet(offsets.map { filtered[$0].index })
                        player.removeFromQueue(at: realIndices)
                    }
                    .onMove { from, to in
                        if player.queueSourceFilter == .all {
                            player.moveQueueItem(from: from, to: to)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    // MARK: - Transport, 3-Mode Smart Shuffle & Volume

    private func transportControls(_ track: Track) -> some View {
        let total = max(1.0, Double(player.durationMs))
        let displayPos = isScrubbing ? scrubMs : Double(player.positionMs)

        return VStack(spacing: 10) {
            VStack(spacing: 3) {
                Slider(
                    value: Binding(
                        get: { min(displayPos, total) },
                        set: { newVal in
                            isScrubbing = true
                            scrubMs = newVal
                        }
                    ),
                    in: 0...total,
                    onEditingChanged: { editing in
                        if !editing {
                            player.seek(toMs: Int64(scrubMs))
                            isScrubbing = false
                        }
                    }
                )
                .tint(player.dynamicAccentColor)

                HStack {
                    Text(TimeFormatters.formatMs(Int64(displayPos)))
                    Spacer()
                    Text(TimeFormatters.formatMs(player.durationMs))
                }
                .font(.caption.monospacedDigit())
                .foregroundColor(secondaryText)
            }

            HStack(spacing: 24) {
                Menu {
                    Button {
                        if player.shuffleMode != .queue {
                            player.toggleQueueShuffle()
                        }
                    } label: {
                        Label("Trộn hàng đợi", systemImage: player.shuffleMode == .queue ? "checkmark" : "shuffle")
                    }

                    Button {
                        Task {
                            if let msg = await player.triggerSmartShuffle(mode: .artist, tasteProfile: container.tasteProfile) {
                                container.showToast(msg)
                            }
                        }
                    } label: {
                        Label("Trộn theo tác giả (< 6 phút)", systemImage: player.shuffleMode == .artist ? "checkmark" : "person.wave.2")
                    }

                    Button {
                        Task {
                            if let msg = await player.triggerSmartShuffle(mode: .taste, tasteProfile: container.tasteProfile) {
                                container.showToast(msg)
                            }
                        }
                    } label: {
                        Label("Trộn theo gu (< 6 phút)", systemImage: player.shuffleMode == .taste ? "checkmark" : "sparkles")
                    }

                    if player.shuffleMode != .off {
                        Divider()
                        Button(role: .destructive) {
                            player.toggleQueueShuffle()
                        } label: {
                            Label("Tắt trộn bài", systemImage: "xmark.circle")
                        }
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: player.shuffleMode == .taste ? "sparkles" : "shuffle")
                            .font(.title3)
                            .foregroundColor(player.isShuffleEnabled ? player.dynamicAccentColor : secondaryText)
                        if player.shuffleMode == .artist || player.shuffleMode == .taste {
                            Text(player.shuffleMode == .artist ? "Tác giả" : "Theo gu")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(player.dynamicAccentColor)
                        }
                    }
                }

                Button {
                    player.previousTrack()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.title)
                        .foregroundColor(primaryText)
                }

                Button {
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(player.dynamicAccentColor)
                            .frame(width: 64, height: 64)
                        if player.isBuffering {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title.bold())
                                .foregroundColor(.black)
                        }
                    }
                }

                Button {
                    player.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.title)
                        .foregroundColor(primaryText)
                }

                Button {
                    player.cycleRepeatMode()
                } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                        .font(.title3)
                        .foregroundColor(player.repeatMode == .off ? secondaryText : player.dynamicAccentColor)
                }
            }

            // Compact Volume / Mute control
            HStack(spacing: 10) {
                Button {
                    player.toggleMute()
                } label: {
                    Image(systemName: player.isMuted || player.volume <= 0.01 ? "speaker.slash.fill" : (player.volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill"))
                        .font(.caption)
                        .foregroundColor(player.isMuted ? .orange : secondaryText)
                        .frame(width: 22)
                }
                Slider(
                    value: Binding(
                        get: { player.isMuted ? 0 : player.volume },
                        set: { player.setVolume($0) }
                    ),
                    in: 0...1
                )
                .tint(player.dynamicAccentColor)
            }
            .padding(.horizontal, 6)

            // Bottom Utility Bar
            HStack {
                Menu {
                    ForEach(rates, id: \.self) { rate in
                        Button {
                            player.setPlaybackRate(rate)
                        } label: {
                            HStack {
                                Text(String(format: "%.2gx", rate))
                                if abs(player.playbackRate - rate) < 0.01 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(String(format: "%.2gx", player.playbackRate))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(surfaceFill)
                        .clipShape(Capsule())
                }

                Spacer()

                Button {
                    showSleepSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "moon.zzz")
                        if player.sleepTimerMode != .off {
                            Text(player.sleepRemainingText)
                                .font(.caption2.monospacedDigit())
                        }
                    }
                    .foregroundColor(player.sleepTimerMode == .off ? secondaryText : player.dynamicAccentColor)
                }

                if track.source != .local {
                    Spacer()

                    let dl = storage.offlineDownload(for: track.id)
                    let isDownloading = offlineManager.activeProgress[track.id] != nil
                    Button {
                        if dl?.status == .completed {
                            offlineManager.removeDownload(trackId: track.id)
                            container.showToast("Đã xóa bản tải offline")
                        } else if isDownloading {
                            offlineManager.pauseDownload(trackId: track.id)
                            container.showToast("Đã tạm dừng tải xuống")
                        } else {
                            offlineManager.download(track)
                            container.showToast("Đang tải nghe offline...")
                        }
                    } label: {
                        if isDownloading {
                            ProgressView()
                                .tint(player.dynamicAccentColor)
                        } else {
                            Image(systemName: dl?.status == .completed ? "checkmark.circle.fill" : (dl?.status == .paused ? "pause.circle.fill" : "arrow.down.circle"))
                                .font(.title3)
                                .foregroundColor(dl?.status == .completed ? player.dynamicAccentColor : (dl?.status == .paused ? .orange : secondaryText))
                        }
                    }

                    Spacer()

                    ShareLink(item: MeowsicShareCodec.buildTrackShareText(track)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.title3)
                            .foregroundColor(secondaryText)
                    }
                }
            }
            .padding(.horizontal, 10)
        }
    }
}
