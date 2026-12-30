import BitChordCore
import InnerTube
import PlaybackQueue
import SwiftUI

// MARK: - 1. Home History Shelf (last played songs & podcasts -> plays directly into MiniPlayer)

struct HomeLocalHistoryShelf: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    @State private var entries: [LocalHistoryEntry] = []

    private var arabic: Bool { LocalLibraryCatalog.isArabic() }
    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }

    var body: some View {
        Group {
            if !entries.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(arabic ? "السجل · آخر ما شغّلته" : "Recently Played")
                            .font(AppTheme.Typeface.styled(.title3, .bold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Button {
                            model.router.open(.history)
                        } label: {
                            Text(arabic ? "عرض الكل" : "See all")
                                .font(AppTheme.Typeface.styled(.subheadline, .medium))
                                .foregroundStyle(palette.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, BrowseMetrics.gutter)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(Array(entries.prefix(14).enumerated()), id: \.element.id) { index, entry in
                                let isCurrent = player.currentSong?.videoId == entry.song.videoId
                                Button {
                                    Haptics.shared.play(.tap)
                                    _ = player.play(entries.map(\.song), startAt: index, source: QueueSource(title: L10n.history, type: .history))
                                } label: {
                                    HomePlayableCard(
                                        title: entry.song.title,
                                        subtitle: entry.song.artist,
                                        artworkURL: entry.song.thumbnailUrl,
                                        placeholderSymbol: entry.song.isPodcast ? "mic.fill" : "music.note",
                                        badgeSymbol: isCurrent && player.isPlaying ? "waveform" : "play.fill",
                                        isActive: isCurrent,
                                        accent: palette.accentColor
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, BrowseMetrics.gutter)
                    }
                }
                .padding(.bottom, 22)
            }
        }
        .task {
            entries = LocalLibraryCatalog.recentHistory(model: model)
        }
        .onChange(of: player.currentSong?.videoId) { _, _ in
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                entries = LocalLibraryCatalog.recentHistory(model: model)
            }
        }
    }
}

// MARK: - 2. Ready-to-Play Songs Shelf (plays immediately in MiniPlayer, never opens full player)

struct HomeQuickSongsShelf: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    @State private var songs: [Song] = []
    @State private var loaded = false

    private var arabic: Bool { LocalLibraryCatalog.isArabic() }
    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }

    var body: some View {
        Group {
            if !songs.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(arabic ? "أغاني جاهزة للتشغيل" : "Quick Play Songs")
                        .font(AppTheme.Typeface.styled(.title3, .bold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, BrowseMetrics.gutter)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(Array(songs.enumerated()), id: \.element.videoId) { index, song in
                                let isCurrent = player.currentSong?.videoId == song.videoId
                                Button {
                                    Haptics.shared.play(.tap)
                                    _ = player.play(songs, startAt: index, source: QueueSource(title: arabic ? "أغاني جاهزة" : "Quick Play", type: .home))
                                } label: {
                                    HomePlayableCard(
                                        title: song.title,
                                        subtitle: song.artist,
                                        artworkURL: song.thumbnailUrl,
                                        placeholderSymbol: "music.note",
                                        badgeSymbol: isCurrent && player.isPlaying ? "waveform" : "play.fill",
                                        isActive: isCurrent,
                                        accent: palette.accentColor
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, BrowseMetrics.gutter)
                    }
                }
                .padding(.bottom, 22)
            }
        }
        .task {
            guard !loaded else { return }
            loaded = true
            do {
                let query = arabic ? "أغاني خليجية عربية 2026" : "Top Hits 2026"
                let results = try await model.repository.search(query: query, filter: .songs)
                let extracted = results.compactMap { result -> Song? in
                    if case .track(let s) = result { return s }
                    return nil
                }
                if !extracted.isEmpty {
                    songs = Array(extracted.prefix(16))
                }
            } catch {
                // Silent optional enrichment shelf.
            }
        }
    }
}

// MARK: - 3. Saudi Podcasts Shelf (1-tap plays latest episode straight into MiniPlayer)

struct HomeQuickPodcastsShelf: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    @State private var service = PodcastService.shared
    @State private var loadingShowID: String?

    private var arabic: Bool { LocalLibraryCatalog.isArabic() }
    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }

    var body: some View {
        let shows = Array(service.chartShows.prefix(14))
        Group {
            if !shows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(arabic ? "بودكاست · اضغط لتشغيل أحدث حلقة" : "Podcasts · Tap to Play")
                        .font(AppTheme.Typeface.styled(.title3, .bold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, BrowseMetrics.gutter)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(shows) { show in
                                let isLoading = loadingShowID == show.id
                                Button {
                                    Haptics.shared.play(.tap)
                                    playLatestEpisode(of: show)
                                } label: {
                                    HomePlayableCard(
                                        title: show.title,
                                        subtitle: show.author.isEmpty ? (show.genre ?? "") : show.author,
                                        artworkURL: show.artworkURL,
                                        placeholderSymbol: "mic.fill",
                                        badgeSymbol: isLoading ? "hourglass" : "play.fill",
                                        isActive: isLoading,
                                        accent: palette.accentColor
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, BrowseMetrics.gutter)
                    }
                }
                .padding(.bottom, 22)
            }
        }
        .task {
            if service.chartShows.isEmpty {
                await service.loadTopic(.saudiTop)
            }
        }
    }

    private func playLatestEpisode(of show: PodcastShow) {
        loadingShowID = show.id
        Task {
            defer { loadingShowID = nil }
            do {
                let result = try await service.episodes(for: show)
                let queue = result.episodes.map { $0.asSong(in: show) }
                if !queue.isEmpty {
                    _ = player.play(queue, startAt: 0)
                } else {
                    player.notice = QueueNotice(message: arabic ? "لا توجد حلقات متاحة لهذا البودكاست" : "No episodes available", symbol: AppSymbol.error)
                }
            } catch {
                player.notice = QueueNotice(message: error.localizedDescription, symbol: AppSymbol.error)
            }
        }
    }
}

// MARK: - Compact Square Playable Card

private struct HomePlayableCard: View {
    let title: String
    let subtitle: String
    let artworkURL: String?
    let placeholderSymbol: String
    let badgeSymbol: String
    let isActive: Bool
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomTrailing) {
                ArtworkImage(artworkURL, pixels: 320, cornerRadius: 16, placeholderSymbol: placeholderSymbol)
                    .frame(width: 146, height: 146)
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 4)

                Image(systemName: badgeSymbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(isActive ? accent : Color.black.opacity(0.58)))
                    .padding(8)
            }

            Text(title)
                .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                .foregroundStyle(isActive ? accent : .primary)
                .lineLimit(1)
                .frame(width: 146, alignment: .leading)

            Text(subtitle)
                .font(AppTheme.Typeface.styled(.caption, .medium))
                .foregroundStyle(Color.primary.opacity(0.78))
                .lineLimit(1)
                .frame(width: 146, alignment: .leading)
        }
    }
}
