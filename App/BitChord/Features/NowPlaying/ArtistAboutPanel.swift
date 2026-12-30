import BitChordCore
import InnerTube
import SwiftUI

// MARK: - Data Loader (works 100% signed out using InnerTube artistPage + search fallback)

@MainActor
@Observable
final class ArtistAboutLoader {
    private(set) var loadedKey: String = ""
    private(set) var isLoading = false
    private(set) var page: ArtistPage?
    private(set) var resolvedArtistName: String = ""

    private var cache: [String: ArtistPage] = [:]

    func loadIfNeeded(for song: Song, repository: YTMusicRepository) async {
        let primaryName = song.artist
            .components(separatedBy: CharacterSet(charactersIn: "·,&،"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !song.isPodcast, !primaryName.isEmpty else {
            loadedKey = song.videoId
            page = nil
            resolvedArtistName = primaryName
            return
        }
        let key = song.artistId ?? primaryName.lowercased()
        resolvedArtistName = primaryName
        if let cached = cache[key] {
            loadedKey = key
            page = cached
            return
        }
        guard loadedKey != key || page == nil else { return }
        loadedKey = key
        isLoading = true
        defer { isLoading = false }

        do {
            let browseId: String?
            if let existing = song.artistId, existing.hasPrefix("UC") {
                browseId = existing
            } else if let firstArtist = song.artists.first(where: { ($0.browseId ?? "").hasPrefix("UC") })?.browseId {
                browseId = firstArtist
            } else {
                let hits = try await repository.search(query: primaryName, filter: .artists)
                browseId = hits.compactMap { result -> String? in
                    if case .browse(let item) = result, item.type == .artist {
                        return item.browseId
                    }
                    return nil
                }.first
            }

            guard let browseId, !Task.isCancelled else { return }
            let fetched = try await repository.artistPage(browseId: browseId)
            guard !Task.isCancelled else { return }
            cache[key] = fetched
            if loadedKey == key {
                page = fetched
            }
        } catch {
            if !Task.isCancelled && loadedKey == key {
                page = nil
            }
        }
    }
}

// MARK: - Subtle bottom peek strip resting beneath PlayerActions (matches Aziz's red-line zone)

struct ArtistAboutPeekStrip: View {
    let artistName: String
    let isArabic: Bool
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.68))

                Text(isArabic ? "نبذة عن \(artistName)" : "About \(artistName)")
                    .font(AppTheme.Typeface.styled(.system(size: 13), .semibold))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(1)

                Spacer(minLength: 0)

                Text(isArabic ? "اسحب للأعلى" : "Swipe up")
                    .font(AppTheme.Typeface.styled(.system(size: 11.5), .medium))
                    .foregroundStyle(.white.opacity(0.46))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                UnevenRoundedRectangle(
                    topLeadingRadius: 18,
                    bottomLeadingRadius: 10,
                    bottomTrailingRadius: 10,
                    topTrailingRadius: 18,
                    style: .continuous
                )
                .fill(Color.white.opacity(0.10))
            )
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 18,
                    bottomLeadingRadius: 10,
                    bottomTrailingRadius: 10,
                    topTrailingRadius: 18,
                    style: .continuous
                )
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nowPlaying.artistPeek")
    }
}

// MARK: - Left-column Spotify-style swipe-up Artist Bio & Discovery Cards

struct ArtistAboutDrawerView: View {
    let song: Song
    let loader: ArtistAboutLoader
    let isArabic: Bool
    let onShowFullBio: () -> Void
    let onClose: () -> Void
    var onHeaderDragChanged: ((CGFloat) -> Void)? = nil
    var onHeaderDragEnded: ((CGFloat, CGFloat) -> Void)? = nil

    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app

    var body: some View {
        let page = loader.page
        let artistName = page?.name ?? (loader.resolvedArtistName.isEmpty ? song.artist : loader.resolvedArtistName)
        let listenerText = page?.monthlyListenerCount ?? page?.subscriberCountText

        VStack(spacing: 0) {
            // Sticky interactive grab bar (1:1 finger tracking downward back to player!)
            HStack {
                Button(action: onClose) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .bold))
                        Text(isArabic ? "العودة للمشغّل" : "Back to Player")
                            .font(AppTheme.Typeface.styled(.system(size: 13), .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.90))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule(style: .continuous).fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)

                Spacer()

                Capsule()
                    .fill(Color.white.opacity(0.42))
                    .frame(width: 44, height: 5)

                Spacer()
                Color.clear.frame(width: 36, height: 1)
            }
            .padding(.top, 2)
            .padding(.bottom, 10)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        onHeaderDragChanged?(value.translation.height)
                    }
                    .onEnded { value in
                        onHeaderDragEnded?(value.translation.height, value.predictedEndTranslation.height)
                    }
            )

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {

                // About the Artist card (Spotify style)
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.28)
                            .frame(height: 175)
                            .overlay {
                                ArtworkImage(page?.thumbnailUrl ?? song.thumbnailUrl, pixels: 600, cornerRadius: 0, placeholderSymbol: "music.mic")
                                    .scaledToFill()
                            }
                            .clipped()

                        LinearGradient(
                            colors: [.black.opacity(0.45), .clear, .black.opacity(0.68)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 175)

                        Text(isArabic ? "نبذة عن الفنان" : "About the artist")
                            .font(AppTheme.Typeface.styled(.system(size: 15), .bold))
                            .foregroundStyle(.white)
                            .padding(14)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(artistName)
                                .font(AppTheme.Typeface.styled(.system(size: 20), .bold))
                                .foregroundStyle(.white)
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.cyan.opacity(0.9))
                        }

                        if let listenerText, !listenerText.isEmpty {
                            Text(listenerText)
                                .font(AppTheme.Typeface.styled(.system(size: 13.5), .medium))
                                .foregroundStyle(.white.opacity(0.72))
                        }

                        if loader.isLoading && page == nil {
                            HStack(spacing: 8) {
                                ProgressView().tint(.white).controlSize(.small)
                                Text(isArabic ? "جاري جلب معلومات الفنان..." : "Loading artist details…")
                                    .font(AppTheme.Typeface.styled(.caption, .regular))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                            .padding(.top, 4)
                        } else if let desc = page?.description, !desc.isEmpty {
                            Text(desc)
                                .font(AppTheme.Typeface.styled(.system(size: 13.5), .regular))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(3)
                                .lineSpacing(3)
                        }

                        Button(action: onShowFullBio) {
                            Text(isArabic ? "عرض المزيد" : "Show more")
                                .font(AppTheme.Typeface.styled(.system(size: 13.5), .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Capsule(style: .continuous).fill(.white))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                        .accessibilityIdentifier("nowPlaying.artistShowMore")
                    }
                    .padding(16)
                }
                .background(Color.white.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
                )

                // Top songs / discover more from this artist
                if let topSongs = page?.songs, !topSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(isArabic ? "اكتشف محتوى أكثر من \(artistName)" : "More from \(artistName)")
                            .font(AppTheme.Typeface.styled(.system(size: 15.5), .bold))
                            .foregroundStyle(.white)

                        ForEach(Array(topSongs.prefix(5).enumerated()), id: \.element.videoId) { idx, track in
                            Button {
                                Haptics.shared.play(.tap)
                                _ = player.play(topSongs, startAt: idx)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(track.thumbnailUrl, pixels: 120, cornerRadius: 10, placeholderSymbol: "music.note")
                                        .frame(width: 44, height: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.title)
                                            .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                            .foregroundStyle(player.currentSong?.videoId == track.videoId ? .cyan : .white)
                                            .lineLimit(1)
                                        Text(track.albumName ?? track.artist)
                                            .font(AppTheme.Typeface.styled(.caption, .regular))
                                            .foregroundStyle(.white.opacity(0.62))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.7)
                    )
                }

                // Track Credits card
                VStack(alignment: .leading, spacing: 10) {
                    Text(isArabic ? "لائحة الشكر والتفاصيل" : "Credits")
                        .font(AppTheme.Typeface.styled(.system(size: 15.5), .bold))
                        .foregroundStyle(.white)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(artistName)
                                .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                .foregroundStyle(.white)
                            Text(isArabic ? "الفنان الرئيسي" : "Main Artist")
                                .font(AppTheme.Typeface.styled(.caption, .regular))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                        Spacer()
                        if let album = song.albumName, !album.isEmpty {
                            Text(album)
                                .font(AppTheme.Typeface.styled(.caption, .medium))
                                .foregroundStyle(.white.opacity(0.70))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(16)
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.7)
                )
            }
                .padding(.bottom, 18)
            }
        }
        .task(id: song.videoId) {
            await loader.loadIfNeeded(for: song, repository: app.repository)
        }
    }
}

// MARK: - Right-Column Full Artist Bio Pane (replaces Lyrics on iPad when tapping "عرض المزيد")

struct ArtistAboutDetailPane: View {
    let song: Song
    let loader: ArtistAboutLoader
    let isArabic: Bool
    let onClose: () -> Void

    @Environment(PlayerController.self) private var player

    var body: some View {
        let page = loader.page
        let artistName = page?.name ?? (loader.resolvedArtistName.isEmpty ? song.artist : loader.resolvedArtistName)
        let listenerText = page?.monthlyListenerCount ?? page?.subscriberCountText

        VStack(alignment: .leading, spacing: 0) {
            // Sticky top bar
            HStack {
                Text(artistName)
                    .font(AppTheme.Typeface.styled(.system(size: 18), .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.close)
            }
            .padding(.bottom, 14)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    // Large editorial portrait
                    ArtworkImage(page?.thumbnailUrl ?? song.thumbnailUrl, pixels: 800, cornerRadius: 22, placeholderSymbol: "music.mic")
                        .frame(maxWidth: .infinity)
                        .frame(height: 280)
                        .clipped()
                        .shadow(color: .black.opacity(0.32), radius: 18, y: 8)

                    // Big stats line (matching Spotify photo-5 style)
                    if let listenerText, !listenerText.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(listenerText)
                                .font(AppTheme.Typeface.styled(.system(size: 30), .bold))
                                .foregroundStyle(.white)
                            Text(isArabic ? "مستمع / مشترك عبر YouTube Music" : "Listeners / Subscribers")
                                .font(AppTheme.Typeface.styled(.subheadline, .medium))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }

                    // Full bio text
                    if let desc = page?.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(isArabic ? "السيرة الفنية" : "Biography")
                                .font(AppTheme.Typeface.styled(.headline, .bold))
                                .foregroundStyle(.white)
                            Text(desc)
                                .font(AppTheme.Typeface.styled(.system(size: 16), .regular))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineSpacing(6)
                        }
                    } else if loader.isLoading {
                        HStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text(isArabic ? "جاري تحميل النبذة الكاملة..." : "Loading full biography…")
                                .font(AppTheme.Typeface.styled(.subheadline, .regular))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                        .padding(.vertical, 20)
                    } else {
                        Text(isArabic ? "لا يتوفر وصف مفصّل لهذا الفنان حاليًا." : "No detailed biography available for this artist right now.")
                            .font(AppTheme.Typeface.styled(.subheadline, .regular))
                            .foregroundStyle(.white.opacity(0.65))
                    }

                    // Related / Discography shelves
                    if let sections = page?.sections, !sections.isEmpty {
                        ForEach(sections.prefix(3), id: \.title) { shelf in
                            if !shelf.items.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(shelf.title)
                                        .font(AppTheme.Typeface.styled(.headline, .bold))
                                        .foregroundStyle(.white)

                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(alignment: .top, spacing: 12) {
                                            ForEach(Array(shelf.items.prefix(8).enumerated()), id: \.offset) { _, item in
                                                Button {
                                                    if let vid = item.videoId, !vid.isEmpty {
                                                        let s = Song(videoId: vid, title: item.title, artist: item.subtitle, thumbnailUrl: item.thumbnailUrl)
                                                        _ = player.play([s], startAt: 0)
                                                    }
                                                } label: {
                                                    VStack(alignment: .leading, spacing: 6) {
                                                        ArtworkImage(item.thumbnailUrl, pixels: 240, cornerRadius: 14, placeholderSymbol: "music.note")
                                                            .frame(width: 112, height: 112)
                                                        Text(item.title)
                                                            .font(AppTheme.Typeface.styled(.caption, .semibold))
                                                            .foregroundStyle(.white)
                                                            .lineLimit(1)
                                                            .frame(width: 112, alignment: .leading)
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 32)
            }
        }
        .padding(.vertical, 12)
    }
}
