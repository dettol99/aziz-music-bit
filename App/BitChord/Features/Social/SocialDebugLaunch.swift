import BitChordCore
import Foundation
import Replay

#if DEBUG
/// Debug-build launch arguments that fill the Social screens with sample data, for screenshots
/// and manual checks without months of listening. Open the screens with the app's own links
/// (`bitchord://replay`). Release builds ignore them.
///
/// - `-socialDemo replay` — a Replay with a year of sample listening.
/// - `-socialOpen <what>` — also opens: `story:<n>` (the stories at card n), `share` (the whole
///   Replay's share sheet), `shareCard:<n>`.
enum SocialDebugLaunch {
    static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static var demo: String? { argument("-socialDemo") }
    static var open: String? { argument("-socialOpen") }

    static var replaySource: ReplayDataSource? {
        demo == "replay" ? SampleReplaySource() : nil
    }

    /// `story:3` → the fourth card.
    static var storyPage: ReplayStoryPage? {
        guard let open, open.hasPrefix("story:"), let n = Int(open.dropFirst(6)) else { return nil }
        return ReplayStoryPage(rawValue: n)
    }

    static var sharePage: ReplayShareRequest? {
        guard let open else { return nil }
        if open == "share" { return ReplayShareRequest(page: nil) }
        if open.hasPrefix("shareCard:"), let n = Int(open.dropFirst(10)) { return ReplayShareRequest(page: ReplayStoryPage(rawValue: n)) }
        return nil
    }

    static var yearSlideIndex: Int? {
        guard let open, open.hasPrefix("yearStory:") else { return open == "yearStory" ? 0 : nil }
        return Int(open.dropFirst(10))
    }
}

// MARK: - Sample Replay

struct SampleReplaySource: ReplayDataSource {
    func summary(for period: ReplayPeriod) async -> ReplaySummary { SocialSamples.summary(period: period) }
    func memberSince() async -> String? { "03/25" }
}

enum SocialSamples {
    static func thumb(_ id: String) -> String { "https://i.ytimg.com/vi/\(id)/hqdefault.jpg" }

    static func summary(period: ReplayPeriod = .thisYear) -> ReplaySummary {
        let songs: [(String, String, String, Int64, Int)] = [
            ("khnokW3Mw24", "Instant Crush", "Daft Punk", 7_320_000, 61),
            ("5NV6Rdv1a3I", "Get Lucky", "Daft Punk", 5_880_000, 48),
            ("fJ9rUzIMcZQ", "Bohemian Rhapsody", "Queen", 4_210_000, 21),
            ("JGwWNGJdvx8", "Shape of You", "Ed Sheeran", 3_300_000, 38),
            ("kJQP7kiw5Fk", "Despacito", "Luis Fonsi", 2_760_000, 27),
        ]
        let ranked = songs.map { ReplayRankedSong(song: Song(videoId: $0.0, title: $0.1, artist: $0.2, thumbnailUrl: thumb($0.0)), ms: $0.3, plays: $0.4) }
        let artists = [
            ReplayRankedEntry(title: "Daft Punk", artworkUrl: thumb("5NV6Rdv1a3I"), ms: 13_200_000, plays: 109),
            ReplayRankedEntry(title: "Queen", artworkUrl: thumb("fJ9rUzIMcZQ"), ms: 4_210_000, plays: 21),
            ReplayRankedEntry(title: "Ed Sheeran", artworkUrl: nil, ms: 3_300_000, plays: 38),
            ReplayRankedEntry(title: "Luis Fonsi", artworkUrl: nil, ms: 2_760_000, plays: 27),
        ]
        let albums = [
            ReplayRankedEntry(title: "Random Access Memories", subtitle: "Daft Punk", artworkUrl: thumb("khnokW3Mw24"), ms: 13_200_000, plays: 109),
            ReplayRankedEntry(title: "A Night at the Opera", subtitle: "Queen", artworkUrl: thumb("fJ9rUzIMcZQ"), ms: 4_210_000, plays: 21),
            ReplayRankedEntry(title: "÷", subtitle: "Ed Sheeran", artworkUrl: thumb("JGwWNGJdvx8"), ms: 3_300_000, plays: 38),
        ]
        let genres = [
            ReplayRankedEntry(title: "Electronic", ms: 13_200_000, plays: 109),
            ReplayRankedEntry(title: "Rock", ms: 4_210_000, plays: 21),
            ReplayRankedEntry(title: "Pop", ms: 6_060_000, plays: 65),
        ]
        var hours = Array(repeating: Int64(0), count: 24)
        hours[21] = 9_000_000
        hours[8] = 4_000_000
        return ReplaySummary(
            period: period, label: "2026", totalMs: 23_470_000, totalPlays: 195,
            songs: ranked, artists: artists, albums: albums, genres: genres, hourOfDay: hours,
            busiestDay: "2026-08-14", busiestDayMs: 5_400_000,
            distinctSongs: 42, distinctArtists: 17, distinctAlbums: 23, since: "2025-03"
        )
    }

    static func yearModel() -> ReplayYearModel {
        let sum = summary(period: .thisYear)
        let dayMs: [String: Int64] = [
            "2026-02-11": 1_200_000,
            "2026-05-03": 2_400_000,
            "2026-08-14": 5_400_000,
            "2026-11-26": 3_100_000,
            "2026-12-03": 1_800_000,
        ]
        let monthTops: [ReplayMonthTop] = [3, 6, 8, 11, 12].compactMap { m in
            sum.songs.indices.contains(m % sum.songs.count)
                ? ReplayMonthTop(month: ReplayMonth(year: 2026, month: m), song: sum.songs[m % sum.songs.count])
                : nil
        }
        let data = ReplayYearData(
            year: 2026,
            summary: sum,
            dayMs: dayMs,
            monthTops: monthTops,
            busiestDaySong: sum.songs.first?.song
        )
        return ReplayYearModel(data: data)
    }

}

#endif
