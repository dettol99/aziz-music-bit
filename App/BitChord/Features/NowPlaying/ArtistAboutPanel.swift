import BitChordCore
import InnerTube
import Replay
import SwiftUI
import Theming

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
        let primaryName = Self.primaryArtistName(from: song.artist)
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

    func loadArtist(browseId: String, name: String, repository: YTMusicRepository) async {
        resolvedArtistName = name
        if let cached = cache[browseId] {
            loadedKey = browseId
            page = cached
            return
        }
        loadedKey = browseId
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await repository.artistPage(browseId: browseId)
            guard !Task.isCancelled else { return }
            cache[browseId] = fetched
            if loadedKey == browseId {
                page = fetched
            }
        } catch {
            // Keep previous page on transient error.
        }
    }

    static func primaryArtistName(from raw: String) -> String {
        raw.components(separatedBy: CharacterSet(charactersIn: "·,&،"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Subtle bottom peek strip resting beneath PlayerActions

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
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)

                Spacer(minLength: 0)

                Text(isArabic ? "اسحب للأعلى" : "Swipe up")
                    .font(AppTheme.Typeface.styled(.system(size: 11.5), .medium))
                    .foregroundStyle(.white.opacity(0.48))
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
                .fill(Color.white.opacity(0.11))
            )
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 18,
                    bottomLeadingRadius: 10,
                    bottomTrailingRadius: 10,
                    topTrailingRadius: 18,
                    style: .continuous
                )
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nowPlaying.artistPeek")
    }
}

// MARK: - Bento Listening Stats Snapshot (100% real data from ReplayListeningStats)

private struct BentoStatsSnapshot {
    var songPlays: Int = 0
    var songMinutes: Int = 0
    var lastPlayedText: String = ""
    var last7DaysBars: [Double] = Array(repeating: 0.08, count: 7)
    var last7DayLabels: [String] = ["ن", "ث", "ر", "خ", "ج", "س", "ح"]
    var artistPercent: Int = 0
    var artistHoursText: String = "0 د"
    var artistRank: Int = 0
    var hourBars: [Double] = Array(repeating: 0.08, count: 24)
    var peakRangeText: String = ""
    var currentHour: Int = Calendar.current.component(.hour, from: Date())
    var weekHoursText: String = "0 س"
    var last14DayLevels: [Int] = Array(repeating: 0, count: 14)

    static func compute(song: Song, artistName: String, stats: ReplayListeningStats, arabic: Bool) -> BentoStatsSnapshot {
        var snap = BentoStatsSnapshot()
        let cal = Calendar.current
        let now = Date()
        let buckets = stats.exportAll()

        let currentMonthFormatter = DateFormatter()
        currentMonthFormatter.dateFormat = "yyyy-MM"
        let currentMonthKey = currentMonthFormatter.string(from: now)
        let currentBucket = buckets.first { $0.month == currentMonthKey } ?? buckets.sorted { $0.month > $1.month }.first

        // Song totals across all buckets
        var totalSongMs: Int64 = 0
        var totalSongPlays = 0
        var latestMs: Int64 = 0
        var perDayMs: [String: Int64] = [:]

        for bucket in buckets {
            if let track = bucket.tracks.first(where: { $0.id == song.videoId }) {
                totalSongMs += track.ms
                totalSongPlays += track.plays
                latestMs = max(latestMs, track.last)
                for (dayStr, dStats) in track.days {
                    let key = "\(bucket.month)-\(String(format: "%02d", Int(dayStr) ?? 1))"
                    perDayMs[key, default: 0] += dStats.ms
                }
            }
        }
        snap.songPlays = max(totalSongPlays, latestMs > 0 ? 1 : 0)
        snap.songMinutes = Int(max(0, totalSongMs / 60_000))
        if latestMs > 0 {
            let rel = RelativeDateTimeFormatter()
            rel.locale = LanguageBundle.locale
            rel.unitsStyle = .short
            snap.lastPlayedText = rel.localizedString(for: Date(timeIntervalSince1970: Double(latestMs) / 1000), relativeTo: now)
        } else {
            snap.lastPlayedText = arabic ? "الآن" : "Now"
        }

        // Last 7 days sparkline for this song
        let dayKeyFmt = DateFormatter()
        dayKeyFmt.dateFormat = "yyyy-MM-dd"
        let shortDayFmt = DateFormatter()
        shortDayFmt.locale = LanguageBundle.locale
        shortDayFmt.dateFormat = "EEEEE"

        var raw7: [Int64] = []
        var labels7: [String] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            let day = cal.date(byAdding: .day, value: -offset, to: now) ?? now
            let key = dayKeyFmt.string(from: day)
            raw7.append(perDayMs[key] ?? 0)
            labels7.append(shortDayFmt.string(from: day))
        }
        let max7 = max(raw7.max() ?? 1, 1)
        snap.last7DaysBars = raw7.map { val in
            val == 0 ? 0.10 : max(0.18, Double(val) / Double(max7))
        }
        snap.last7DayLabels = labels7

        // Artist share & rank inside current month bucket
        if let bucket = currentBucket {
            let totalMs = max(bucket.artists.reduce(Int64(0)) { $0 + $1.ms }, 1)
            let sortedArtists = bucket.artists.sorted { $0.ms > $1.ms }
            let targetLower = artistName.lowercased()
            if let idx = sortedArtists.firstIndex(where: { $0.name.lowercased().contains(targetLower) || targetLower.contains($0.name.lowercased()) }) {
                let entry = sortedArtists[idx]
                snap.artistPercent = min(100, max(1, Int((Double(entry.ms) / Double(totalMs) * 100).rounded())))
                snap.artistRank = idx + 1
                snap.artistHoursText = formatDurationShort(ms: entry.ms, arabic: arabic)
            } else {
                snap.artistHoursText = formatDurationShort(ms: totalSongMs, arabic: arabic)
            }

            // 24-hour distribution
            let maxHour = max(bucket.hours.max() ?? 1, 1)
            snap.hourBars = (0..<24).map { h in
                let v = bucket.hours.indices.contains(h) ? bucket.hours[h] : 0
                return v == 0 ? 0.10 : max(0.16, Double(v) / Double(maxHour))
            }
            if let peakHour = bucket.hours.indices.max(by: { bucket.hours[$0] < bucket.hours[$1] }), bucket.hours[peakHour] > 0 {
                let endHour = (peakHour + 2) % 24
                snap.peakRangeText = "\(formatHour(peakHour, arabic: arabic)) – \(formatHour(endHour, arabic: arabic))"
            } else {
                snap.peakRangeText = arabic ? "لا توجد ذروة بعد" : "Still learning"
            }

            // Weekly total ms across all music (last 7 days in bucket/all buckets)
            var dailyAllMs: [String: Int64] = [:]
            for b in buckets {
                for (dayInt, ms) in b.days {
                    let key = "\(b.month)-\(String(format: "%02d", dayInt))"
                    dailyAllMs[key, default: 0] += ms
                }
            }
            var weekMs: Int64 = 0
            for offset in 0..<7 {
                let day = cal.date(byAdding: .day, value: -offset, to: now) ?? now
                weekMs += dailyAllMs[dayKeyFmt.string(from: day)] ?? 0
            }
            snap.weekHoursText = formatDurationShort(ms: weekMs, arabic: arabic)

            // 14-day dot heatmap levels (0..3)
            var raw14: [Int64] = []
            for offset in stride(from: 13, through: 0, by: -1) {
                let day = cal.date(byAdding: .day, value: -offset, to: now) ?? now
                raw14.append(dailyAllMs[dayKeyFmt.string(from: day)] ?? 0)
            }
            let max14 = max(raw14.max() ?? 1, 1)
            snap.last14DayLevels = raw14.map { val in
                if val == 0 { return 0 }
                let ratio = Double(val) / Double(max14)
                if ratio > 0.66 { return 3 }
                if ratio > 0.30 { return 2 }
                return 1
            }
        }

        return snap
    }

    private static func formatDurationShort(ms: Int64, arabic: Bool) -> String {
        let mins = Double(ms) / 60_000
        if mins >= 60 {
            let hrs = mins / 60
            return arabic ? String(format: "%.1f س", hrs) : String(format: "%.1f h", hrs)
        }
        let whole = max(Int(mins.rounded()), 0)
        return arabic ? "\(whole) د" : "\(whole) m"
    }

    private static func formatHour(_ hour: Int, arabic: Bool) -> String {
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        let am = hour < 12
        if arabic {
            return "\(h12) \(am ? "ص" : "م")"
        }
        return "\(h12) \(am ? "AM" : "PM")"
    }
}

// MARK: - Bento Listening Stats Card (matches Aziz's approved preview)

private struct ListeningStatsBentoCard: View {
    let song: Song
    let artistName: String
    let accentColor: Color
    let isArabic: Bool

    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player

    var body: some View {
        let snap = BentoStatsSnapshot.compute(song: song, artistName: artistName, stats: app.replayStats, arabic: isArabic)

        VStack(alignment: .leading, spacing: 11) {
            statsHeader

            HStack(spacing: 10) {
                songTile(snap: snap)
                artistShareTile(snap: snap)
            }
            .frame(height: 138)

            hoursTile(snap: snap)
        }
        .padding(14)
        .background(cardSurface)
        .overlay(cardBorder)
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color.white.opacity(0.09))
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
    }

    private var tileSurface: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.white.opacity(0.06))
    }

    private var tileBorder: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
    }

    private var statsHeader: some View {
        HStack {
            Text(isArabic ? "إحصائيات الاستماع" : "Listening Stats")
                .font(AppTheme.Typeface.styled(.system(size: 14.5), .bold))
                .foregroundStyle(.white)
            Spacer()
            Text(isArabic ? "هذا الشهر · \(artistName)" : "This month · \(artistName)")
                .font(AppTheme.Typeface.styled(.system(size: 10.5), .semibold))
                .foregroundStyle(.white.opacity(0.84))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.11)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.13), lineWidth: 0.6))
        }
    }

    private func songTile(snap: BentoStatsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(isArabic ? "هذه الأغنية" : "This track")
                    .font(AppTheme.Typeface.styled(.system(size: 11), .medium))
                    .foregroundStyle(.white.opacity(0.62))
                Spacer(minLength: 4)
                Text(snap.lastPlayedText)
                    .font(AppTheme.Typeface.styled(.system(size: 10), .semibold))
                    .foregroundStyle(accentColor.opacity(0.95))
                    .lineLimit(1)
            }

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text("\(snap.songPlays)")
                    .font(AppTheme.Typeface.styled(.system(size: 25), .bold))
                    .foregroundStyle(.white)
                Text(isArabic ? "مرة" : "plays")
                    .font(AppTheme.Typeface.styled(.system(size: 12), .semibold))
                    .foregroundStyle(.white.opacity(0.62))
            }

            Text(isArabic ? "\(snap.songMinutes) دقيقة استماع" : "\(snap.songMinutes) min listened")
                .font(AppTheme.Typeface.styled(.system(size: 10.5), .regular))
                .foregroundStyle(.white.opacity(0.45))

            Spacer(minLength: 4)

            sparkline7Days(snap: snap)
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tileSurface)
        .overlay(tileBorder)
    }

    private func sparkline7Days(snap: BentoStatsSnapshot) -> some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<7, id: \.self) { idx in
                let isToday: Bool = idx == 6
                let barH: CGFloat = max(5, CGFloat(snap.last7DaysBars[idx]) * 30)
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isToday ? accentColor : Color.white.opacity(0.24))
                        .frame(maxWidth: 12)
                        .frame(height: barH)
                    Text(snap.last7DayLabels[idx])
                        .font(.system(size: 8.5, weight: isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? .white : .white.opacity(0.42))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 44, alignment: .bottom)
    }

    private func artistShareTile(snap: BentoStatsSnapshot) -> some View {
        VStack(spacing: 5) {
            Text(isArabic ? "حصة الفنان" : "Artist share")
                .font(AppTheme.Typeface.styled(.system(size: 11), .medium))
                .foregroundStyle(.white.opacity(0.62))

            artistShareRing(snap: snap)

            if snap.artistRank > 0 {
                Text(isArabic ? "#\(snap.artistRank) الأكثر استماعًا" : "#\(snap.artistRank) most played")
                    .font(AppTheme.Typeface.styled(.system(size: 10), .semibold))
                    .foregroundStyle(accentColor.opacity(0.95))
                    .lineLimit(1)
            } else {
                Text(isArabic ? "جاري التجميع" : "Tracking")
                    .font(AppTheme.Typeface.styled(.system(size: 10), .medium))
                    .foregroundStyle(.white.opacity(0.46))
            }
        }
        .padding(11)
        .frame(width: 132)
        .frame(maxHeight: .infinity)
        .background(tileSurface)
        .overlay(tileBorder)
    }

    private func artistShareRing(snap: BentoStatsSnapshot) -> some View {
        let trimEnd: CGFloat = CGFloat(max(snap.artistPercent, 2)) / 100
        let ringGradient = LinearGradient(
            colors: [accentColor.opacity(0.75), accentColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: 7)
            Circle()
                .trim(from: 0, to: trimEnd)
                .stroke(ringGradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Text("\(snap.artistPercent)%")
                    .font(AppTheme.Typeface.styled(.system(size: 17), .bold))
                    .foregroundStyle(.white)
                Text(snap.artistHoursText)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
            }
        }
        .frame(width: 72, height: 72)
    }

    private func hoursTile(snap: BentoStatsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            hoursHeader(snap: snap)
            hoursBarChart(snap: snap)
            hoursAxisLabels
            Rectangle()
                .fill(Color.white.opacity(0.09))
                .frame(height: 0.6)
            dotHeatmapRow(snap: snap)
        }
        .padding(11)
        .background(tileSurface)
        .overlay(tileBorder)
    }

    private func hoursHeader(snap: BentoStatsSnapshot) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isArabic ? "أوقاتك المفضّلة" : "Peak listening hours")
                    .font(AppTheme.Typeface.styled(.system(size: 10.5), .medium))
                    .foregroundStyle(.white.opacity(0.60))
                Text(isArabic ? "ذروتك: \(snap.peakRangeText)" : "Peak: \(snap.peakRangeText)")
                    .font(AppTheme.Typeface.styled(.system(size: 13), .bold))
                    .foregroundStyle(.white)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(snap.weekHoursText)
                    .font(AppTheme.Typeface.styled(.system(size: 14), .bold))
                    .foregroundStyle(.white)
                Text(isArabic ? "مجموع الأسبوع" : "Last 7 days")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.48))
            }
        }
    }

    private var hoursAxisLabels: some View {
        HStack {
            Text(isArabic ? "12 ص" : "12A")
            Spacer()
            Text(isArabic ? "6 ص" : "6A")
            Spacer()
            Text(isArabic ? "12 م" : "12P")
            Spacer()
            Text(isArabic ? "6 م" : "6P")
            Spacer()
            Text(isArabic ? "11 م" : "11P")
        }
        .font(.system(size: 9))
        .foregroundStyle(.white.opacity(0.42))
        .environment(\.layoutDirection, .leftToRight)
    }

    private func hoursBarChart(snap: BentoStatsSnapshot) -> some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<24, id: \.self) { hour in
                let hVal: Double = snap.hourBars[hour]
                let barHeight: CGFloat = max(4, CGFloat(hVal) * 34)
                let fill: Color = hourBarColor(hour: hour, value: hVal, currentHour: snap.currentHour)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(fill)
                    .frame(height: barHeight)
            }
        }
        .frame(height: 36, alignment: .bottom)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func hourBarColor(hour: Int, value: Double, currentHour: Int) -> Color {
        if hour == currentHour { return accentColor }
        if value >= 0.72 { return accentColor.opacity(0.68) }
        return Color.white.opacity(0.18)
    }

    private func dotHeatmapRow(snap: BentoStatsSnapshot) -> some View {
        HStack {
            Text(isArabic ? "نشاطك آخر 14 يوم" : "Last 14 days activity")
                .font(AppTheme.Typeface.styled(.system(size: 10.5), .medium))
                .foregroundStyle(.white.opacity(0.62))
            Spacer()
            HStack(spacing: 4) {
                ForEach(0..<14, id: \.self) { idx in
                    Circle()
                        .fill(dotLevelColor(snap.last14DayLevels[idx]))
                        .frame(width: 8, height: 8)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func dotLevelColor(_ level: Int) -> Color {
        switch level {
        case 0: return Color.white.opacity(0.13)
        case 1: return accentColor.opacity(0.38)
        case 2: return accentColor.opacity(0.68)
        default: return accentColor
        }
    }
}

// MARK: - Face-safe Artist Hero Banner (preserves native wide banners & frames portraits cleanly)

private struct ArtistHeroPhoto: View {
    let rawURL: String?
    let height: CGFloat
    let cornerRadius: CGFloat

    @State private var uiImage: UIImage?
    @State private var loadedURL: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.32)
                if let img = uiImage {
                    let ratio = img.size.height > 0 ? img.size.width / img.size.height : 1.0
                    if ratio >= 1.28 {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: height, alignment: .top)
                            .clipped()
                    } else {
                        // Blurred background fill + un-cropped portrait so heads/eyes are NEVER sliced off!
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: height, alignment: .center)
                            .blur(radius: 26)
                            .opacity(0.55)
                            .clipped()
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(height: height)
                            .clipShape(RoundedRectangle(cornerRadius: cornerRadius > 0 ? 14 : 0, style: .continuous))
                    }
                } else {
                    Image(systemName: "music.mic")
                        .font(.system(size: min(height * 0.28, 38), weight: .medium))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .frame(width: geo.size.width, height: height)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(shape)
        .task(id: rawURL) {
            await loadBannerImage()
        }
    }

    private func loadBannerImage() async {
        guard let rawURL, !rawURL.isEmpty else {
            uiImage = nil
            loadedURL = nil
            return
        }
        if loadedURL == rawURL, uiImage != nil { return }
        guard let url = URL(string: rawURL) else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled, let decoded = UIImage(data: data) else { return }
            uiImage = decoded
            loadedURL = rawURL
        } catch {
            // Keep existing artwork or placeholder silently on network failure.
        }
    }
}

// MARK: - Lower-Deck Artist About Drawer (sits cleanly BELOW the fixed album sleeve!)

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

    private var accentColor: Color {
        if let url = PlayerArtworkLoader.url(for: song),
           let seed = ArtworkPaletteCache.shared.cachedSeed(for: url) {
            return seed.palette(dark: true).accent.color
        }
        return Color(red: 0.96, green: 0.36, blue: 0.48)
    }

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
                            .font(AppTheme.Typeface.styled(.system(size: 12.5), .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule(style: .continuous).fill(Color.white.opacity(0.15)))
                }
                .buttonStyle(.plain)

                Spacer()

                Capsule()
                    .fill(Color.white.opacity(0.42))
                    .frame(width: 42, height: 4)

                Spacer()
                Color.clear.frame(width: 36, height: 1)
            }
            .padding(.bottom, 8)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        onHeaderDragChanged?(value.translation.height)
                    }
                    .onEnded { value in
                        onHeaderDragEnded?(value.translation.height, value.predictedEndTranslation.height)
                    }
            )

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    // About the Artist card (Spotify style)
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack(alignment: .topLeading) {
                            ArtistHeroPhoto(
                                rawURL: page?.bannerUrl ?? page?.thumbnailUrl ?? song.thumbnailUrl,
                                height: 142,
                                cornerRadius: 0
                            )

                            LinearGradient(
                                colors: [.black.opacity(0.42), .clear, .black.opacity(0.62)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 142)

                            Text(isArabic ? "نبذة عن الفنان" : "About the artist")
                                .font(AppTheme.Typeface.styled(.system(size: 13.5), .bold))
                                .foregroundStyle(.white)
                                .padding(12)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(artistName)
                                    .font(AppTheme.Typeface.styled(.system(size: 18), .bold))
                                    .foregroundStyle(.white)
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(accentColor)
                                Spacer()
                                Button(action: onShowFullBio) {
                                    Text(isArabic ? "عرض المزيد" : "Show more")
                                        .font(AppTheme.Typeface.styled(.system(size: 12), .bold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 6)
                                        .background(Capsule(style: .continuous).fill(.white))
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("nowPlaying.artistShowMore")
                            }

                            if let listenerText, !listenerText.isEmpty {
                                Text(listenerText)
                                    .font(AppTheme.Typeface.styled(.system(size: 12.5), .medium))
                                    .foregroundStyle(.white.opacity(0.72))
                            }

                            if loader.isLoading && page == nil {
                                HStack(spacing: 8) {
                                    ProgressView().tint(.white).controlSize(.small)
                                    Text(isArabic ? "جاري جلب معلومات الفنان..." : "Loading artist details…")
                                        .font(AppTheme.Typeface.styled(.caption, .regular))
                                        .foregroundStyle(.white.opacity(0.65))
                                }
                                .padding(.top, 2)
                            } else if let desc = page?.description, !desc.isEmpty {
                                Text(desc)
                                    .font(AppTheme.Typeface.styled(.system(size: 12.5), .regular))
                                    .foregroundStyle(.white.opacity(0.84))
                                    .lineLimit(2)
                                    .lineSpacing(3)
                            }
                        }
                        .padding(13)
                    }
                    .background(Color.white.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
                    )

                    // Top songs (playing stays RIGHT HERE on this exact same screen!)
                    if let topSongs = page?.songs, !topSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(isArabic ? "اكتشف محتوى أكثر من \(artistName)" : "More from \(artistName)")
                                .font(AppTheme.Typeface.styled(.system(size: 14.5), .bold))
                                .foregroundStyle(.white)

                            ForEach(Array(topSongs.prefix(5).enumerated()), id: \.element.videoId) { idx, track in
                                let isCurrent = player.currentSong?.videoId == track.videoId
                                Button {
                                    Haptics.shared.play(.tap)
                                    _ = player.play(topSongs, startAt: idx)
                                } label: {
                                    HStack(spacing: 11) {
                                        ArtworkImage(track.thumbnailUrl, pixels: 120, cornerRadius: 9, placeholderSymbol: "music.note")
                                            .frame(width: 40, height: 40)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(track.title)
                                                .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                                .foregroundStyle(isCurrent ? accentColor : .white)
                                                .lineLimit(1)
                                            Text(track.albumName ?? track.artist)
                                                .font(AppTheme.Typeface.styled(.caption, .regular))
                                                .foregroundStyle(.white.opacity(0.62))
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: isCurrent && player.isPlaying ? "waveform" : "play.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(isCurrent ? accentColor : .white.opacity(0.55))
                                    }
                                    .padding(.vertical, 3)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(13)
                        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.7)
                        )
                    }

                    // Bento Listening Stats Chart Card (replacing empty Credits card!)
                    ListeningStatsBentoCard(
                        song: song,
                        artistName: artistName,
                        accentColor: accentColor,
                        isArabic: isArabic
                    )
                }
                .padding(.bottom, 10)
            }
        }
    }
}

// MARK: - Right-Column Full Artist Bio Pane (stays open & refreshes in place on song taps!)

struct ArtistAboutDetailPane: View {
    let song: Song
    let loader: ArtistAboutLoader
    let isArabic: Bool
    let onClose: () -> Void

    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app
    @State private var busyBrowseId: String?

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
                    // Large editorial artist banner (never square-crops wide banners or slices off heads!)
                    ArtistHeroPhoto(
                        rawURL: page?.bannerUrl ?? page?.thumbnailUrl ?? song.thumbnailUrl,
                        height: 268,
                        cornerRadius: 22
                    )
                    .shadow(color: .black.opacity(0.32), radius: 18, y: 8)

                    // Big stats line
                    if let listenerText, !listenerText.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(listenerText)
                                .font(AppTheme.Typeface.styled(.system(size: 28), .bold))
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
                                .font(AppTheme.Typeface.styled(.system(size: 15.5), .regular))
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
                        .padding(.vertical, 16)
                    }

                    // Related / Discography / Similar Artists shelves (ALL interactive, staying on this exact page!)
                    if let sections = page?.sections, !sections.isEmpty {
                        ForEach(sections.prefix(4), id: \.title) { shelf in
                            if !shelf.items.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(shelf.title)
                                        .font(AppTheme.Typeface.styled(.headline, .bold))
                                        .foregroundStyle(.white)

                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(alignment: .top, spacing: 12) {
                                            ForEach(Array(shelf.items.prefix(10).enumerated()), id: \.offset) { _, item in
                                                let isBusy = item.browseId != nil && busyBrowseId == item.browseId
                                                Button {
                                                    handleShelfTap(item)
                                                } label: {
                                                    VStack(alignment: .leading, spacing: 6) {
                                                        ZStack {
                                                            ArtworkImage(item.thumbnailUrl, pixels: 240, cornerRadius: 14, placeholderSymbol: "music.note")
                                                                .frame(width: 112, height: 112)
                                                            if isBusy {
                                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                                    .fill(Color.black.opacity(0.45))
                                                                    .frame(width: 112, height: 112)
                                                                ProgressView().tint(.white)
                                                            }
                                                        }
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

    private func handleShelfTap(_ item: ShelfItem) {
        Haptics.shared.play(.tap)
        if let vid = item.videoId, !vid.isEmpty {
            let s = Song(videoId: vid, title: item.title, artist: item.subtitle, thumbnailUrl: item.thumbnailUrl)
            _ = player.play([s], startAt: 0)
            return
        }
        guard let browseId = item.browseId, !browseId.isEmpty else { return }
        if browseId.hasPrefix("UC") {
            Task {
                busyBrowseId = browseId
                defer { busyBrowseId = nil }
                await loader.loadArtist(browseId: browseId, name: item.title, repository: app.repository)
            }
        } else {
            // Album or playlist: fetch tracks and play directly while staying right on this exact screen!
            Task {
                busyBrowseId = browseId
                defer { busyBrowseId = nil }
                if let page = try? await app.repository.browseSongs(browseId: browseId), !page.songs.isEmpty {
                    _ = player.play(page.songs, startAt: 0)
                }
            }
        }
    }
}
