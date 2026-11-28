import SwiftUI

struct SearchView: View {
    @EnvironmentObject var container: AppContainer
    @EnvironmentObject var storage: LocalStorageStore
    @EnvironmentObject var player: PlayerController

    @State private var query: String = ""
    @State private var selectedFilter: SourceFilter = .all
    @State private var results: [Track] = []
    @State private var suggestions: [String] = []
    @State private var nextPageToken: String? = nil
    @State private var isSearching: Bool = false
    @State private var isLoadingMore: Bool = false
    @State private var errorText: String? = nil
    @State private var suggestTask: Task<Void, Never>?

    private var style: UiThemeStyle { storage.settings.uiThemeStyle }

    var body: some View {
        NavigationStack {
            ZStack {
                GlobalBackdropView()

                VStack(spacing: 0) {
                    // Search Input
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(MeowsicTheme.secondaryTextColor(for: style))

                        TextField("Tìm bài hát, ca sĩ hoặc dán link...", text: $query)
                            .foregroundColor(MeowsicTheme.primaryTextColor(for: style))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit {
                                Task { await performSearch(reset: true) }
                            }
                            .onChange(of: query) { newValue in
                                scheduleSuggestions(for: newValue)
                            }

                        if !query.isEmpty {
                            Button {
                                query = ""
                                suggestions = []
                                if selectedFilter == .local {
                                    results = storage.localTracks
                                } else {
                                    results = []
                                    nextPageToken = nil
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(MeowsicTheme.secondaryTextColor(for: style))
                            }
                        }

                        Button {
                            if let clip = UIPasteboard.general.string {
                                query = clip
                                Task { await performSearch(reset: true) }
                            }
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                                .font(.subheadline)
                                .foregroundColor(player.dynamicAccentColor)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(MeowsicTheme.surfaceColor(for: style))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(MeowsicTheme.outline.opacity(0.6), lineWidth: 0.8)
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    // Source Filter Pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SourceFilter.allCases) { filter in
                                let selected = filter == selectedFilter
                                Button {
                                    selectedFilter = filter
                                    Task { await performSearch(reset: true) }
                                } label: {
                                    Text(filter.title)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(selected ? player.dynamicAccentColor : MeowsicTheme.surfaceColor(for: style))
                                        .foregroundColor(selected ? .black : MeowsicTheme.primaryTextColor(for: style))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }

                    // Autocomplete Suggestions
                    if !suggestions.isEmpty && results.isEmpty && !isSearching {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(suggestions, id: \.self) { sug in
                                    Button {
                                        query = sug
                                        suggestions = []
                                        Task { await performSearch(reset: true) }
                                    } label: {
                                        Text(sug)
                                            .font(.caption)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(MeowsicTheme.surfaceColor(for: style))
                                            .foregroundColor(MeowsicTheme.primaryTextColor(for: style))
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                        }
                    }

                    // Results List
                    if isSearching && results.isEmpty {
                        Spacer()
                        ProgressView("Đang tìm kiếm...")
                            .tint(player.dynamicAccentColor)
                        Spacer()
                    } else if let errorText, results.isEmpty {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.largeTitle)
                                .foregroundColor(MeowsicTheme.secondaryTextColor(for: style))
                            Text(errorText)
                                .font(.subheadline)
                                .foregroundColor(MeowsicTheme.secondaryTextColor(for: style))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        Spacer()
                    } else if results.isEmpty {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "music.magnifyingglass")
                                .font(.system(size: 40))
                                .foregroundColor(MeowsicTheme.secondaryTextColor(for: style).opacity(0.65))
                            Text("Tìm nhạc từ YouTube, SoundCloud, TikTok\nhoặc dán thẳng link bài hát")
                                .font(.subheadline)
                                .foregroundColor(MeowsicTheme.secondaryTextColor(for: style))
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 28)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(results) { track in
                                    TrackRowView(track: track) {
                                        player.playTrack(track, inQueue: results)
                                    }
                                }

                                if nextPageToken != nil {
                                    Button {
                                        Task { await performSearch(reset: false) }
                                    } label: {
                                        HStack(spacing: 8) {
                                            if isLoadingMore { ProgressView().tint(player.dynamicAccentColor) }
                                            Text(isLoadingMore ? "Đang tải thêm..." : "Tải thêm kết quả")
                                                .font(.subheadline.weight(.semibold))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(MeowsicTheme.surfaceColor(for: style))
                                        .foregroundColor(MeowsicTheme.primaryTextColor(for: style))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .padding(.top, 8)
                                    .disabled(isLoadingMore)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, player.currentTrack != nil ? 132 : 80)
                        }
                    }
                }
            }
            .navigationTitle("Tìm kiếm")
        }
    }

    private func scheduleSuggestions(for raw: String) {
        suggestTask?.cancel()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2,
              !trimmed.contains("http"),
              !trimmed.contains("meowsic://") else {
            suggestions = []
            return
        }
        suggestTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            if Task.isCancelled { return }
            let list = await YouTubeService.shared.suggest(query: trimmed)
            if !Task.isCancelled {
                suggestions = list
            }
        }
    }

    private func performSearch(reset: Bool) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        suggestions = []

        if reset && (trimmed.lowercased().hasPrefix("http://") ||
                     trimmed.lowercased().hasPrefix("https://") ||
                     trimmed.lowercased().contains("meowsic://")) {
            await container.handleIncomingInput(trimmed)
            return
        }

        if reset {
            if trimmed.isEmpty && selectedFilter != .local && selectedFilter != .tiktok {
                results = []
                nextPageToken = nil
                errorText = nil
                return
            }
            isSearching = true
            errorText = nil
            nextPageToken = nil
        } else {
            guard !isLoadingMore, nextPageToken != nil else { return }
            isLoadingMore = true
        }

        defer {
            isSearching = false
            isLoadingMore = false
        }

        do {
            let page = try await CompositeSourceService.shared.search(
                query: trimmed,
                filter: selectedFilter,
                pageToken: reset ? nil : nextPageToken,
                localTracks: storage.localTracks,
                customScClientId: storage.settings.customSoundCloudClientId
            )
            if reset {
                results = page.tracks
            } else {
                let existing = Set(results.map(\.id))
                results.append(contentsOf: page.tracks.filter { !existing.contains($0.id) })
            }
            nextPageToken = page.nextPageToken
        } catch {
            if reset {
                results = []
                errorText = error.localizedDescription
            } else {
                container.showToast(error.localizedDescription)
            }
        }
    }
}
