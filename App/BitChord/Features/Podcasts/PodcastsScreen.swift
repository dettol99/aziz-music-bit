import BitChordCore
import Foundation
import SwiftUI

// MARK: - Models

struct PodcastShow: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var author: String
    var artworkURL: String?
    var feedURL: String?
    var genre: String?
    var summary: String?
}

struct PodcastEpisode: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let audioURL: String
    let publishedText: String
    let durationText: String?
    let artworkURL: String?

    func asSong(in show: PodcastShow) -> Song {
        let artistLine = show.author.isEmpty || show.author == show.title
            ? show.title
            : "\(show.title) · \(show.author)"
        return Song(
            videoId: "podcast:\(audioURL)",
            title: title,
            artist: artistLine,
            thumbnailUrl: artworkURL ?? show.artworkURL,
            durationText: durationText,
            albumName: show.title,
            isPodcast: true
        )
    }
}

enum PodcastTopicChip: String, CaseIterable, Identifiable {
    case saudiTop
    case thmanyah
    case trueCrime
    case culture
    case businessTech
    case islamic
    case global

    var id: String { rawValue }

    func title(arabic: Bool) -> String {
        switch self {
        case .saudiTop: arabic ? "الأشهر في السعودية" : "Saudi Top Charts"
        case .thmanyah: arabic ? "فنجان وثمانية" : "Thmanyah & Fnjan"
        case .trueCrime: arabic ? "قصص وجرائم" : "Stories & Crime"
        case .culture: arabic ? "ثقافة وحوار" : "Culture & Talks"
        case .businessTech: arabic ? "بزنس وتقنية" : "Business & Tech"
        case .islamic: arabic ? "إسلاميات" : "Islamic"
        case .global: arabic ? "بودكاست عالمي" : "Global"
        }
    }

    var queryTerm: String? {
        switch self {
        case .saudiTop: nil
        case .thmanyah: "ثمانية فنجان"
        case .trueCrime: "بودكاست قصص جناية"
        case .culture: "بودكاست حوار ثقافة"
        case .businessTech: "بودكاست بزنس تقنية"
        case .islamic: "بودكاست إسلامي قرآن"
        case .global: "podcast"
        }
    }

    var countryCode: String {
        self == .global ? "US" : "SA"
    }
}

// MARK: - Service

@MainActor
@Observable
final class PodcastService {
    static let shared = PodcastService()

    private static let followedKey = "aziz_followed_podcasts_v1"

    var followedShows: [PodcastShow] = []
    var chartShows: [PodcastShow] = []
    var topicShows: [PodcastShow] = []
    var searchResults: [PodcastShow] = []
    var isLoadingShows = false
    var errorMessage: String?

    private var cachedCharts: [PodcastShow] = []
    private var cachedFeedURLs: [String: String] = [:]
    private var cachedEpisodes: [String: (summary: String?, episodes: [PodcastEpisode])] = [:]

    private init() {
        loadFollowed()
    }

    func isFollowed(_ show: PodcastShow) -> Bool {
        followedShows.contains { $0.id == show.id }
    }

    func toggleFollow(_ show: PodcastShow) {
        if let idx = followedShows.firstIndex(where: { $0.id == show.id }) {
            followedShows.remove(at: idx)
        } else {
            followedShows.insert(show, at: 0)
        }
        saveFollowed()
    }

    private func loadFollowed() {
        guard let data = UserDefaults.standard.data(forKey: Self.followedKey),
              let decoded = try? JSONDecoder().decode([PodcastShow].self, from: data) else { return }
        followedShows = decoded
    }

    private func saveFollowed() {
        guard let data = try? JSONEncoder().encode(followedShows) else { return }
        UserDefaults.standard.set(data, forKey: Self.followedKey)
    }

    func loadTopic(_ chip: PodcastTopicChip, forceRefresh: Bool = false) async {
        errorMessage = nil
        if chip == .saudiTop {
            if !forceRefresh, !cachedCharts.isEmpty {
                chartShows = cachedCharts
                topicShows = cachedCharts
                return
            }
            isLoadingShows = true
            defer { isLoadingShows = false }
            do {
                let shows = try await Self.fetchSaudiTopCharts()
                cachedCharts = shows
                chartShows = shows
                topicShows = shows
            } catch {
                if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        } else if let term = chip.queryTerm {
            isLoadingShows = true
            defer { isLoadingShows = false }
            do {
                topicShows = try await Self.searchPodcasts(term: term, country: chip.countryCode)
            } catch {
                if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func performSearch(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            return
        }
        isLoadingShows = true
        errorMessage = nil
        defer { isLoadingShows = false }
        do {
            let hasArabic = trimmed.unicodeScalars.contains { ($0.value >= 0x0600 && $0.value <= 0x06FF) }
            let primary = try await Self.searchPodcasts(term: trimmed, country: "SA")
            if !primary.isEmpty || hasArabic {
                searchResults = primary
            } else {
                searchResults = try await Self.searchPodcasts(term: trimmed, country: "US")
            }
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }

    func episodes(for show: PodcastShow, forceRefresh: Bool = false) async throws -> (summary: String?, episodes: [PodcastEpisode]) {
        if !forceRefresh, let cached = cachedEpisodes[show.id] {
            return cached
        }
        let feedURLString: String
        if let existing = show.feedURL ?? cachedFeedURLs[show.id], !existing.isEmpty {
            feedURLString = existing
        } else if let resolved = try await Self.lookupFeedURL(showID: show.id) {
            cachedFeedURLs[show.id] = resolved
            feedURLString = resolved
        } else {
            throw PodcastFetchError.missingFeed
        }

        guard let url = URL(string: feedURLString) else {
            throw PodcastFetchError.missingFeed
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("AzizMusic/1.0 (iPadOS; PodcastPlayer)", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await BitChordHTTP.session.data(for: request)
        let parsed = try await Task.detached(priority: .userInitiated) {
            PodcastRSSParser.parse(data: data, fallbackArtwork: show.artworkURL)
        }.value
        cachedEpisodes[show.id] = parsed
        return parsed
    }

    // MARK: - Network Endpoints

    private static func fetchSaudiTopCharts() async throws -> [PodcastShow] {
        guard let url = URL(string: "https://itunes.apple.com/sa/rss/toppodcasts/limit=36/json") else {
            return []
        }
        let (data, _) = try await BitChordHTTP.session.data(from: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feed = root["feed"] as? [String: Any],
              let entries = feed["entry"] as? [[String: Any]] else {
            return []
        }
        return entries.compactMap { entry in
            guard let idContainer = entry["id"] as? [String: Any],
                  let idAttrs = idContainer["attributes"] as? [String: Any],
                  let id = idAttrs["im:id"] as? String else { return nil }
            let name = (entry["im:name"] as? [String: Any])?["label"] as? String ?? ""
            let artist = (entry["im:artist"] as? [String: Any])?["label"] as? String ?? ""
            let summary = (entry["summary"] as? [String: Any])?["label"] as? String
            let category = ((entry["category"] as? [String: Any])?["attributes"] as? [String: Any])?["label"] as? String
            let images = entry["im:image"] as? [[String: Any]]
            let rawArt = (images?.last?["label"] as? String)
                .map { $0.replacingOccurrences(of: "170x170bb", with: "600x600bb") }
            guard !name.isEmpty else { return nil }
            return PodcastShow(
                id: id,
                title: name,
                author: artist,
                artworkURL: rawArt,
                feedURL: nil,
                genre: category,
                summary: summary
            )
        }
    }

    private static func searchPodcasts(term: String, country: String) async throws -> [PodcastShow] {
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "36"),
            URLQueryItem(name: "term", value: term)
        ]
        guard let url = comps?.url else { return [] }
        let (data, _) = try await BitChordHTTP.session.data(from: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }
        return results.compactMap { item in
            let idInt = item["collectionId"] as? Int
            let idStr = idInt.map(String.init) ?? (item["collectionId"] as? String)
            guard let id = idStr,
                  let title = item["collectionName"] as? String, !title.isEmpty else { return nil }
            let author = (item["artistName"] as? String) ?? ""
            let art = (item["artworkUrl600"] as? String) ?? (item["artworkUrl100"] as? String)
            let feed = item["feedUrl"] as? String
            let genre = item["primaryGenreName"] as? String
            return PodcastShow(
                id: id,
                title: title,
                author: author,
                artworkURL: art,
                feedURL: feed,
                genre: genre,
                summary: nil
            )
        }
    }

    private static func lookupFeedURL(showID: String) async throws -> String? {
        guard let url = URL(string: "https://itunes.apple.com/lookup?id=\(showID)&country=SA") else {
            return nil
        }
        let (data, _) = try await BitChordHTTP.session.data(from: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]],
              let first = results.first else {
            return nil
        }
        return first["feedUrl"] as? String
    }
}

enum PodcastFetchError: LocalizedError {
    case missingFeed

    var errorDescription: String? {
        "تعذّر العثور على رابط حلقات هذا البودكاست حاليًا"
    }
}

// MARK: - RSS XML Parser

private final class PodcastRSSParser: NSObject, XMLParserDelegate {
    private let fallbackArtwork: String?
    private var channelSummary: String?
    private var channelArtwork: String?
    private var episodes: [PodcastEpisode] = []

    private var insideItem = false
    private var currentElement = ""
    private var currentText = ""

    private var itemTitle = ""
    private var itemDescription = ""
    private var itemSummary = ""
    private var itemAudioURL = ""
    private var itemGUID = ""
    private var itemPubDate = ""
    private var itemDuration = ""
    private var itemArtwork: String?

    private init(fallbackArtwork: String?) {
        self.fallbackArtwork = fallbackArtwork
    }

    static func parse(data: Data, fallbackArtwork: String?) -> (summary: String?, episodes: [PodcastEpisode]) {
        let delegate = PodcastRSSParser(fallbackArtwork: fallbackArtwork)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        _ = parser.parse()
        let cleanSummary = delegate.channelSummary.map(Self.stripHTML)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleanSummary?.isEmpty == true ? nil : cleanSummary, delegate.episodes)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.lowercased()
        currentElement = name
        currentText = ""

        if name == "item" {
            insideItem = true
            itemTitle = ""
            itemDescription = ""
            itemSummary = ""
            itemAudioURL = ""
            itemGUID = ""
            itemPubDate = ""
            itemDuration = ""
            itemArtwork = nil
            return
        }

        if insideItem {
            if name == "enclosure", let url = attributeDict["url"], !url.isEmpty {
                itemAudioURL = url
            } else if (name == "itunes:image" || name == "media:thumbnail" || name == "media:content"),
                      let href = attributeDict["href"] ?? attributeDict["url"],
                      href.hasSuffix(".jpg") || href.hasSuffix(".jpeg") || href.hasSuffix(".png") || name == "itunes:image" {
                itemArtwork = href
            }
        } else if name == "itunes:image", let href = attributeDict["href"], !href.isEmpty {
            channelArtwork = href
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let str = String(data: CDATABlock, encoding: .utf8) {
            currentText += str
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if insideItem {
            switch name {
            case "title":
                if itemTitle.isEmpty { itemTitle = trimmed }
            case "description", "content:encoded":
                if itemDescription.isEmpty { itemDescription = trimmed }
            case "itunes:summary", "itunes:subtitle":
                if itemSummary.isEmpty { itemSummary = trimmed }
            case "guid":
                itemGUID = trimmed
            case "pubdate":
                itemPubDate = trimmed
            case "itunes:duration":
                itemDuration = trimmed
            case "item":
                insideItem = false
                if !itemAudioURL.isEmpty, !itemTitle.isEmpty, episodes.count < 120 {
                    let rawDesc = itemSummary.isEmpty ? itemDescription : itemSummary
                    let cleanSubtitle = Self.stripHTML(rawDesc)
                    let id = itemGUID.isEmpty ? itemAudioURL : itemGUID
                    episodes.append(
                        PodcastEpisode(
                            id: id,
                            title: Self.stripHTML(itemTitle),
                            subtitle: cleanSubtitle,
                            audioURL: itemAudioURL,
                            publishedText: Self.formatPubDate(itemPubDate),
                            durationText: Self.formatDuration(itemDuration),
                            artworkURL: itemArtwork ?? channelArtwork ?? fallbackArtwork
                        )
                    )
                }
            default:
                break
            }
        } else {
            if (name == "description" || name == "itunes:summary"), (channelSummary?.isEmpty ?? true), !trimmed.isEmpty {
                channelSummary = trimmed
            }
        }
        currentText = ""
    }

    private static func stripHTML(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let withoutTags = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&quot;", "\""),
            ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">")
        ]
        var result = withoutTags
        for (entity, char) in entities {
            result = result.replacingOccurrences(of: entity, with: char)
        }
        return result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formatDuration(_ raw: String) -> String? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if clean.contains(":") {
            let parts = clean.split(separator: ":").map(String.init)
            if parts.count == 3, parts[0] == "00" || parts[0] == "0" {
                return "\(parts[1]):\(parts[2])"
            }
            return clean
        }
        guard let total = Int(clean), total > 0 else { return nil }
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        } else {
            return String(format: "%d:%02d", mins, secs)
        }
    }

    private static func formatPubDate(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "yyyy-MM-dd'T'HH:mm:ssZ"
        ]
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            parser.dateFormat = fmt
            if let date = parser.date(from: clean) {
                let out = DateFormatter()
                out.locale = LanguageBundle.locale
                out.dateStyle = .medium
                out.timeStyle = .none
                return out.string(from: date)
            }
        }
        return String(clean.prefix(16))
    }
}

// MARK: - Main Podcasts Screen

struct PodcastsScreen: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player

    @State private var service = PodcastService.shared
    @State private var selectedChip: PodcastTopicChip = .saudiTop
    @State private var query = ""
    @State private var selectedShow: PodcastShow?
    @State private var searchTask: Task<Void, Never>?

    private var isArabic: Bool {
        LanguageBundle.locale.language.languageCode?.identifier == "ar"
    }

    private var palette: BackdropPalette {
        BackdropPalette.resolve(from: settings)
    }

    private var displayedShows: [PodcastShow] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? service.topicShows : service.searchResults
    }

    var body: some View {
        let isDark = palette.prefersDarkChrome
        let primaryInk: Color = isDark ? .white : .primary
        let secondaryInk: Color = isDark ? Color.white.opacity(0.68) : .secondary

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                searchHeader(isDark: isDark, primaryInk: primaryInk, secondaryInk: secondaryInk)

                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    topicChipsRow(isDark: isDark, primaryInk: primaryInk)

                    if !service.followedShows.isEmpty {
                        followedSection(isDark: isDark, primaryInk: primaryInk, secondaryInk: secondaryInk)
                    }
                }

                showsGridSection(isDark: isDark, primaryInk: primaryInk, secondaryInk: secondaryInk)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 120)
        }
        .navigationTitle(isArabic ? "البودكاست" : "Podcasts")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(item: $selectedShow) { show in
            PodcastShowDetailScreen(show: show)
        }
        .refreshable {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await service.loadTopic(selectedChip, forceRefresh: true)
            } else {
                await service.performSearch(query: query)
            }
        }
        .task(id: selectedChip) {
            guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            await service.loadTopic(selectedChip)
        }
        .onChange(of: query) { _, next in
            searchTask?.cancel()
            let trimmed = next.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                service.searchResults = []
                return
            }
            searchTask = Task {
                try? await Task.sleep(for: .milliseconds(340))
                guard !Task.isCancelled else { return }
                await service.performSearch(query: trimmed)
            }
        }
    }

    private func searchHeader(isDark: Bool, primaryInk: Color, secondaryInk: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(secondaryInk)

            TextField(
                isArabic ? "ابحث عن أي بودكاست عربي أو عالمي (فنجان، جناية، أريكة...)" : "Search Arabic or global podcasts…",
                text: $query
            )
            .font(AppTheme.Typeface.styled(.body, .regular))
            .foregroundStyle(primaryInk)
            .submitLabel(.search)
            .onSubmit {
                searchTask?.cancel()
                Task { await service.performSearch(query: query) }
            }

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(secondaryInk)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.10) : Color.white.opacity(0.56))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.06), lineWidth: 0.7)
        )
    }

    private func topicChipsRow(isDark: Bool, primaryInk: Color) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PodcastTopicChip.allCases) { chip in
                    let active = selectedChip == chip
                    Button {
                        Haptics.shared.play(.select)
                        selectedChip = chip
                    } label: {
                        Text(chip.title(arabic: isArabic))
                            .font(AppTheme.Typeface.styled(.subheadline, active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : primaryInk.opacity(0.85))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(active ? palette.accentColor : (isDark ? Color.white.opacity(0.10) : Color.white.opacity(0.52)))
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.06), lineWidth: active ? 0 : 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func followedSection(isDark: Bool, primaryInk: Color, secondaryInk: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isArabic ? "بودكاستاتك المتابَعة" : "Followed Shows")
                .font(AppTheme.Typeface.styled(.title3, .bold))
                .foregroundStyle(primaryInk)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(service.followedShows) { show in
                        Button {
                            Haptics.shared.play(.tap)
                            selectedShow = show
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ArtworkImage(show.artworkURL, pixels: 320, cornerRadius: 16, placeholderSymbol: "mic.fill")
                                    .frame(width: 132, height: 132)
                                    .shadow(color: .black.opacity(0.14), radius: 8, y: 4)

                                Text(show.title)
                                    .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)
                                    .frame(width: 132, alignment: .leading)

                                Text(show.author)
                                    .font(AppTheme.Typeface.styled(.caption, .regular))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
                                    .frame(width: 132, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func showsGridSection(isDark: Bool, primaryInk: Color, secondaryInk: Color) -> some View {
        let heading = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? selectedChip.title(arabic: isArabic)
            : (isArabic ? "نتائج البحث" : "Search Results")

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(heading)
                    .font(AppTheme.Typeface.styled(.title3, .bold))
                    .foregroundStyle(primaryInk)
                Spacer()
                if service.isLoadingShows {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if service.isLoadingShows && displayedShows.isEmpty {
                HStack {
                    Spacer()
                    ProgressView()
                        .padding(.vertical, 44)
                    Spacer()
                }
            } else if displayedShows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "mic.slash")
                        .font(.system(size: 34))
                        .foregroundStyle(secondaryInk)
                    Text(service.errorMessage ?? (isArabic ? "لا توجد نتائج مطابقة" : "No matching podcasts found"))
                        .font(AppTheme.Typeface.styled(.subheadline, .regular))
                        .foregroundStyle(secondaryInk)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 156, maximum: 210), spacing: 16)],
                    spacing: 20
                ) {
                    ForEach(displayedShows) { show in
                        Button {
                            Haptics.shared.play(.tap)
                            selectedShow = show
                        } label: {
                            PodcastShowCard(
                                show: show,
                                isFollowed: service.isFollowed(show),
                                isDark: isDark,
                                accent: palette.accentColor
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct PodcastShowCard: View {
    let show: PodcastShow
    let isFollowed: Bool
    let isDark: Bool
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    ArtworkImage(show.artworkURL, pixels: 400, cornerRadius: 18, placeholderSymbol: "mic.fill")
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if isFollowed {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white, accent)
                            .padding(8)
                    }
                }
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)

            Text(show.title)
                .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                .foregroundStyle(isDark ? .white : .primary)
                .lineLimit(1)

            Text(show.author.isEmpty ? (show.genre ?? "") : show.author)
                .font(AppTheme.Typeface.styled(.caption, .regular))
                .foregroundStyle(isDark ? Color.white.opacity(0.66) : .secondary)
                .lineLimit(1)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.07) : Color.white.opacity(0.46))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.05), lineWidth: 0.6)
        )
    }
}

// MARK: - Show Detail & Episode Player

struct PodcastShowDetailScreen: View {
    let show: PodcastShow

    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player

    @State private var service = PodcastService.shared
    @State private var episodes: [PodcastEpisode] = []
    @State private var channelSummary: String?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var isArabic: Bool {
        LanguageBundle.locale.language.languageCode?.identifier == "ar"
    }

    private var palette: BackdropPalette {
        BackdropPalette.resolve(from: settings)
    }

    var body: some View {
        let isDark = palette.prefersDarkChrome
        let primaryInk: Color = isDark ? .white : .primary
        let secondaryInk: Color = isDark ? Color.white.opacity(0.70) : .secondary
        let followed = service.isFollowed(show)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                headerCard(isDark: isDark, primaryInk: primaryInk, secondaryInk: secondaryInk, followed: followed)

                if isLoading {
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            ProgressView()
                            Text(isArabic ? "جاري جلب الحلقات..." : "Loading episodes…")
                                .font(AppTheme.Typeface.styled(.caption, .regular))
                                .foregroundStyle(secondaryInk)
                        }
                        .padding(.vertical, 48)
                        Spacer()
                    }
                } else if let errorMessage, episodes.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 30))
                            .foregroundStyle(secondaryInk)
                        Text(errorMessage)
                            .font(AppTheme.Typeface.styled(.subheadline, .regular))
                            .foregroundStyle(secondaryInk)
                            .multilineTextAlignment(.center)
                        Button(isArabic ? "إعادة المحاولة" : "Retry") {
                            Task { await loadFeed(force: true) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accentColor)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    Text(isArabic ? "الحلقات (\(episodes.count))" : "Episodes (\(episodes.count))")
                        .font(AppTheme.Typeface.styled(.headline, .bold))
                        .foregroundStyle(primaryInk)
                        .padding(.top, 4)

                    ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                        episodeRow(
                            episode: episode,
                            index: index,
                            isDark: isDark,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk
                        )
                    }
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
        .navigationTitle(show.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await loadFeed(force: true)
        }
        .task(id: show.id) {
            await loadFeed(force: false)
        }
    }

    private func headerCard(isDark: Bool, primaryInk: Color, secondaryInk: Color, followed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                ArtworkImage(show.artworkURL, pixels: 400, cornerRadius: 20, placeholderSymbol: "mic.fill")
                    .frame(width: 124, height: 124)
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 5)

                VStack(alignment: .leading, spacing: 6) {
                    if let genre = show.genre, !genre.isEmpty {
                        Text(genre)
                            .font(AppTheme.Typeface.styled(.caption, .semibold))
                            .foregroundStyle(palette.accentColor)
                    }

                    Text(show.title)
                        .font(AppTheme.Typeface.styled(.title3, .bold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(2)

                    if !show.author.isEmpty {
                        Text(show.author)
                            .font(AppTheme.Typeface.styled(.subheadline, .regular))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }

                    HStack(spacing: 10) {
                        if !episodes.isEmpty {
                            Button {
                                Haptics.shared.play(.tap)
                                playEpisode(at: 0)
                            } label: {
                                Label(isArabic ? "أحدث حلقة" : "Play Latest", systemImage: "play.fill")
                                    .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(Capsule(style: .continuous).fill(palette.accentColor))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            Haptics.shared.play(.select)
                            service.toggleFollow(show)
                        } label: {
                            Label(
                                followed ? (isArabic ? "متابَع" : "Following") : (isArabic ? "متابعة" : "Follow"),
                                systemImage: followed ? "checkmark" : "plus"
                            )
                            .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                            .foregroundStyle(primaryInk)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isDark ? Color.white.opacity(0.12) : Color.white.opacity(0.65))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }

            if let desc = channelSummary ?? show.summary, !desc.isEmpty {
                Text(desc)
                    .font(AppTheme.Typeface.styled(.footnote, .regular))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(3)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.52))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.06), lineWidth: 0.7)
        )
    }

    private func episodeRow(episode: PodcastEpisode, index: Int, isDark: Bool,
                            primaryInk: Color, secondaryInk: Color) -> some View {
        let videoKey = "podcast:\(episode.audioURL)"
        let isCurrent = player.currentSong?.videoId == videoKey
        let isPlayingNow = isCurrent && player.isPlaying

        return Button {
            Haptics.shared.play(.tap)
            if isCurrent {
                if player.isPlaying { player.pause() } else { player.play() }
            } else {
                playEpisode(at: index)
            }
        } label: {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    Circle()
                        .fill(isCurrent ? palette.accentColor : (isDark ? Color.white.opacity(0.12) : palette.accentColor.opacity(0.16)))
                        .frame(width: 42, height: 42)
                    Image(systemName: isPlayingNow ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(isCurrent ? .white : (isDark ? .white : palette.accentColor))
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if !episode.publishedText.isEmpty {
                            Text(episode.publishedText)
                        }
                        if let dur = episode.durationText, !dur.isEmpty {
                            if !episode.publishedText.isEmpty { Text("·") }
                            Text(dur)
                        }
                    }
                    .font(AppTheme.Typeface.styled(.caption2, .medium))
                    .foregroundStyle(isCurrent ? palette.accentColor : secondaryInk)

                    Text(episode.title)
                        .font(AppTheme.Typeface.styled(.subheadline, .semibold))
                        .foregroundStyle(isCurrent ? palette.accentColor : primaryInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if !episode.subtitle.isEmpty {
                        Text(episode.subtitle)
                            .font(AppTheme.Typeface.styled(.caption, .regular))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        isCurrent
                            ? palette.accentColor.opacity(isDark ? 0.22 : 0.14)
                            : (isDark ? Color.white.opacity(0.07) : Color.white.opacity(0.46))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isCurrent
                            ? palette.accentColor.opacity(0.45)
                            : (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.05)),
                        lineWidth: 0.7
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func playEpisode(at index: Int) {
        let queue = episodes.map { $0.asSong(in: show) }
        guard queue.indices.contains(index) else { return }
        _ = player.play(queue, startAt: index)
    }

    private func loadFeed(force: Bool) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result = try await service.episodes(for: show, forceRefresh: force)
            channelSummary = result.summary
            episodes = result.episodes
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }
}
