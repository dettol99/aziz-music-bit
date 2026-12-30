import BitChordCore
import Foundation

/// Lyrics from LRCLIB — a free, key-less, community lyrics database.
///
/// Two calls: an exact `get` keyed on artist + title + duration, and a fuzzy `search` when
/// that misses or lacks word-level timing (YouTube Music titles carry "(From ...)" and
/// "| Official Video" noise that the exact endpoint won't match). Uses `hasWordSync` +
/// `lyricsfile` for word-by-word sync when published, falling back to `[mm:ss.xx]` LRC.
public struct LrcLibProvider: LyricsProvider {
    private static let base = "https://lrclib.net/api"
    /// Android sends these through the shared stream client, not the short lyrics deadline.
    private static let deadline: TimeInterval = 20
    /// Maximum duration offset (seconds) allowed when upgrading a line-synced exact hit to a search word-synced hit.
    private static let wordUpgradeToleranceSec = 2.0

    private let http: LyricsHTTP

    public init(session: URLSession = BitChordHTTP.session) {
        http = LyricsHTTP(session: session)
    }

    public func lyrics(for request: LyricsProviderRequest) async throws -> LyricsProviderAnswer? {
        try await lyrics(title: request.title, artist: request.artist, durationMs: request.durationMs)?.answer
    }

    /// Synced lyrics for a track, preferring word-synced `lyricsfile` records over line-synced LRC.
    public func lyrics(title: String, artist: String, durationMs: Int) async throws -> [LyricLine]? {
        let cleanTitle = Self.clean(title)
        let cleanArtist = Self.clean(artist)
        let seconds = durationMs / 1000

        if let exact = await exactMatch(cleanTitle, cleanArtist, seconds) {
            if exact.contains(where: \.isWordSynced) {
                return exact
            }
            if let wordUpgrade = await bestSearchHit(cleanTitle, cleanArtist, seconds, maxWordUpgradeDistance: Self.wordUpgradeToleranceSec),
               wordUpgrade.contains(where: \.isWordSynced) {
                return wordUpgrade
            }
            return exact
        }
        return await bestSearchHit(cleanTitle, cleanArtist, seconds)
    }

    private func exactMatch(_ title: String, _ artist: String, _ seconds: Int) async -> [LyricLine]? {
        let url = LyricsURL.make(Self.base + "/get", [
            ("track_name", title), ("artist_name", artist), ("duration", String(seconds)),
        ])
        guard let body = await get(url) else { return nil }
        return Self.lines(inExactAnswer: body)
    }

    /// Fuzzy fallback. Prefers word-synced hits near the target duration, then closest duration.
    private func bestSearchHit(
        _ title: String,
        _ artist: String,
        _ seconds: Int,
        maxWordUpgradeDistance: Double? = nil
    ) async -> [LyricLine]? {
        let url = LyricsURL.make(Self.base + "/search", [("track_name", title), ("artist_name", artist)])
        guard let body = await get(url) else { return nil }
        return Self.bestLines(
            inSearchAnswer: body,
            seconds: seconds,
            maxWordUpgradeDistance: maxWordUpgradeDistance,
            requestedTitle: title
        )
    }

    private func get(_ url: URL?) async -> String? {
        await http.get(url, headers: ["User-Agent": LyricsHTTP.agent], deadline: Self.deadline)
    }

    /// Maximum duration offset (seconds) allowed when matching a search result when duration is known.
    private static let maxSearchDurationToleranceSec = 10.0

    static func syncedLyrics(inExactAnswer body: String) -> String? {
        guard let object = LyricsJSON.parse(body)?.object else { return nil }
        return object["syncedLyrics"]?.content
    }

    static func bestSyncedLyrics(inSearchAnswer body: String, seconds: Int) -> String? {
        guard let hits = LyricsJSON.parse(body)?.array else { return nil }
        let synced = hits.compactMap(\.object).filter { hit in
            guard let lyrics = hit["syncedLyrics"]?.content, !lyrics.kIsBlank else { return false }
            guard seconds > 0 else { return true }
            let hitDuration = hit["duration"]?.double ?? 0
            return hitDuration <= 0 || abs(hitDuration - Double(seconds)) <= maxSearchDurationToleranceSec
        }
        return synced.kMinBy { abs(($0["duration"]?.double ?? 0) - Double(seconds)) }?["syncedLyrics"]?.content
    }

    static func lines(inExactAnswer body: String) -> [LyricLine]? {
        guard let object = LyricsJSON.parse(body)?.object else { return nil }
        return parsedLines(in: object)
    }

    static func bestLines(
        inSearchAnswer body: String,
        seconds: Int,
        maxWordUpgradeDistance: Double? = nil,
        requestedTitle: String = ""
    ) -> [LyricLine]? {
        guard let hits = LyricsJSON.parse(body)?.array else { return nil }
        let requestedVariants = versionTags(in: requestedTitle)
        let candidates: [(object: LyricsJSONObject, distance: Double, lines: [LyricLine], wordSynced: Bool)] = hits
            .compactMap(\.object)
            .compactMap { hit in
                if !requestedTitle.isEmpty, let hitName = hit["trackName"]?.content {
                    let hitVariants = versionTags(in: hitName)
                    if hitVariants != requestedVariants {
                        return nil
                    }
                }
                let hitDuration = hit["duration"]?.double ?? 0
                let dist = seconds > 0 && hitDuration > 0 ? abs(hitDuration - Double(seconds)) : 0
                if seconds > 0 && hitDuration > 0 && dist > maxSearchDurationToleranceSec {
                    return nil
                }
                guard let parsed = parsedLines(in: hit) else { return nil }
                let wordSynced = parsed.contains(where: \.isWordSynced)
                return (hit, dist, parsed, wordSynced)
            }
        guard !candidates.isEmpty else { return nil }

        let wordCandidates = candidates.filter(\.wordSynced)
        if let maxDist = maxWordUpgradeDistance {
            return wordCandidates.filter { $0.distance <= maxDist }.kMinBy(\.distance)?.lines
        }

        let closestDist = candidates.map(\.distance).min() ?? .greatestFiniteMagnitude
        if let closeWord = wordCandidates.filter({ $0.distance <= closestDist + wordUpgradeToleranceSec && $0.distance <= 5.0 }).kMinBy(\.distance) {
            return closeWord.lines
        }
        return candidates.kMinBy(\.distance)?.lines
    }

    /// Distinguishes recording variants so a Remix / Slowed / Sped Up / Live / Acoustic / Cover
    /// track never accepts lyrics belonging to the plain studio cut (or vice versa).
    static func versionTags(in title: String) -> Set<String> {
        let lower = title.lowercased()
        var tags = Set<String>()
        if lower.contains("remix") || lower.contains("ريمكس") { tags.insert("remix") }
        if lower.contains("slowed") || lower.contains("مبطئ") || lower.contains("بطيء") { tags.insert("slowed") }
        if lower.contains("sped up") || lower.contains("speed up") || lower.contains("مسرع") || lower.contains("مسرّع") { tags.insert("spedup") }
        if lower.contains("nightcore") { tags.insert("nightcore") }
        if lower.contains("reverb") { tags.insert("reverb") }
        if lower.contains("instrumental") || lower.contains("موسيقى فقط") { tags.insert("instrumental") }
        if lower.contains("acoustic") || lower.contains("أكوستيك") { tags.insert("acoustic") }
        if lower.contains("cover") || lower.contains("كفر") { tags.insert("cover") }
        if lower.contains("live") || lower.contains("حفلة") { tags.insert("live") }
        if lower.contains("8d") { tags.insert("8d") }
        return tags
    }

    private static func parsedLines(in object: LyricsJSONObject) -> [LyricLine]? {
        if object["hasWordSync"] == .bool(true),
           let yaml = object["lyricsfile"]?.content,
           let wordLines = LyricsfileFormat.parse(yaml) {
            return wordLines
        }
        if let synced = object["syncedLyrics"]?.content, !synced.kIsBlank,
           let lineSynced = LRCFormat.parse(synced).nonEmpty {
            return lineSynced
        }
        if let yaml = object["lyricsfile"]?.content, !yaml.kIsBlank {
            return LyricsfileFormat.parse(yaml)
        }
        return nil
    }

    /// YouTube Music titles carry upload packaging — "(From "Raees")", "| Official Video", "(Lyrical)" —
    /// that LRCLIB doesn't index. Variant markers like "(Remix)", "(Slowed)", "(Sped Up)", "(Live)"
    /// and "(Acoustic)" are intentionally PRESERVED so LRCLIB never returns lyrics for a different edit.
    static func clean(_ value: String) -> String {
        let cleaned = LyricsRegex(#"[ \t\n\x0B\f\r]+"#).replacing(
            in: noise.replacing(in: value, with: " ").kSubstringBefore(" | "),
            with: " "
        ).kTrimmed
        return cleaned.kIsBlank ? value : cleaned
    }

    private static let noise = LyricsRegex(
        #"[(\[](?:from|feat\.?|ft\.?|official(?:\s+(?:music\s+)?video|\s+audio)?|lyrical|video|audio|visuali[sz]er|lyrics?(?:\s+video)?|m/?v|hd|hq|4k|full\s+song)[^)\]]*[)\]]|"#
            + #"\b(?:official (?:video|audio|music video)|lyrical|full song|4k video)\b"#,
        caseInsensitive: true
    )
}
