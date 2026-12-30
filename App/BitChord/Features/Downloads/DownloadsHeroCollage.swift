import BitChordCore
import Downloads
import SwiftUI

// MARK: - Deterministic Per-Launch Random Sampler

/// Samples exactly 9 poster URLs for the Downloads tilted collage matching Aziz's rule:
/// - `primary.count > 9`: shuffle strictly among `primary` (no fallback images mixed in).
/// - `primary.count == 9`: show all 9 exact `primary` images (no swapping).
/// - `primary.count < 9`: keep every `primary` image and fill ONLY the missing slots randomly
///   from `fallback` artwork (library, history, playlists). Re-randomizes once per app launch.
enum DownloadsCollageSampler {
    static let slotCount = 9
    private static let launchSeed: UInt64 = UInt64.random(in: 1...UInt64.max)

    static func sample(primary rawPrimary: [String], fallback rawFallback: [String], salt: UInt64) -> [String?] {
        let primary = uniqueNonEmpty(rawPrimary)
        if primary.count > slotCount {
            let shuffled = seededShuffle(primary, seed: launchSeed ^ salt)
            return Array(shuffled.prefix(slotCount)).map { Optional($0) }
        }
        if primary.count == slotCount {
            return primary.map { Optional($0) }
        }
        // Fewer than 9: keep ALL user items, fill ONLY the missing slots from fallback pool.
        let primarySet = Set(primary)
        let extras = uniqueNonEmpty(rawFallback).filter { !primarySet.contains($0) }
        let shuffledExtras = seededShuffle(extras, seed: launchSeed ^ salt ^ 0x9E37_79B9_7F4A_7C15)
        let needed = slotCount - primary.count
        var result: [String?] = primary.map { Optional($0) }
        for url in shuffledExtras.prefix(needed) {
            result.append(url)
        }
        while result.count < slotCount {
            result.append(nil)
        }
        return result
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

// MARK: - HBO Max–style Tilted Multi-Card Fading Collage (Left Edge → Fades Toward Center)

struct DownloadsHeroCollage: View {
    let urls: [String?]
    let tab: LocalMusicState.Tab

    private var tileFallbackPalette: [Color] {
        switch tab {
        case .songs:
            return [
                Color(red: 0.56, green: 0.36, blue: 0.48),
                Color(red: 0.38, green: 0.42, blue: 0.58),
                Color(red: 0.62, green: 0.44, blue: 0.46),
            ]
        case .artists:
            return [
                Color(red: 0.42, green: 0.34, blue: 0.54),
                Color(red: 0.52, green: 0.40, blue: 0.52),
                Color(red: 0.34, green: 0.44, blue: 0.54),
            ]
        default:
            return [
                Color(red: 0.48, green: 0.38, blue: 0.52),
                Color(red: 0.58, green: 0.42, blue: 0.44),
                Color(red: 0.36, green: 0.40, blue: 0.56),
            ]
        }
    }

    var body: some View {
        let filled = paddedURLs
        HStack(spacing: 10) {
            collageColumn(indices: [0, 3, 6], urls: filled, yOffset: -18)
            collageColumn(indices: [1, 4, 7], urls: filled, yOffset: 10)
            collageColumn(indices: [2, 5, 8], urls: filled, yOffset: -12)
        }
        .rotationEffect(.degrees(-16))
        .offset(x: -18, y: -10)
        .frame(width: 390, height: 290, alignment: .leading)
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
        VStack(spacing: 10) {
            ForEach(indices, id: \.self) { idx in
                collageTile(url: urls[idx], index: idx)
            }
        }
        .offset(y: yOffset)
    }

    private func collageTile(url: String?, index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return ZStack {
            if let url, !url.isEmpty {
                ArtworkImage(url, pixels: 320, cornerRadius: 15, placeholderSymbol: tileSymbol)
                    .frame(width: 96, height: 96)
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
                    Image(systemName: tileSymbol)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                }
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
        )
        .shadow(color: .black.opacity(0.22), radius: 10, x: 2, y: 5)
    }

    private var tileSymbol: String {
        switch tab {
        case .artists: return "music.mic"
        case .albums: return "square.stack.fill"
        default: return "music.note"
        }
    }

    /// Vivid on far left, smoothly dissolving across the last 2–3 cards toward the center.
    private var horizontalFadeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(1.0), location: 0.0),
                .init(color: .white.opacity(0.95), location: 0.36),
                .init(color: .white.opacity(0.58), location: 0.60),
                .init(color: .white.opacity(0.18), location: 0.80),
                .init(color: .clear, location: 0.98),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

// MARK: - Right-Side Vertical Tab Rail (Bottom-to-Top: 1=التنزيلات, 2=الفنانون, 3=الألبومات)

struct DownloadsVerticalTabRail: View {
    let tabs: [LocalMusicState.Tab]
    let selection: LocalMusicState.Tab
    let onSelect: (LocalMusicState.Tab) -> Void

    @Environment(AppSettings.self) private var settings

    /// Ordered top-to-bottom so visually: bottom = 1 (Songs/Downloads), middle = 2 (Artists), top = 3 (Albums).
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

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(orderedTopToBottom) { tab in
                tabPill(tab)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func tabPill(_ tab: LocalMusicState.Tab) -> some View {
        let active = tab == selection
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            if tab != selection { Haptics.shared.play(.select) }
            withAnimation(.snappy(duration: 0.25)) {
                onSelect(tab)
            }
        } label: {
            HStack(spacing: 8) {
                Text(label(for: tab))
                    .font(.subheadline.weight(active ? .bold : .semibold))
                    .lineLimit(1)
                Image(systemName: tab.symbol)
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.68))
            .padding(.horizontal, 16)
            .frame(minWidth: 134, minHeight: 42, alignment: .trailing)
            .background {
                if active {
                    shape.fill(Color.primary.opacity(0.14))
                }
            }
            .liquidGlassSurface(
                in: shape,
                interactive: true,
                tint: active ? Color.white.opacity(0.32) : Color.clear,
                reduceBlur: settings.reduceDynamicBlur
            )
            .overlay(
                shape.strokeBorder(
                    active ? Color.white.opacity(0.55) : Color.white.opacity(0.16),
                    lineWidth: active ? 1.0 : 0.6
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .accessibilityIdentifier("downloads.tab.\(tab)")
    }
}
