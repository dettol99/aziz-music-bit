import BitChordCore
import Downloads
import SwiftUI

// MARK: - Distinct Per-Tab & Per-Visit Random Poster Sampler

/// Picks 15 random artwork URLs from across the app.
/// Each tab (`التنزيلات` / `الفنانون` / `الألبومات`) gets its own distinct random selection
/// via a unique tab `salt`, and `sessionSeed` refreshes every time the view is entered or the app relaunches.
enum DownloadsCollageSampler {
    static let slotCount = 15

    static func sampleRandom(from rawPool: [String], salt: UInt64, sessionSeed: UInt64) -> [String?] {
        let unique = uniqueNonEmpty(rawPool)
        guard !unique.isEmpty else {
            return Array(repeating: nil, count: slotCount)
        }
        let shuffled = seededShuffle(unique, seed: sessionSeed ^ salt)
        var out: [String?] = Array(shuffled.prefix(slotCount)).map { Optional($0) }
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
        .offset(x: -22, y: -14)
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

// MARK: - Unified Translucent Glass Tab Dock (Completely New Look, Same Spacious Footprint)
// Bottom-to-Top: 1=التنزيلات (bottom), 2=الفنانون (middle), 3=الألبومات (top)

struct DownloadsVerticalTabRail: View {
    let tabs: [LocalMusicState.Tab]
    let selection: LocalMusicState.Tab
    var counts: [LocalMusicState.Tab: Int] = [:]
    let onSelect: (LocalMusicState.Tab) -> Void

    @Environment(AppSettings.self) private var settings
    @Namespace private var activePillNS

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

    var body: some View {
        let palette = BackdropPalette.resolve(from: settings)
        let dark = palette.prefersDarkChrome
        let dockShape = RoundedRectangle(cornerRadius: 26, style: .continuous)

        VStack(spacing: 0) {
            ForEach(Array(orderedTopToBottom.enumerated()), id: \.element.id) { idx, tab in
                dockRow(tab, palette: palette, dark: dark)
                if idx < orderedTopToBottom.count - 1 {
                    Rectangle()
                        .fill(Color.primary.opacity(dark ? 0.10 : 0.08))
                        .frame(height: 0.6)
                        .padding(.horizontal, 18)
                        .opacity(selection == tab || selection == orderedTopToBottom[idx + 1] ? 0 : 1)
                }
            }
        }
        .padding(7)
        .frame(width: 222)
        .background {
            dockShape
                .fill(dark ? Color.black.opacity(0.30) : Color.black.opacity(0.055))
        }
        .liquidGlassSurface(
            in: dockShape,
            interactive: false,
            tint: dark ? Color.white.opacity(0.06) : Color.white.opacity(0.14),
            reduceBlur: settings.reduceDynamicBlur
        )
        .overlay(
            dockShape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(dark ? 0.28 : 0.56),
                        Color.white.opacity(dark ? 0.06 : 0.14),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.9
            )
        )
        .shadow(color: .black.opacity(dark ? 0.30 : 0.08), radius: 20, y: 10)
        .accessibilityElement(children: .contain)
    }

    private func dockRow(_ tab: LocalMusicState.Tab, palette: BackdropPalette, dark: Bool) -> some View {
        let active = tab == selection
        let pillShape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        let count = counts[tab] ?? 0

        return Button {
            if tab != selection { Haptics.shared.play(.select) }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                onSelect(tab)
            }
        } label: {
            ZStack {
                if active {
                    pillShape
                        .fill(
                            LinearGradient(
                                colors: [
                                    palette.accentColor.opacity(dark ? 0.52 : 0.88),
                                    palette.accentColor.opacity(dark ? 0.30 : 0.68),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            pillShape.strokeBorder(Color.white.opacity(0.34), lineWidth: 0.7)
                        )
                        .shadow(color: palette.accentColor.opacity(0.28), radius: 10, y: 4)
                        .matchedGeometryEffect(id: "downloadsActiveDockPill", in: activePillNS)
                }

                HStack(spacing: 12) {
                    if count > 0 {
                        Text("\(count)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(active ? Color.white.opacity(0.95) : Color.primary.opacity(0.55))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(active ? Color.white.opacity(0.22) : Color.primary.opacity(0.08))
                            )
                    }

                    Spacer(minLength: 4)

                    Text(label(for: tab))
                        .font(.system(size: 16.5, weight: active ? .bold : .medium))
                        .foregroundStyle(active ? Color.white : Color.primary.opacity(0.78))
                        .lineLimit(1)

                    Image(systemName: tab.symbol)
                        .font(.system(size: 16, weight: active ? .bold : .medium))
                        .foregroundStyle(active ? Color.white : Color.primary.opacity(0.62))
                        .frame(width: 24)
                }
                .padding(.horizontal, 14)
            }
            .frame(height: 58)
            .contentShape(pillShape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .accessibilityIdentifier("downloads.tab.\(tab)")
    }
}
