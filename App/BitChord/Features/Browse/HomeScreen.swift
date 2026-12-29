import BitChordCore
import InnerTube
import os
import PlaybackQueue
import Replay
import SwiftUI

private let homeScreenLog = Logger(subsystem: "com.music.bitchord", category: "HomeScreen")

/// Home (ports ui/screens/HomeScreen.kt and how MainActivity.kt places it on the Home tab).
///
/// The header, optional sign-in banner and category chips precede the feed. Selecting a category
/// replaces Speed dial, Top Picks and the regular shelves until the listener clears it.
/// Recents keeps its own layout toggle. With no leading section, the first shelf uses large cards.
/// More shelves load near the end, and pulling down refreshes in place.
///
/// Tapping a song card plays it as a one-off (MainActivity's `playRadio`: it plays, the listener's
/// queue follows, AutoPlay carries on); tapping any other card opens its page. Holding a card opens
/// the song or album/playlist menu (none for artists). There is no toolbar of its own: the shared
/// top bar is the only chrome.
struct HomeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var categoryFeed: HomeFeedModel?
    @State private var categoryTask: Task<Void, Never>?
    @State private var topPicks = TopPicksModel()
    @State private var homeMoods = TopPickMood.coreMoods.shuffled()
    @State private var replayYear: ReplayYearModel?
    @State private var presentedReplayYear: PresentedReplayYear?
    @State private var isScrolling = false
    /// The shelves on screen (by `feedKey`), so paging only runs while the tail is in view.
    @State private var onScreen: Set<String> = []
    @State private var contentWidth: CGFloat = UIScreen.main.bounds.width

    private var homeFeed: HomeFeedModel { model.homeFeed }
    private var feed: HomeFeedModel { categoryFeed ?? homeFeed }
    private var showTopPicks: Bool {
        categoryFeed == nil && !settings.hideTopPicks && settings.homeLayout.isVisible(HomeLayout.topPicks)
    }
    private var loadingRecents: Bool {
        !settings.hideRecents && settings.homeLayout.isVisible(HomeLayout.recents) && feed.recentlyPlayedLoading
    }

    var body: some View {
        ScrollViewReader { proxy in
            homeScroll
                .onChange(of: categoryFeed?.category) { _, _ in
                    proxy.scrollTo("home.top", anchor: .top)
                }
        }
    }

    private var homeScroll: some View {
        let state = feed.state
        let sections = HomeFeedSections(feed: feed, settings: settings)
        let defaultOrder = settings.homeLayout.sections.isEmpty
        let dialLoading = defaultOrder && categoryFeed == nil && settings.homeSpeedDial &&
            feed.awaitingInitialHome && sections.speedDialKey == nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                homeHeader.id("home.top")
                if !settings.hideHomeChips, !homeFeed.chips.isEmpty {
                    HomeChipRow(chips: homeFeed.chips, selected: categoryFeed?.category, onSelect: selectCategory)
                }
                if dialLoading {
                    SpeedDialShelf(shelf: nil, width: contentWidth,
                                   onOpen: { openItem($0, shelfTitle: L10n.speedDial) }, onMenu: openMenu)
                }
                if state.value == nil, defaultOrder || state.errorMessage != nil { topPicksSection }
                // Each state gets a container of its own. The shell's version switched states
                // inside one LazyVStack, skeletons as `ForEach(0..<4, id: \.self)` and shelves as
                // `ForEach(…, id: \.offset)`: the same ids, so the lazy stack kept the skeleton
                // rows it already had and Home stayed on its skeleton over a loaded feed.
                switch state {
                case .loading:
                    VStack(alignment: .leading, spacing: 0) {
                        if defaultOrder && loadingRecents {
                            RecentsSkeleton(listLayout: settings.homeRecentsViewType == .list, width: contentWidth)
                            // Recents owns the leading layout while it loads, so the feed
                            // behind it starts with ordinary shelves rather than a hero.
                            FeedSkeleton(firstIsHero: false, width: contentWidth)
                        } else {
                            FeedSkeleton(firstIsHero: categoryFeed == nil && !showTopPicks && !dialLoading, width: contentWidth)
                        }
                    }
                    .transition(.opacity)
                case .error(let message):
                    BrowseMessage(message: message, actionTitle: L10n.retry) { reload() }
                    // The feed needs a connection; what's already on the device doesn't.
                    Button(DownloadsText.offlineBackup) { model.router.open(.offlineBackup) }
                        .font(BrowseFont.title)
                        .buttonStyle(MonochromeCapsuleButtonStyle())
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("home.offlineBackup")
                case .success:
                    shelfList(sections, width: contentWidth)
                }
            }
            .frame(width: contentWidth, alignment: .leading)
            .padding(.bottom, 16)
        }
        .collectionsListBottomInset()
        .modifier(ScrollPauseTrackingModifier(isScrolling: $isScrolling))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 0 { contentWidth = width }
        }
        .refreshable {
            if let categoryFeed {
                await Task { await categoryFeed.loadCategory(model.repository) }.value
                return
            }
            // Give each Home refresh a different leading card, even if the shuffle repeats it.
            var nextMoods = homeMoods.shuffled()
            if nextMoods.count > 1, nextMoods.first == homeMoods.first {
                nextMoods.swapAt(0, 1)
            }
            homeMoods = nextMoods
            await homeFeed.refresh(model.repository, listener: nil, signedIn: false)
            refreshTopPicks(force: true)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            #if DEBUG
            if BrowseDebugLaunch.take("explore") != nil || BrowseDebugLaunch.target == "moodGenre" {
                model.router.select(.explore)
            } else if BrowseDebugLaunch.target?.hasPrefix("radio") == true {
                model.router.select(.radio)
                if BrowseDebugLaunch.target == "radio" { _ = BrowseDebugLaunch.take("radio") }
            } else if let query = BrowseDebugLaunch.take("search:") {
                model.router.select(.search)
                model.router.pendingSearch = AppRouter.PendingSearch(query: query, play: false)
            } else if BrowseDebugLaunch.target?.hasPrefix("typing:") == true {
                model.router.select(.search)
            } else if BrowseDebugLaunch.take("recents") != nil {
                for song in BrowseDebugLaunch.sampleRecents { model.searchHistory.record(SearchHistoryEntity(song: song)) }
                model.searchHistory.record(SearchHistoryEntity(item: BrowseItem(
                    browseId: "UC_kRDKYrUlrbtrSiyu5Tflg", title: "Daft Punk", subtitle: "", thumbnailUrl: nil, type: .artist)))
                model.router.select(.search)
            }
            if SocialDebugLaunch.yearSlideIndex != nil && presentedReplayYear == nil {
                presentedReplayYear = PresentedReplayYear(model: SocialSamples.yearModel())
            }
            #endif
        }
        .task {
            if !homeFeed.isLoaded(for: nil) {
                selectCategory(nil)
                reload()
            }
            refreshReplayBadge()
            refreshTopPicks()
        }
        .onChange(of: homeFeed.chips) { _, chips in
            // A regular Home refresh can finish after the listener has picked a category.
            if let selected = categoryFeed?.category, !chips.contains(selected) {
                selectCategory(nil)
            }
        }
        .onChange(of: settings.hideHomeChips, initial: true) { _, hidden in
            if hidden, categoryFeed != nil { selectCategory(nil) }
        }
        .onChange(of: homeFeed.state.value?.count ?? 0) { _, _ in
            refreshTopPicks()
        }
        .onChange(of: showTopPicks) { _, visible in
            if visible { refreshTopPicks() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshReplayBadge()
                refreshTopPicks()
            }
        }
        .fullScreenCover(item: $presentedReplayYear) { presented in
            ReplayYearStories(year: presented.model) {
                presentedReplayYear = nil
            }
        }
        // A container: without this the screen identifier lands on every child and hides theirs.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.home")
    }

    private var homeHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            WaveMark(height: 31, tint: .primary)
            if let badge = replayBadge {
                ReplayYearButton(badge: badge, height: 22) {
                    guard let replayYear else { return }
                    model.player.pause()
                    presentedReplayYear = PresentedReplayYear(model: replayYear)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, BrowseMetrics.gutter)
        .padding(.top, 2)
        .padding(.bottom, 14)
        .accessibilityIdentifier("home.header")
    }

    @ViewBuilder
    private var topPicksSection: some View {
        if showTopPicks {
            if let picks = topPicks.picks, !picks.isEmpty {
                TopPicksShelf(
                    picks: picks,
                    width: contentWidth,
                    listenerName: nil,
                    pausedForScroll: isScrolling,
                    onTap: openTopPick,
                    onMenu: openTopPickMenu
                )
            } else if topPicks.picks == nil && topPicks.loading {
                TopPicksSkeletonShelf(width: contentWidth)
            }
        }
    }

    private var replayBadge: ReplayYearBadge? {
        guard let replayYear else { return nil }
        return ReplayYearBadge(
            year: replayYear.year,
            artworkUrl: replayYear.summary.songs.first?.song.thumbnailUrl,
            contentDescription: BrowseStrings.replayYearOpen(String(replayYear.year))
        )
    }

    private func refreshReplayBadge() {
        guard let shownYear = ReplayYearModel.yearShown() else {
            replayYear = nil
            return
        }
        let stats = model.replayStats
        let facts = model.replayFacts
        Task {
            do {
                try await Task.sleep(for: .milliseconds(replayYear == nil ? 900 : 0))
                let built = await Task.detached(priority: .userInitiated) {
                    let data = stats.yearData(for: shownYear)
                    return data.summary.isEmpty ? nil : ReplayYearModel(data: data, facts: facts)
                }.value
                guard !Task.isCancelled else { return }
                replayYear = built
            } catch is CancellationError {
                return
            } catch {
                homeScreenLog.debug("Replay year badge refresh failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func refreshTopPicks(force: Bool = false) {
        guard showTopPicks else { return }
        topPicks.loadIfNeeded(
            catalog: model.repository,
            homeShelves: homeFeed.state.value ?? [],
            listener: nil,
            signedIn: false,
            stats: model.replayStats,
            force: force
        )
    }

    private func shelfList(_ sections: HomeFeedSections, width: CGFloat) -> some View {
        let shelves = sections.shelves
        let rows = sections.rows.filter {
            $0.key != HomeLayout.topPicks || topPicks.loading || !(topPicks.picks?.isEmpty ?? true)
        }
        return LazyVStack(alignment: .leading, spacing: 0) {
            if categoryFeed != nil, shelves.isEmpty, feed.continuation == nil {
                BrowseMessage(message: L10n.homeChipEmpty)
            }
            ForEach(rows) { row in
                if row.key == HomeLayout.topPicks {
                    topPicksSection
                } else if row.key == HomeLayout.moods {
                    moodShelf
                } else if let index = sections.shelfIndices[row.key] {
                    let shelf = shelves[index]
                    shelfView(shelf, width: width, first: row.key == rows.first?.key,
                              speedDial: row.key == sections.speedDialKey)
                        .onAppear {
                            onScreen.insert(shelf.feedKey)
                            loadMoreIfNearEnd()
                        }
                        .onDisappear { onScreen.remove(shelf.feedKey) }
                        .prefetchingShelfCovers(after: index, in: shelves)
                } else if row.key == HomeLayout.recents && loadingRecents {
                    RecentsSkeleton(listLayout: settings.homeRecentsViewType == .list, width: width)
                }
            }
            if feed.loadingMore {
                ShelfCardsSkeleton()
            } else if let categoryFeed, categoryFeed.pageFailed {
                Button(L10n.retry) {
                    Task { await categoryFeed.loadMore(model.repository) }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
            }
        }
        .id(categoryFeed?.category)
        .onChange(of: shelves.map(\.feedKey), initial: true) { _, _ in
            loadMoreIfNearEnd()
        }
        .onChange(of: feed.loadingMore) { _, busy in
            // A page that settled with the tail still on screen asks for the next one straight
            // away (HomeScreen.kt restarts its check on `loadingMore`). Only with the tail in view:
            // asking whenever a page settled would walk the whole feed with the reader at the top.
            if !busy && !feed.pageFailed { loadMoreIfNearEnd() }
        }
        .onChange(of: feed.refreshing) { _, busy in
            if !busy { loadMoreIfNearEnd() }
        }
        .onChange(of: feed.continuation) { _, token in
            if token != nil { loadMoreIfNearEnd() }
        }
    }

    @ViewBuilder
    private var moodShelf: some View {
        if categoryFeed == nil && !settings.hideHomeMoods {
            FindYourMoodShelf(
                moods: homeMoods,
                onMoodTap: { mood, title in
                    openTopPick(TopPicksModel.moodStation(for: mood), title: title)
                },
                onShowAll: { model.router.open(.moodGrid) }
            )
        }
    }

    @ViewBuilder
    private func shelfView(_ shelf: HomeShelf, width: CGFloat, first: Bool, speedDial: Bool) -> some View {
        let open: (ShelfItem) -> Void = { item in openItem(item, shelfTitle: shelf.title) }
        if speedDial {
            SpeedDialShelf(shelf: shelf, width: width,
                           onOpen: { openItem($0, shelfTitle: L10n.speedDial) }, onMenu: openMenu)
        } else if categoryFeed == nil && HomeLayout.shelfKey(shelf.title) == HomeLayout.recents {
            RecentShelf(shelf: shelf, width: width, onOpen: open, onMenu: openMenu)
        } else if first && categoryFeed == nil {
            HeroShelf(shelf: shelf, width: width, onOpen: open, onMenu: openMenu)
        } else {
            HomeShelfRow(shelf: shelf, onOpen: open, onMenu: openMenu)
        }
    }

    private func selectCategory(_ chip: HomeChip?) {
        categoryTask?.cancel()
        categoryTask = nil
        onScreen.removeAll()
        guard let chip else {
            categoryFeed = nil
            return
        }
        let page = HomeFeedModel(category: chip)
        categoryFeed = page
        let catalog = model.repository
        categoryTask = Task { await page.loadCategory(catalog) }
    }

    private func reload() {
        if let chip = categoryFeed?.category {
            selectCategory(chip)
            return
        }
        let catalog = model.repository
        let listener: String? = nil
        let signedIn = false
        onScreen.removeAll()
        // Unstructured, like Android's viewModelScope: leaving the tab mid-load must not cancel
        // the requests and strand the page on its skeleton.
        Task { await homeFeed.load(catalog, listener: listener, signedIn: signedIn) }
    }

    /// HomeScreen.kt's paging check: nothing in flight (a continuation page or a first-page
    /// request), a page left to ask for, and one of the last three shelves on screen.
    private func loadMoreIfNearEnd() {
        let page = feed
        guard !page.loadingMore, !page.refreshing, page.continuation != nil else { return }
        if page.category != nil && page.pageFailed { return }
        let shelves = HomeFeedSections(feed: page, settings: settings).shelves
        guard shelves.isEmpty || shelves.suffix(3).contains(where: { onScreen.contains($0.feedKey) }) else { return }
        let catalog = model.repository
        Task { await page.loadMore(catalog) }
    }

    /// MainActivity's Home `onItemClick`: a song card starts a one-off from itself; any other card
    /// opens its page.
    private func openItem(_ item: ShelfItem, shelfTitle: String) {
        BrowseNavigator(app: model).openCard(item, source: QueueSource(title: shelfTitle, type: .home))
    }

    /// MainActivity's `onShelfLongPress`.
    private func openMenu(_ item: ShelfItem) {
        BrowseNavigator(app: model).openCardMenu(item)
    }

    private func openTopPick(_ pick: TopPick, title: String) {
        if pick.kind == .latestRelease, let browseId = pick.browseId {
            let item = BrowseItem(
                browseId: browseId,
                title: pick.title,
                subtitle: pick.subtitle,
                thumbnailUrl: pick.images.first,
                type: BrowseType.of(browseId: browseId)
            )
            model.router.open(AppRoute.item(item))
            return
        }
        let catalog = model.repository
        let signedIn = false
        Task {
            let songs = await TopPicksModel.stationQueue(for: pick, catalog: catalog, signedIn: signedIn)
            guard !Task.isCancelled else { return }
            if songs.isEmpty {
                model.player.notice = QueueNotice(message: L10n.couldntLoadTracks, symbol: AppSymbol.error)
                homeScreenLog.debug("Top Pick station queue returned empty for \(title, privacy: .public)")
            } else {
                model.player.play(songs, source: QueueSource(title: title, type: .home))
            }
        }
    }

    private func openTopPickMenu(_ pick: TopPick) {
        guard pick.kind == .latestRelease, let browseId = pick.browseId else { return }
        let item = ShelfItem(
            title: pick.title,
            subtitle: pick.subtitle,
            thumbnailUrl: pick.images.first,
            videoId: nil,
            browseId: browseId
        )
        BrowseNavigator(app: model).openCardMenu(item)
    }
}

private struct PresentedReplayYear: Identifiable {
    let id = UUID()
    let model: ReplayYearModel
}

private struct ScrollPauseTrackingModifier: ViewModifier {
    @Binding var isScrolling: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                let scrolling = phase.isScrolling
                if scrolling != isScrolling {
                    isScrolling = scrolling
                }
            }
        } else {
            content
        }
    }
}

extension HomeShelf {
    /// A shelf's identity in a feed: titles are unique there (the feed de-duplicates by title).
    var feedKey: String { title.lowercased() }
}

/// Common.kt's `MessageState`: a centred line of text and, optionally, one action under it.
struct BrowseMessage: View {
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 16) {
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, BrowseMetrics.gutter + 12)
        .padding(.vertical, 48)
        .accessibilityIdentifier("browse.message")
    }
}

/// Six visual backdrop stages driving the dual-corner Porcelain Rose Oklab silk field.
enum BackdropStage: Equatable, Sendable {
    case home
    case radio
    case explore
    case libraryLight
    case playlistsFull
    case search

    enum Side: Equatable, Sendable {
        case right, left, neutral
    }

    var side: Side {
        switch self {
        case .home, .radio: .right
        case .explore, .libraryLight, .playlistsFull: .left
        case .search: .neutral
        }
    }
}

/// Six-parameter animatable pose for two independent corner auras, silk wave billow, and Search blackout.
struct SilkPose: Equatable, Sendable {
    var rightReach: Double
    var rightDepth: Double
    var leftReach: Double
    var leftDepth: Double
    var silkWave: Double
    var noirVeil: Double

    static func forStage(_ stage: BackdropStage) -> SilkPose {
        switch stage {
        case .home:
            SilkPose(rightReach: 1.04, rightDepth: 1.02, leftReach: 0.48, leftDepth: 0.00, silkWave: 0.0, noirVeil: 0.0)
        case .radio:
            SilkPose(rightReach: 0.64, rightDepth: 0.70, leftReach: 0.48, leftDepth: 0.00, silkWave: 0.0, noirVeil: 0.0)
        case .explore:
            SilkPose(rightReach: 0.48, rightDepth: 0.00, leftReach: 0.50, leftDepth: 0.44, silkWave: 0.0, noirVeil: 0.0)
        case .libraryLight:
            SilkPose(rightReach: 0.48, rightDepth: 0.00, leftReach: 0.66, leftDepth: 0.72, silkWave: 0.0, noirVeil: 0.0)
        case .playlistsFull:
            SilkPose(rightReach: 0.48, rightDepth: 0.00, leftReach: 1.04, leftDepth: 1.02, silkWave: 0.0, noirVeil: 0.0)
        case .search:
            SilkPose(rightReach: 0.60, rightDepth: 0.45, leftReach: 0.60, leftDepth: 0.45, silkWave: 0.0, noirVeil: 1.0)
        }
    }
}

/// Smoothly animated 2D Liquid Silk dual-aura backdrop using the Porcelain Rose palette
/// (`#F9DCEC` → `#4A4147`) interpolated via a degree-4 Bernstein Bézier curve in Oklab space.
struct HomeBackdropView: View {
    var pose: SilkPose = .forStage(.home)

    static func scrimColor(for stage: BackdropStage) -> Color {
        switch stage {
        case .search: .black
        case .radio, .explore, .libraryLight: AppTheme.porcelainRose
        case .home, .playlistsFull: AppTheme.fadedMauve
        }
    }

    var body: some View {
        Color.clear
            .modifier(SilkAuraModifier(pose: pose))
            .ignoresSafeArea()
    }
}

private struct SilkAuraModifier: ViewModifier, Animatable {
    var pose: SilkPose

    typealias AnimatableData = AnimatablePair<
        AnimatablePair<Double, Double>,
        AnimatablePair<
            AnimatablePair<Double, Double>,
            AnimatablePair<Double, Double>
        >
    >

    var animatableData: AnimatableData {
        get {
            AnimatablePair(
                AnimatablePair(pose.rightReach, pose.rightDepth),
                AnimatablePair(
                    AnimatablePair(pose.leftReach, pose.leftDepth),
                    AnimatablePair(pose.silkWave, pose.noirVeil)
                )
            )
        }
        set {
            pose = SilkPose(
                rightReach: newValue.first.first,
                rightDepth: newValue.first.second,
                leftReach: newValue.second.first.first,
                leftDepth: newValue.second.first.second,
                silkWave: newValue.second.second.first,
                noirVeil: newValue.second.second.second
            )
        }
    }

    /// Precomputed Oklab stops for `#F9DCEC`, `#C7B3BE`, `#9C8A95`, `#70626B`, `#4A4147`.
    private static let oklabStops: [(Double, Double, Double)] = [
        (0.92288, 0.03651, -0.01081),
        (0.78697, 0.02621, -0.00779),
        (0.65301, 0.02509, -0.00877),
        (0.51254, 0.02100, -0.00802),
        (0.38659, 0.01453, -0.00592)
    ]

    private static let invSqrt2 = 0.7071067811865476

    private static func linearToSRGB(_ c: Double) -> Double {
        let clamped = max(0.0, min(1.0, c))
        return clamped <= 0.0031308
            ? 12.92 * clamped
            : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
    }

    private static func oklabToColor(l: Double, a: Double, b: Double) -> Color {
        let lRoot = l + 0.3963377774 * a + 0.2158037573 * b
        let mRoot = l - 0.1055613458 * a - 0.0638541728 * b
        let sRoot = l - 0.0894841775 * a - 1.2914855480 * b

        let lLin = lRoot * lRoot * lRoot
        let mLin = mRoot * mRoot * mRoot
        let sLin = sRoot * sRoot * sRoot

        let rLin =  4.0767416621 * lLin - 3.3077115913 * mLin + 0.2309699292 * sLin
        let gLin = -1.2684380046 * lLin + 2.6097574011 * mLin - 0.3413193965 * sLin
        let bLin = -0.0041960863 * lLin - 0.7034186147 * mLin + 1.7076147010 * sLin

        return Color(
            .sRGB,
            red: linearToSRGB(rLin),
            green: linearToSRGB(gLin),
            blue: linearToSRGB(bLin),
            opacity: 1.0
        )
    }

    private static func cornerWeight(xr: Double, yr: Double, reach: Double, depth: Double) -> Double {
        guard depth > 1e-4 else { return 0.0 }
        let safeReach = max(0.05, reach)
        let dIn = max(0.0, (xr + yr) * invSqrt2)
        let dWing = (xr - yr) * invSqrt2
        let sigIn = 0.88 * safeReach
        let sigWing = 1.45 * safeReach
        return max(0.0, depth) * exp(-(dIn * dIn) / (sigIn * sigIn) - (dWing * dWing) / (sigWing * sigWing))
    }

    static func colorAt(x: Double, y: Double, pose: SilkPose) -> Color {
        let wr = cornerWeight(xr: 1.03 - x, yr: 1.03 - y, reach: pose.rightReach, depth: pose.rightDepth)
        let wl = cornerWeight(xr: x + 0.03, yr: 1.03 - y, reach: pose.leftReach, depth: pose.leftDepth)

        let wave = max(-1.2, min(1.2, pose.silkWave))
        let ribbon: Double
        if abs(wave) > 1e-4 {
            let crestX = 0.5 + 0.22 * wave
            let dx = (x - crestX) / 0.34
            let dy = (y - 0.62) / 0.44
            ribbon = 0.13 * min(1.0, abs(wave)) * exp(-(dx * dx) - (dy * dy))
        } else {
            ribbon = 0.0
        }

        let wRaw = 1.0 - (1.0 - min(1.0, wr)) * (1.0 - min(1.0, wl)) * (1.0 - min(1.0, ribbon))
        let w = max(0.0, min(1.0, wRaw))
        let inv = 1.0 - w

        // Degree-4 Bernstein Bézier curve in Oklab (C-infinity smooth across all 5 palette stops).
        let b0 = inv * inv * inv * inv
        let b1 = 4.0 * inv * inv * inv * w
        let b2 = 6.0 * inv * inv * w * w
        let b3 = 4.0 * inv * w * w * w
        let b4 = w * w * w * w

        let s = oklabStops
        let noirScale = 1.0 - max(0.0, min(1.0, pose.noirVeil))
        let l = (b0 * s[0].0 + b1 * s[1].0 + b2 * s[2].0 + b3 * s[3].0 + b4 * s[4].0) * noirScale
        let a = (b0 * s[0].1 + b1 * s[1].1 + b2 * s[2].1 + b3 * s[3].1 + b4 * s[4].1) * noirScale
        let b = (b0 * s[0].2 + b1 * s[1].2 + b2 * s[2].2 + b3 * s[3].2 + b4 * s[4].2) * noirScale
        return oklabToColor(l: l, a: a, b: b)
    }

    private func meshPayload() -> (points: [SIMD2<Float>], colors: [Color]) {
        let count = 6
        var points: [SIMD2<Float>] = []
        var colors: [Color] = []
        points.reserveCapacity(count * count)
        colors.reserveCapacity(count * count)

        let wClamped = max(-1.2, min(1.2, pose.silkWave))
        for row in 0..<count {
            let v = Double(row) / 5.0
            for col in 0..<count {
                let u = Double(col) / 5.0
                let px: Double
                let py: Double
                if row == 0 || row == count - 1 || col == 0 || col == count - 1 {
                    px = u
                    py = v
                } else {
                    let env = sin(.pi * u) * sin(.pi * v)
                    px = u + 0.052 * wClamped * env
                    py = v - 0.026 * abs(wClamped) * env * cos(.pi * u)
                }
                points.append(SIMD2<Float>(Float(px), Float(py)))
                colors.append(Self.colorAt(x: px, y: py, pose: pose))
            }
        }
        return (points, colors)
    }

    private func fallbackColor(weight: Double) -> Color {
        let w = max(0.0, min(1.0, weight))
        let inv = 1.0 - w
        let b0 = inv * inv * inv * inv
        let b1 = 4.0 * inv * inv * inv * w
        let b2 = 6.0 * inv * inv * w * w
        let b3 = 4.0 * inv * w * w * w
        let b4 = w * w * w * w
        let s = Self.oklabStops
        return Self.oklabToColor(
            l: b0 * s[0].0 + b1 * s[1].0 + b2 * s[2].0 + b3 * s[3].0 + b4 * s[4].0,
            a: b0 * s[0].1 + b1 * s[1].1 + b2 * s[2].1 + b3 * s[3].1 + b4 * s[4].1,
            b: b0 * s[0].2 + b1 * s[1].2 + b2 * s[2].2 + b3 * s[3].2 + b4 * s[4].2
        )
    }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            let mesh = meshPayload()
            MeshGradient(
                width: 6,
                height: 6,
                points: mesh.points,
                colors: mesh.colors,
                background: pose.noirVeil > 0.5 ? .black : AppTheme.porcelainRose,
                smoothsColors: true,
                colorSpace: .perceptual
            )
        } else {
            GeometryReader { proxy in
                let maxDim = max(proxy.size.width, proxy.size.height, 1)
                let rightDepth = max(0.0, min(1.0, pose.rightDepth))
                let leftDepth = max(0.0, min(1.0, pose.leftDepth))
                let noir = max(0.0, min(1.0, pose.noirVeil))
                ZStack {
                    AppTheme.porcelainRose
                    if rightDepth > 1e-4 {
                        RadialGradient(
                            colors: [
                                fallbackColor(weight: rightDepth),
                                fallbackColor(weight: rightDepth * 0.7),
                                fallbackColor(weight: rightDepth * 0.4),
                                .clear
                            ],
                            center: .bottomTrailing,
                            startRadius: 0,
                            endRadius: maxDim * max(0.25, pose.rightReach * 1.15)
                        )
                    }
                    if leftDepth > 1e-4 {
                        RadialGradient(
                            colors: [
                                fallbackColor(weight: leftDepth),
                                fallbackColor(weight: leftDepth * 0.7),
                                fallbackColor(weight: leftDepth * 0.4),
                                .clear
                            ],
                            center: .bottomLeading,
                            startRadius: 0,
                            endRadius: maxDim * max(0.25, pose.leftReach * 1.15)
                        )
                    }
                    if noir > 1e-4 {
                        Color.black.opacity(noir)
                    }
                }
            }
        }
    }
}


