import BitChordCore
import SwiftUI
import Theming

/// Dedicated Playlists hub matching apple-music-rust's `playlists.rs`:
/// Clean page title ("قوائم التشغيل"), "من إنشائك" section, and a responsive square card grid
/// with "+ New Playlist" as the first tile followed by every created local/account playlist.
/// Uses the active shared `HomeBackdropView` without altering theme colors.
struct LocalPlaylistsHubScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @State private var playlistToDelete: LocalPlaylistStore.LocalPlaylist?

    private var store: CollectionsStore { CollectionsStore.shared(for: model) }
    private var isArabic: Bool {
        LanguageBundle.locale.language.languageCode?.identifier == "ar"
    }
    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    private var columns: [GridItem] {
        let count = isPad ? 4 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .top), count: count)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.playlists)
                        .font(.system(size: isPad ? 34 : 28, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(isArabic ? "من إنشائك" : "Created by You")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, isPad ? 68 : 12)

                LazyVGrid(columns: columns, spacing: 22) {
                    newPlaylistCard

                    ForEach(store.service.localPlaylists) { playlist in
                        localPlaylistCard(playlist)
                    }
                }

                if store.service.isSignedIn {
                    let accountPlaylists = store.playlists.filter { store.playlistOwned[$0.browseId] != false }
                    if !accountPlaylists.isEmpty {
                        Text("YouTube Music")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 12)

                        LazyVGrid(columns: columns, spacing: 22) {
                            ForEach(accountPlaylists) { playlist in
                                accountPlaylistCard(playlist)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .confirmationDialog(
            isArabic ? "حذف قائمة التشغيل؟" : "Delete playlist?",
            isPresented: Binding(
                get: { playlistToDelete != nil },
                set: { if !$0 { playlistToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = playlistToDelete {
                Button(L10n.delete, role: .destructive) {
                    try? model.localPlaylists.deletePlaylist(target.browseId)
                    if settings.pinnedPlaylists.contains(target.browseId) {
                        _ = settings.togglePinnedPlaylist(target.browseId)
                    }
                    playlistToDelete = nil
                }
            }
            Button(L10n.cancel, role: .cancel) { playlistToDelete = nil }
        }
    }

    private var newPlaylistCard: some View {
        Button {
            Haptics.shared.play(.tap)
            model.router.present(.playlistPicker([]))
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
                    VStack(spacing: 8) {
                        Image(systemName: AppSymbol.plus)
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.primary.opacity(0.85))
                        Text(L10n.newPlaylist)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary.opacity(0.88))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 10)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)

                Text(L10n.newPlaylist)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(isArabic ? "ابدأ قائمة جديدة" : "Start a new list")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("playlists.newCard")
    }

    private func localPlaylistCard(_ playlist: LocalPlaylistStore.LocalPlaylist) -> some View {
        let isPinned = settings.pinnedPlaylists.contains(playlist.browseId)
        let mosaic = uniqueCovers(for: playlist)

        return Button {
            Haptics.shared.play(.tap)
            model.router.open(.playlist(
                browseId: playlist.browseId,
                seed: BrowseItem(
                    browseId: playlist.browseId,
                    title: playlist.title,
                    subtitle: L10n.songCountPlural(playlist.songs.count),
                    thumbnailUrl: playlist.thumbnailUrl ?? mosaic.first,
                    type: .playlist
                )
            ))
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                    if let custom = playlist.thumbnailUrl, custom.hasPrefix("file://") {
                        ArtworkImage(custom, pixels: ArtworkSize.card, cornerRadius: 14)
                    } else if mosaic.count >= 4 {
                        VStack(spacing: 0) {
                            HStack(spacing: 0) {
                                ArtworkImage(mosaic[0], pixels: ArtworkSize.row, cornerRadius: 0)
                                ArtworkImage(mosaic[1], pixels: ArtworkSize.row, cornerRadius: 0)
                            }
                            HStack(spacing: 0) {
                                ArtworkImage(mosaic[2], pixels: ArtworkSize.row, cornerRadius: 0)
                                ArtworkImage(mosaic[3], pixels: ArtworkSize.row, cornerRadius: 0)
                            }
                        }
                    } else if let first = playlist.thumbnailUrl ?? mosaic.first {
                        ArtworkImage(first, pixels: ArtworkSize.card, cornerRadius: 14)
                    } else {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 38, weight: .light))
                            .foregroundStyle(.secondary)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 10, y: 5)

                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(L10n.songCountPlural(playlist.songs.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                let nowPinned = settings.togglePinnedPlaylist(playlist.browseId)
                if !nowPinned && !isPinned {
                    model.player.notice = QueueNotice(message: L10n.pinnedPlaylistLimit(AppSettings.maxPinnedPlaylists), symbol: AppSymbol.pin)
                }
            } label: {
                Label(
                    isPinned ? (isArabic ? "إزالة التثبيت" : "Unpin") : (isArabic ? "تثبيت في القائمة" : "Pin to Sidebar"),
                    systemImage: isPinned ? "pin.slash" : "pin"
                )
            }
            Button(role: .destructive) {
                playlistToDelete = playlist
            } label: {
                Label(L10n.delete, systemImage: "trash")
            }
        }
    }

    private func accountPlaylistCard(_ playlist: UserPlaylist) -> some View {
        Button {
            Haptics.shared.play(.tap)
            model.router.open(.playlist(
                browseId: playlist.browseId,
                seed: BrowseItem(
                    browseId: playlist.browseId,
                    title: playlist.title,
                    subtitle: playlist.subtitle,
                    thumbnailUrl: playlist.thumbnailUrl,
                    type: .playlist
                )
            ))
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ArtworkImage(playlist.thumbnailUrl, pixels: ArtworkSize.card, cornerRadius: 14)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !playlist.subtitle.isEmpty {
                        Text(playlist.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func uniqueCovers(for playlist: LocalPlaylistStore.LocalPlaylist) -> [String] {
        var seen = Set<String>()
        var urls: [String] = []
        for song in playlist.songs {
            guard let url = song.thumbnailUrl, !url.isEmpty, seen.insert(url).inserted else { continue }
            urls.append(url)
            if urls.count == 4 { break }
        }
        return urls
    }
}
