import BitChordCore
import Downloads
import SwiftUI

// MARK: - Always-Random Per-Launch Poster Sampler

/// Picks 15 random unique artwork URLs from across the entire app (library, history,
/// favorites, playlists, home shelves, and downloads). Re-shuffles on every app launch.
enum DownloadsCollageSampler {
    static let slotCount = 15
    private static let launchSeed: UInt64 = UInt64.random(in: 1...UInt64.max)

    static func sampleRandom(from rawPool: [String], salt: UInt64 = 0) -> [String?] {
        let unique = uniqueNonEmpty(rawPool)
        guard !unique.isEmpty else {
            return Array(repeating: nil, count: slotCount)
        }
        let shuffled = seededShuffle(unique, seed: launchSeed ^ salt)
        var out: [String?] = Array(shuffled.prefix(slotCount)).map { Optional($0) }
        // If the entire app currently has fewer than 15 cached posters, softly cycle them so all 15 slots stay rich.
        var cycle = 0
        while out.count < slotCount {
            out.append(shuffled[cycle % shuffled.count])
            cycle += 1
        }
        return out
    }

    private static func uniqueNonEmpty(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in items {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }

    private static func seededShuffle(_ items: [String], seed: UInt64) -> [String] {
        guard items.count > 1 else { return items }
        var arr = items
        var state = seed == 0 ? 0x517C_C1B7_2722_0A95 : seed
        for i in stride(from: arr.count - 1, through: 1, by: -1) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let j = Int((state >> 33) % UInt64(i + 1))
            if i != j { arr.swapAt(i, j) }
        }
        return arr
    }
}

// MARK: - HBO Max–style 15-Card Tilted Fading Collage (Left Edge → Dissolves Toward Center)

struct DownloadsHeroCollage: View {
    let urls: [String?]
    let tab: LocalMusicState.Tab

    private let tileSide: CGFloat = 86
    private let tileSpacing: CGFloat = 9

    private var tileFallbackPalette: [Color] {
        [
            Color(red: 0.56, green: 0.36, blue: 0.48),
            Color(red: 0.38, green: 0.42, blue: 0.58),
            Color(red: 0.62, green: 0.44, blue: 0.46),
        ]
    }

    var body: some View {
        let filled = paddedURLs
        HStack(spacing: tileSpacing) {
            collageColumn(indices: [0, 5, 10], urls: filled, yOffset: -20)
            collageColumn(indices: [1, 6, 11], urls: filled, yOffset: 10)
            collageColumn(indices: [2, 7, 12], urls: filled, yOffset: -14)
            collageColumn(indices: [3, 8, 13], urls: filled, yOffset: 14)
            collageColumn(indices: [4, 9, 14], urls: filled, yOffset: -10)
        }
        .rotationEffect(.degrees(-16))
        .offset(x: -22, y: -12)
        .frame(width: 495, height: 320, alignment: .leading)
        .clipped()
        .mask(horizontalFadeMask)
        .allowsHitTesting(false)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var paddedURLs: [String?] {
        var out = Array(urls.prefix(DownloadsCollageSampler.slotCount))
        while out.count < DownloadsCollageSampler.slotCount {
            out.append(nil)
        }
        return out
    }

    private func collageColumn(indices: [Int], urls: [String?], yOffset: CGFloat) -> some View {
        VStack(spacing: tileSpacing) {
            ForEach(indices, id: \.self) { idx in
                collageTile(url: urls[idx], index: idx)
            }
        }
        .offset(y: yOffset)
    }

    private func collageTile(url: String?, index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack {
            if let url, !url.isEmpty {
                ArtworkImage(url, pixels: 300, cornerRadius: 14, placeholderSymbol: "music.note")
                    .frame(width: tileSide, height: tileSide)
            } else {
                let colors = tileFallbackPalette
                LinearGradient(
                    colors: [
                        colors[index % colors.count].opacity(0.85),
                        colors[(index + 1) % colors.count].opacity(0.55),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                }
            }
        }
        .frame(width: tileSide, height: tileSide)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7)
        )
        .shadow(color: .black.opacity(0.20), radius: 9, x: 2, y: 5)
    }

    /// Vivid across leftmost columns, smoothly fading through the last 2–3 columns near center.
    private var horizontalFadeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(1.0), location: 0.0),
                .init(color: .white.opacity(0.95), location: 0.34),
                .init(color: .white.opacity(0.62), location: 0.56),
                .init(color: .white.opacity(0.22), location: 0.76),
                .init(color: .clear, location: 0.96),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

// MARK: - Luxury Right-Side Vertical Tab Cards (Bottom-to-Top: 1=التنزيلات, 2=الفنانون, 3=الألبومات)

struct DownloadsVerticalTabRail: View {
    let tabs: [LocalMusicState.Tab]
    let selection: LocalMusicState.Tab
    var counts: [LocalMusicState.Tab: Int] = [:]
    let onSelect: (LocalMusicState.Tab) -> Void

    @Environment(AppSettings.self) private var settings

    /// Ordered top-to-bottom so visually: bottom = 1 (التنزيلات), middle = 2 (الفنانون), top = 3 (الألبومات).
    private var orderedTopToBottom: [LocalMusicState.Tab] {
        let base: [LocalMusicState.Tab] = [.albums, .artists, .songs]
        return base.filter { tabs.contains($0) }
    }

    private func label(for tab: LocalMusicState.Tab) -> String {
        let arabic = LanguageBundle.locale.language.languageCode?.identifier == "ar"
        switch tab {
        case .songs: return arabic ? "التنزيلات" : tab.title
        case .artists: return tab.title
        case .albums: return tab.title
        default: return tab.title
        }
    }

    private func countSubtitle(for tab: LocalMusicState.Tab) -> String? {
        guard let count = counts[tab], count > 0 else { return nil }
        let arabic = LanguageBundle.locale.language.languageCode?.identifier == "ar"
        switch tab {
        case .songs: return arabic ? "\(count) أغنية" : "\(count) songs"
        case .artists: return arabic ? "\(count) فنان" : "\(count) artists"
        case .albums: return arabic ? "\(count) ألبوم" : "\(count) albums"
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 11) {
            ForEach(orderedTopToBottom) { tab in
                tabCard(tab)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func tabCard(_ tab: LocalMusicState.Tab) -> some View {
        let active = tab == selection
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let palette = BackdropPalette.resolve(from: settings)

        return Button {
            if tab != selection { Haptics.shared.play(.select) }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                onSelect(tab)
            }
        } label: {
            HStack(spacing: 12) {
                if active {
                    Capsule()
                        .fill(palette.accentColor)
                        .frame(width: 4, height: 24)
                }

                VStack(alignment: .trailing, spacing: 2) {
                    Text(label(for: tab))
                        .font(.system(size: 16.5, weight: active ? .bold : .semibold))
                        .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.76))
                        .lineLimit(1)
                    if let sub = countSubtitle(for: tab) {
                        Text(sub)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(active ? Color.primary.opacity(0.68) : Color.primary.opacity(0.48))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)

                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(active ? palette.accentColor.opacity(0.24) : Color.primary.opacity(0.08))
                        .frame(width: 38, height: 38)
                    Image(systemName: tab.symbol)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(active ? palette.accentColor : Color.primary.opacity(0.70))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(width: 210, height: 60, alignment: .trailing)
            .background {
                if active {
                    shape.fill(Color.white.opacity(palette.prefersDarkChrome ? 0.14 : 0.44))
                }
            }
            .liquidGlassSurface(
                in: shape,
                interactive: true,
                tint: active ? palette.accentColor.opacity(0.14) : Color.white.opacity(palette.prefersDarkChrome ? 0.04 : 0.14),
                reduceBlur: settings.reduceDynamicBlur
            )
            .overlay(
                shape.strokeBorder(
                    active ? Color.white.opacity(palette.prefersDarkChrome ? 0.42 : 0.78) : Color.white.opacity(palette.prefersDarkChrome ? 0.14 : 0.34),
                    lineWidth: active ? 1.15 : 0.7
                )
            )
            .shadow(color: .black.opacity(active ? 0.14 : 0.06), radius: active ? 14 : 6, y: active ? 6 : 3)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .accessibilityIdentifier("downloads.tab.\(tab)")
    }
}
