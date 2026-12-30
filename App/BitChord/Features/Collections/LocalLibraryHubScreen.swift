import BitChordCore
import Downloads
import PlaybackQueue
import Replay
import SwiftUI

// MARK: - Local Library Aggregation (100% offline / zero sign-in required)

struct LocalHistoryEntry: Identifiable, Hashable, Sendable {
    let song: Song
    let lastPlayedMs: Int64
    let playCount: Int
    var id: String { song.videoId }
}

struct LibraryArtistGroup: Identifiable, Hashable, Sendable {
    let name: String
    let artistId: String?
    let artworkURL: String?
    let songs: [Song]
    var id: String { name.lowercased() }
}

struct LibraryAlbumGroup: Identifiable, Hashable, Sendable {
    let title: String
    let artist: String
    let albumId: String?
    let artworkURL: String?
    let songs: [Song]
    var id: String { "\(title.lowercased())|\(artist.lowercased())" }
}

@MainActor
enum LocalLibraryCatalog {
    private static let hiddenHistoryKey = "aziz_hidden_history_ids_v1"
    private static let hiddenAddedKey = "aziz_hidden_recent_added_ids_v1"

    static func hiddenHistoryIDs() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: hiddenHistoryKey) ?? [])
    }

    static func hideFromHistory(videoId: String) {
        var set = hiddenHistoryIDs()
        set.insert(videoId)
        UserDefaults.standard.set(Array(set), forKey: hiddenHistoryKey)
    }

    static func hiddenRecentlyAddedIDs() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: hiddenAddedKey) ?? [])
    }

    static func hideFromRecentlyAdded(videoId: String) {
        var set = hiddenRecentlyAddedIDs()
        set.insert(videoId)
        UserDefaults.standard.set(Array(set), forKey: hiddenAddedKey)
    }

    /// Returns every track recorded locally inside `replayStats`, newest play first (excluding deleted rows).
    static func recentHistory(model: AppModel) -> [LocalHistoryEntry] {
        let hidden = hiddenHistoryIDs()
        let buckets = model.replayStats.exportAll()
        var merged: [String: ReplayTrackEntry] = [:]
        for bucket in buckets {
            for track in bucket.tracks {
                if var existing = merged[track.id] {
                    existing.absorb(track)
                    merged[track.id] = existing
                } else {
                    merged[track.id] = track
                }
            }
        }
        return merged.values
            .filter { !$0.id.isEmpty && !hidden.contains($0.id) && (!$0.title.isEmpty || !$0.artist.isEmpty) }
            .sorted { $0.last > $1.last }
            .map { entry in
                let isPod = entry.id.hasPrefix("podcast:")
                let song = Song(
                    videoId: entry.id,
                    title: entry.title.isEmpty ? entry.artist : entry.title,
                    artist: entry.artist,
                    thumbnailUrl: entry.art,
                    artistId: entry.artistId,
                    albumId: entry.albumId,
                    albumName: entry.album,
                    isPodcast: isPod
                )
                return LocalHistoryEntry(song: song, lastPlayedMs: entry.last, playCount: max(entry.plays, 1))
            }
    }

    /// Combines songs from Downloads, Local Playlists, and local History without requiring offline downloads.
    static func allLibrarySongs(model: AppModel) async -> (songs: [Song], likedSongs: [Song], addedOrder: [Song]) {
        let hiddenAdded = hiddenRecentlyAddedIDs()
        let downloads = await DownloadsContext.shared(for: model).service.songs(in: .downloads)
        let localFiles = await DownloadsContext.shared(for: model).service.songs(in: .localMusic)
        let playlistSongs = model.localPlaylists.playlists.flatMap { $0.songs }
        let historySongs = recentHistory(model: model).map(\.song)

        var seen = Set<String>()
        var combined: [Song] = []
        for song in downloads + playlistSongs + localFiles + historySongs {
            guard !song.videoId.isEmpty, seen.insert(song.videoId).inserted else { continue }
            combined.append(song)
        }

        var likedSeen = Set<String>()
        let liked = combined.filter { song in
            model.likeState.status(for: song.videoId) == .like && likedSeen.insert(song.videoId).inserted
        }

        // Recently added prioritizes liked tracks, newest downloads, playlist tracks, then history.
        var addedSeen = Set<String>()
        var added: [Song] = []
        let sortedDownloads = downloads.sorted { ($0.localDateAddedSeconds ?? 0) > ($1.localDateAddedSeconds ?? 0) }
        for song in liked + sortedDownloads + playlistSongs + localFiles + historySongs {
            guard !song.videoId.isEmpty, !hiddenAdded.contains(song.videoId), addedSeen.insert(song.videoId).inserted else { continue }
            added.append(song)
        }

        return (combined, liked, added)
    }

    static func groupArtists(from songs: [Song]) -> [LibraryArtistGroup] {
        var map: [String: (name: String, id: String?, art: String?, songs: [Song])] = [:]
        for song in songs where !song.isPodcast {
            let cleanArtist = song.artist
                .components(separatedBy: CharacterSet(charactersIn: "·,&،"))
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanArtist.isEmpty else { continue }
            let key = cleanArtist.lowercased()
            if var existing = map[key] {
                existing.songs.append(song)
                if existing.art == nil { existing.art = song.thumbnailUrl }
                if existing.id == nil { existing.id = song.artistId }
                map[key] = existing
            } else {
                map[key] = (cleanArtist, song.artistId, song.thumbnailUrl, [song])
            }
        }
        return map.values
            .map { LibraryArtistGroup(name: $0.name, artistId: $0.id, artworkURL: $0.art, songs: $0.songs) }
            .sorted { $0.songs.count == $1.songs.count ? $0.name < $1.name : $0.songs.count > $1.songs.count }
    }

    static func groupAlbums(from songs: [Song]) -> [LibraryAlbumGroup] {
        var map: [String: (title: String, artist: String, id: String?, art: String?, songs: [Song])] = [:]
        for song in songs where !song.isPodcast {
            let rawAlbum = song.albumName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !rawAlbum.isEmpty else { continue }
            let key = "\(rawAlbum.lowercased())|\(song.artist.lowercased())"
            if var existing = map[key] {
                existing.songs.append(song)
                if existing.art == nil { existing.art = song.thumbnailUrl }
                if existing.id == nil { existing.id = song.albumId }
                map[key] = existing
            } else {
                map[key] = (rawAlbum, song.artist, song.albumId, song.thumbnailUrl, [song])
            }
        }
        return map.values
            .map { LibraryAlbumGroup(title: $0.title, artist: $0.artist, albumId: $0.id, artworkURL: $0.art, songs: $0.songs) }
            .sorted { $0.title < $1.title }
    }

    static func isArabic() -> Bool {
        LanguageBundle.locale.language.languageCode?.identifier == "ar"
    }

    static func relativePlayedText(ms: Int64) -> String {
        guard ms > 0 else { return "" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = LanguageBundle.locale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - 1. Local Playback History Screen (Zero sign-in, no white bar)

struct LocalHistoryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    @State private var entries: [LocalHistoryEntry] = []
    @State private var loaded = false

    private var arabic: Bool { LocalLibraryCatalog.isArabic() }
    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }

    var body: some View {
        let isDark = palette.prefersDarkChrome
        let primaryInk: Color = isDark ? .white : .primary
        let secondaryInk: Color = isDark ? Color.white.opacity(0.68) : .secondary

        List {
            if loaded && entries.isEmpty {
                localEmptyState(
                    symbol: "clock.arrow.circlepath",
                    title: arabic ? "السجل فارغ حاليًا" : "No listening history yet",
                    subtitle: arabic
                        ? "أي أغنية أو حلقة بودكاست تشغّلها داخل التطبيق ستظهر هنا تلقائيًا بدون أي تسجيل دخول."
                        : "Any song or podcast episode you play appears here automatically — no sign-in required.",
                    isDark: isDark
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                HStack {
                    Text(arabic ? "\(entries.count) مقطع تم تشغيله" : "\(entries.count) played items")
                        .font(AppTheme.Typeface.styled(.subheadline, .medium))
                        .foregroundStyle(secondaryInk)
                    Spacer()
                    if !entries.isEmpty {
                        Button {
                            Haptics.shared.play(.tap)
                            _ = player.play(entries.map(\.song), startAt: 0, source: QueueSource(title: L10n.history, type: .history))
                        } label: {
                            Label(arabic ? "تشغيل الكل" : "Play All", systemImage: "play.fill")
                                .font(AppTheme.Typeface.styled(.caption, .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Capsule(style: .continuous).fill(palette.accentColor))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 6, trailing: 20))

                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    LocalTrackGlassRow(
                        song: entry.song,
                        trailingText: LocalLibraryCatalog.relativePlayedText(ms: entry.lastPlayedMs),
                        isCurrent: player.currentSong?.videoId == entry.song.videoId,
                        accent: palette.accentColor,
                        isDark: isDark,
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk,
                        deleteTitle: arabic ? "حذف من السجل" : "Remove from History",
                        onDelete: {
                            removeEntry(entry.song.videoId)
                        },
                        onTap: {
                            Haptics.shared.play(.tap)
                            _ = player.play(entries.map(\.song), startAt: index, source: QueueSource(title: L10n.history, type: .history))
                        },
                        onMore: {
                            model.router.present(.songActions(entry.song))
                        }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            removeEntry(entry.song.videoId)
                        } label: {
                            Label(arabic ? "حذف" : "Delete", systemImage: "trash")
                        }
                    }
                }

                Color.clear
                    .frame(height: 110)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle(arabic ? "السجل" : L10n.history)
        .navigationBarTitleDisplayMode(.large)
        .refreshable { reload() }
        .task { reload() }
        .onChange(of: player.currentSong?.videoId) { _, _ in
            Task {
                try? await Task.sleep(for: .milliseconds(800))
                reload()
            }
        }
        .accessibilityIdentifier("screen.localHistory")
    }

    private func removeEntry(_ videoId: String) {
        Haptics.shared.play(.tap)
        LocalLibraryCatalog.hideFromHistory(videoId: videoId)
        withAnimation(.easeOut(duration: 0.22)) {
            entries.removeAll { $0.song.videoId == videoId }
        }
    }

    private func reload() {
        entries = LocalLibraryCatalog.recentHistory(model: model)
        loaded = true
    }
}

// MARK: - 2. Recently Added Screen (Likes + Playlists + Downloads + Followed Podcasts)

struct LocalRecentlyAddedScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    @State private var songs: [Song] = []
    @State private var selectedPodcast: PodcastShow?
    @State private var loaded = false

    private var arabic: Bool { LocalLibraryCatalog.isArabic() }
    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }

    var body: some View {
        let isDark = palette.prefersDarkChrome
        let primaryInk: Color = isDark ? .white : .primary
        let secondaryInk: Color = isDark ? Color.white.opacity(0.68) : .secondary
        let followedPodcasts = PodcastService.shared.followedShows

        List {
            if !followedPodcasts.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(arabic ? "بودكاستات أضفتها مؤخرًا" : "Recently Followed Podcasts")
                        .font(AppTheme.Typeface.styled(.headline, .bold))
                        .foregroundStyle(primaryInk)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(followedPodcasts) { show in
                                Button {
                                    Haptics.shared.play(.tap)
                                    selectedPodcast = show
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ArtworkImage(show.artworkURL, pixels: 260, cornerRadius: 16, placeholderSymbol: "mic.fill")
                                            .frame(width: 118, height: 118)
                                        Text(show.title)
                                            .font(AppTheme.Typeface.styled(.caption, .semibold))
                                            .foregroundStyle(primaryInk)
                                            .lineLimit(1)
                                            .frame(width: 118, alignment: .leading)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 14, trailing: 20))
            }

            if loaded && songs.isEmpty && followedPodcasts.isEmpty {
                localEmptyState(
                    symbol: "clock.badge.plus",
                    title: arabic ? "لا توجد إضافات حديثة بعد" : "Nothing recently added yet",
                    subtitle: arabic
                        ? "أضف أغاني للمفضلة أو لقوائمك أو تابع بودكاست وستظهر هنا فورًا بدون الحاجة لتنزيلها."
                        : "Like songs, save tracks to playlists, or follow podcasts and they will appear here.",
                    isDark: isDark
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if !songs.isEmpty {
                Text(arabic ? "أحدث الأغاني والمقاطع" : "Latest Tracks")
                    .font(AppTheme.Typeface.styled(.headline, .bold))
                    .foregroundStyle(primaryInk)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 6, trailing: 20))

                ForEach(Array(songs.enumerated()), id: \.element.videoId) { index, song in
                    LocalTrackGlassRow(
                        song: song,
                        trailingText: song.durationText ?? "",
                        isCurrent: player.currentSong?.videoId == song.videoId,
                        accent: palette.accentColor,
                        isDark: isDark,
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk,
                        deleteTitle: arabic ? "حذف من المضاف حديثًا" : "Remove from Recently Added",
                        onDelete: {
                            removeSong(song.videoId)
                        },
                        onTap: {
                            Haptics.shared.play(.tap)
                            _ = player.play(songs, startAt: index)
                        },
                        onMore: {
                            model.router.present(.songActions(song))
                        }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            removeSong(song.videoId)
                        } label: {
                            Label(arabic ? "حذف" : "Delete", systemImage: "trash")
                        }
                    }
                }

                Color.clear
                    .frame(height: 110)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle(arabic ? "المضاف حديثًا" : "Recently Added")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(item: $selectedPodcast) { show in
            PodcastShowDetailScreen(show: show)
        }
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func removeSong(_ videoId: String) {
        Haptics.shared.play(.tap)
        LocalLibraryCatalog.hideFromRecentlyAdded(videoId: videoId)
        withAnimation(.easeOut(duration: 0.22)) {
            songs.removeAll { $0.videoId == videoId }
        }
    }

    private func reload() async {
        let snap = await LocalLibraryCatalog.allLibrarySongs(model: model)
        songs = snap.addedOrder
        loaded = true
    }
}

// MARK: - 3. All Library Songs (Streamed + Likes + Playlists + History + Downloads)

struct LocalLibrarySongsScreen: View {
    var likedOnly: Bool = false

    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    @State private var songs: [Song] = []
    @State private var query = ""
    @State private var loaded = false

    private var arabic: Bool { LocalLibraryCatalog.isArabic() }
    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }

    private var filtered: [Song] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return songs }
        return songs.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed) || $0.artist.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        let isDark = palette.prefersDarkChrome
        let primaryInk: Color = isDark ? .white : .primary
        let secondaryInk: Color = isDark ? Color.white.opacity(0.68) : .secondary

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !songs.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(secondaryInk)
                        TextField(arabic ? "ابحث في مكتبتك..." : "Filter songs…", text: $query)
                            .font(AppTheme.Typeface.styled(.body, .regular))
                            .foregroundStyle(primaryInk)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isDark ? Color.white.opacity(0.10) : Color.white.opacity(0.54)))
                }

                if loaded && filtered.isEmpty {
                    localEmptyState(
                        symbol: likedOnly ? "heart" : "music.note",
                        title: likedOnly
                            ? (arabic ? "لا توجد أغاني في المفضلة بعد" : "No liked songs yet")
                            : (arabic ? "لا توجد أغاني في مكتبتك بعد" : "No songs in your library yet"),
                        subtitle: arabic
                            ? "اضغط إعجاب أو شغّل أي أغنية أو أضفها لقائمة تشغيل وستظهر هنا بدون ما تحتاج تنزّلها."
                            : "Like, play, or save songs to a playlist — no offline download required.",
                        isDark: isDark
                    )
                } else {
                    if !filtered.isEmpty {
                        HStack {
                            Text(arabic ? "\(filtered.count) أغنية" : "\(filtered.count) songs")
                                .font(AppTheme.Typeface.styled(.subheadline, .medium))
                                .foregroundStyle(secondaryInk)
                            Spacer()
                            Button {
                                Haptics.shared.play(.tap)
                                _ = player.play(filtered.shuffled(), startAt: 0)
                            } label: {
                                Label(arabic ? "عشوائي" : "Shuffle", systemImage: "shuffle")
                                    .font(AppTheme.Typeface.styled(.caption, .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Capsule(style: .continuous).fill(palette.accentColor))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 4)
                    }

                    ForEach(Array(filtered.enumerated()), id: \.element.videoId) { index, song in
                        LocalTrackGlassRow(
                            song: song,
                            trailingText: song.durationText ?? "",
                            isCurrent: player.currentSong?.videoId == song.videoId,
                            accent: palette.accentColor,
                            isDark: isDark,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk,
                            onTap: {
                                Haptics.shared.play(.tap)
                                _ = player.play(filtered, startAt: index)
                            },
                            onMore: {
                                model.router.present(.songActions(song))
                            }
                        )
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 120)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle(likedOnly ? L10n.likedMusic : L10n.songs)
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        let snap = await LocalLibraryCatalog.allLibrarySongs(model: model)
        songs = likedOnly ? snap.likedSongs : snap.songs
        loaded = true
    }
}

// MARK: - 4. Library Artists (No download requirement)

struct LocalLibraryArtistsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    @State private var artists: [LibraryArtistGroup] = []
    @State private var selectedArtist: LibraryArtistGroup?
    @State private var loaded = false

    private var arabic: Bool { LocalLibraryCatalog.isArabic() }
    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }

    var body: some View {
        let isDark = palette.prefersDarkChrome
        let primaryInk: Color = isDark ? .white : .primary
        let secondaryInk: Color = isDark ? Color.white.opacity(0.68) : .secondary

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if loaded && artists.isEmpty {
                    localEmptyState(
                        symbol: "music.mic",
                        title: arabic ? "لا يوجد فنانون بعد" : "No artists yet",
                        subtitle: arabic
                            ? "الفنانون الذين تستمع لهم أو تحفظ أغانيهم يظهرون هنا تلقائيًا بدون الحاجة للتنزيل."
                            : "Artists from songs you play, like, or save appear here automatically.",
                        isDark: isDark
                    )
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 16)], spacing: 20) {
                        ForEach(artists) { group in
                            Button {
                                Haptics.shared.play(.tap)
                                selectedArtist = group
                            } label: {
                                VStack(spacing: 8) {
                                    ArtworkImage(group.artworkURL, pixels: 320, cornerRadius: 90, placeholderSymbol: "music.mic")
                                        .frame(width: 126, height: 126)
                                        .clipShape(Circle())
                                        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)

                                    Text(group.name)
                                        .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                        .foregroundStyle(primaryInk)
                                        .lineLimit(1)

                                    Text(arabic ? "\(group.songs.count) أغنية" : "\(group.songs.count) songs")
                                        .font(AppTheme.Typeface.styled(.caption, .regular))
                                        .foregroundStyle(secondaryInk)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .fill(isDark ? Color.white.opacity(0.07) : Color.white.opacity(0.46))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 120)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle(L10n.artists)
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(item: $selectedArtist) { group in
            LocalGroupTracksScreen(title: group.name, subtitle: arabic ? "\(group.songs.count) أغنية" : "\(group.songs.count) songs", artworkURL: group.artworkURL, songs: group.songs)
        }
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        let snap = await LocalLibraryCatalog.allLibrarySongs(model: model)
        artists = LocalLibraryCatalog.groupArtists(from: snap.songs)
        loaded = true
    }
}

// MARK: - 5. Library Albums (No download requirement)

struct LocalLibraryAlbumsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    @State private var albums: [LibraryAlbumGroup] = []
    @State private var selectedAlbum: LibraryAlbumGroup?
    @State private var loaded = false

    private var arabic: Bool { LocalLibraryCatalog.isArabic() }
    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }

    var body: some View {
        let isDark = palette.prefersDarkChrome
        let primaryInk: Color = isDark ? .white : .primary
        let secondaryInk: Color = isDark ? Color.white.opacity(0.68) : .secondary

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if loaded && albums.isEmpty {
                    localEmptyState(
                        symbol: "square.stack",
                        title: arabic ? "لا توجد ألبومات بعد" : "No albums yet",
                        subtitle: arabic
                            ? "الألبومات من الأغاني التي تشغّلها أو تحفظها تظهر هنا تلقائيًا بدون الحاجة للتنزيل."
                            : "Albums from songs you play, like, or save appear here automatically.",
                        isDark: isDark
                    )
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 156, maximum: 210), spacing: 16)], spacing: 20) {
                        ForEach(albums) { group in
                            Button {
                                Haptics.shared.play(.tap)
                                selectedAlbum = group
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            ArtworkImage(group.artworkURL, pixels: 400, cornerRadius: 18, placeholderSymbol: "square.stack")
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)

                                    Text(group.title)
                                        .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                        .foregroundStyle(primaryInk)
                                        .lineLimit(1)

                                    Text(group.artist)
                                        .font(AppTheme.Typeface.styled(.caption, .regular))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(1)
                                }
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .fill(isDark ? Color.white.opacity(0.07) : Color.white.opacity(0.46))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 120)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle(L10n.albums)
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(item: $selectedAlbum) { group in
            LocalGroupTracksScreen(title: group.title, subtitle: group.artist, artworkURL: group.artworkURL, songs: group.songs)
        }
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        let snap = await LocalLibraryCatalog.allLibrarySongs(model: model)
        albums = LocalLibraryCatalog.groupAlbums(from: snap.songs)
        loaded = true
    }
}

// MARK: - Shared Components

private struct LocalGroupTracksScreen: View {
    let title: String
    let subtitle: String
    let artworkURL: String?
    let songs: [Song]

    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    private var palette: BackdropPalette { BackdropPalette.resolve(from: settings) }
    private var arabic: Bool { LocalLibraryCatalog.isArabic() }

    var body: some View {
        let isDark = palette.prefersDarkChrome
        let primaryInk: Color = isDark ? .white : .primary
        let secondaryInk: Color = isDark ? Color.white.opacity(0.68) : .secondary

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    ArtworkImage(artworkURL, pixels: 360, cornerRadius: 20, placeholderSymbol: "music.note")
                        .frame(width: 112, height: 112)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(AppTheme.Typeface.styled(.title3, .bold))
                            .foregroundStyle(primaryInk)
                        Text(subtitle)
                            .font(AppTheme.Typeface.styled(.subheadline, .regular))
                            .foregroundStyle(secondaryInk)
                        Button {
                            Haptics.shared.play(.tap)
                            _ = player.play(songs, startAt: 0)
                        } label: {
                            Label(arabic ? "تشغيل" : "Play", systemImage: "play.fill")
                                .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 8)
                                .background(Capsule(style: .continuous).fill(palette.accentColor))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    Spacer()
                }
                .padding(.bottom, 8)

                ForEach(Array(songs.enumerated()), id: \.element.videoId) { index, song in
                    LocalTrackGlassRow(
                        song: song,
                        trailingText: song.durationText ?? "",
                        isCurrent: player.currentSong?.videoId == song.videoId,
                        accent: palette.accentColor,
                        isDark: isDark,
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk,
                        onTap: {
                            Haptics.shared.play(.tap)
                            _ = player.play(songs, startAt: index)
                        },
                        onMore: {
                            model.router.present(.songActions(song))
                        }
                    )
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 120)
        }
        .background {
            HomeBackdropView(pose: .forStage(.libraryLight))
                .ignoresSafeArea()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LocalTrackGlassRow: View {
    let song: Song
    let trailingText: String
    let isCurrent: Bool
    let accent: Color
    let isDark: Bool
    let primaryInk: Color
    let secondaryInk: Color
    var deleteTitle: String? = nil
    var onDelete: (() -> Void)? = nil
    let onTap: () -> Void
    let onMore: () -> Void

    var body: some View {
        let arabic = LocalLibraryCatalog.isArabic()
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onTap) {
                    HStack(spacing: 12) {
                        ArtworkImage(song.thumbnailUrl, pixels: 140, cornerRadius: 12, placeholderSymbol: song.isPodcast ? "mic.fill" : "music.note")
                            .frame(width: 52, height: 52)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.title)
                                .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                .foregroundStyle(isCurrent ? accent : primaryInk)
                                .lineLimit(1)
                            Text(song.artist)
                                .font(AppTheme.Typeface.styled(.caption, .regular))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        if !trailingText.isEmpty {
                            Text(trailingText)
                                .font(AppTheme.Typeface.styled(.caption2, .medium))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let onDelete {
                    Menu {
                        Button(role: .destructive, action: onDelete) {
                            Label(deleteTitle ?? (arabic ? "حذف" : "Delete"), systemImage: "trash")
                        }
                        Button(action: onMore) {
                            Label(arabic ? "خيارات الأغنية" : "Song Options", systemImage: "ellipsis.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: onMore) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 10)

            // Official hairline divider matching DownloadsScreen (LocalMusicView.LocalRowDivider).
            Rectangle()
                .fill(Color(.separator).opacity(0.5))
                .frame(height: 0.5)
                .padding(.leading, 64)
        }
    }
}

@MainActor private func localEmptyState(symbol: String, title: String, subtitle: String, isDark: Bool) -> some View {
    VStack(spacing: 12) {
        Image(systemName: symbol)
            .font(.system(size: 40, weight: .light))
            .foregroundStyle(isDark ? Color.white.opacity(0.55) : Color.secondary)
        Text(title)
            .font(AppTheme.Typeface.styled(.headline, .bold))
            .foregroundStyle(isDark ? .white : .primary)
            .multilineTextAlignment(.center)
        Text(subtitle)
            .font(AppTheme.Typeface.styled(.subheadline, .regular))
            .foregroundStyle(isDark ? Color.white.opacity(0.68) : .secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 64)
}
