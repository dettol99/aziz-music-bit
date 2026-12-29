import BitChordCore
import SwiftUI
import Theming

// Ports the scaffold of MainActivity.kt: four tabs (FloatingBottomBar), each with its own page
// stack, the mini player riding above the tab bar, the queue-action toast, sheets over everything,
// and Now Playing rising from the mini player.

/// The app's tab shell.
struct RootTabView: View {
    @Environment(AppRouter.self) private var router
    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(LikeState.self) private var likeState
    @Environment(SearchHistory.self) private var searchHistory
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var activeSidebarTab: SidebarTab = .home
    @State private var backdrop = TabBackdropState()
    @State private var downloadsReady = false
    @State private var activeBrowseItem: BrowseItem?
    @State private var activeBrowseAnchor: CGRect?
    @State private var activeBrowseSnapshot: UIImage?
    @State private var browseOverlayExpanded = false
    @State private var browseDismissTask: Task<Void, Never>?
    @State private var activeSongItem: Song?
    @State private var activeSongAnchor: CGRect?
    @State private var activeSongShowsPreview = true
    @State private var activeSongSnapshot: OverlayBackdropRenderer.CapturedBackdrop?
    @State private var songOverlayExpanded = false
    @State private var songDismissTask: Task<Void, Never>?

    var body: some View {
        @Bindable var router = router
        Group {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "azizLyricShot") {
                AzizLyricShotView()
            } else if Self.demoLandscape {
                // The real player at a real landscape size, turned on its side
                // because the simulator cannot be rotated from the command line:
                // CI photographs the landscape card itself, not a stand-in.
                GeometryReader { geo in
                    NowPlayingScreen()
                        .frame(width: geo.size.height, height: geo.size.width)
                        .rotationEffect(.degrees(90))
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .ignoresSafeArea()
            } else {
                tabShell
            }
            #else
            tabShell
            #endif
        }
        .overlay(alignment: .bottom) {
            if #available(iOS 26.1, *), !router.nowPlaying.isPresented {
                VStack(spacing: 8) {
                    UpdateToastOverlay(
                        bottomPadding: 0,
                        onRemindLater: { remindMeLater() },
                        onInstall: { openUpdaterFromToast() }
                    )
                    QueueNoticeOverlay(bottomPadding: 0)
                }
                .padding(.bottom, player.currentSong != nil ? 132 : 82)
            }
        }
        .overlay {
            if let activeBrowseItem {
                FrostedBrowseMenuOverlay(
                    item: activeBrowseItem,
                    sourceFrame: activeBrowseAnchor,
                    backdropSnapshot: activeBrowseSnapshot,
                    isExpanded: browseOverlayExpanded,
                    onDismiss: { router.dismissSheet() }
                )
                .allowsHitTesting(browseOverlayExpanded)
            }
        }
        .overlay {
            if let activeSongItem {
                FrostedSongMenuOverlay(
                    song: activeSongItem,
                    sourceFrame: activeSongAnchor,
                    showsPreviewCard: activeSongShowsPreview,
                    backdrop: activeSongSnapshot,
                    isExpanded: songOverlayExpanded,
                    onDismiss: { router.dismissSheet() }
                )
                .allowsHitTesting(songOverlayExpanded)
            }
        }
        .onChange(of: requestedBrowseItem, initial: true) { _, next in
            syncBrowseOverlay(for: next)
        }
        .onChange(of: requestedSongItem, initial: true) { _, next in
            syncSongOverlay(for: next)
        }
        .sheet(item: modalSheetBinding) { sheet in
            presented(SheetDestination(sheet: sheet))
        }
        .fullScreenCover(isPresented: Self.demoLandscape ? .constant(false) : router.nowPlaying.presentation) {
            // Not themed: the player is always dark, and a forced Light theme from here would
            // compete with its own `.preferredColorScheme(.dark)`.
            presented(NowPlayingScreen(), themed: false)
                // The tabs stay drawn under the player, so pulling it down shows them.
                .presentationBackground(.clear)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom }) {
            router.nowPlaying.travel = $0
        }
        .onChange(of: player.currentSong == nil) { _, nothingLoaded in
            // The queue was cleared under an open player.
            if nothingLoaded { router.nowPlaying.close() }
        }
        .environment(\.downloadsReady, downloadsReady)
        .task {
            // AppModel opens the download manager a moment after launch, off the first frame; the
            // top bar's batch indicator reads it only after that.
            try? await Task.sleep(for: .seconds(2.5))
            downloadsReady = true
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-previewUpdateToast") {
                AppUpdateService.shared.showLaunchToastIfNeeded(for: "1.3.5")
                return
            }
            #endif
            let net = model.network.status
            if net.isOnline {
                if UserDefaults.standard.bool(forKey: OnboardingScreen.doneKey) {
                    await AppUpdateService.shared.checkOnLaunch()
                }
            }
        }
        #if DEBUG
        .task {
            // Screenshot seed: `-azizDemoPlayer YES -nowPlayingOrientation landscape`
            // plays a video track and opens the player, so CI can photograph the
            // landscape card (square sleeve, artwork backdrop, lyrics) actually playing.
            guard UserDefaults.standard.bool(forKey: "azizDemoPlayer") else { return }
            try? await Task.sleep(for: .seconds(2))
            // `-azizDemoSong abdul|ahlam` plays Aziz's exact failing Arabic tracks.
            let demo = UserDefaults.standard.string(forKey: "azizDemoSong") ?? ""
            let song: Song
            switch demo {
            case "abdul":
                song = Song(videoId: "jvPsQWqxXCM", title: "أنا يندم علي",
                            artist: "عبدالمجيد عبدالله", durationText: "3:54")
            case "olivia":
                song = Song(videoId: "Rt9tW3cMLhI", title: "stupid song",
                            artist: "Olivia Rodrigo",
                            thumbnailUrl: "https://thumb.wikimedia.org/wikipedia/en/thumb/1/18/Olivia_Rodrigo_-_You_Seem_Pretty_Sad_for_a_Girl_So_in_Love.png/250px-Olivia_Rodrigo_-_You_Seem_Pretty_Sad_for_a_Girl_So_in_Love.png",
                            durationText: "3:37")
            case "ahlam":
                song = Song(videoId: "vRHtRH94Afk", title: "مدري خيال ومر",
                            artist: "أحلام", durationText: "5:34")
            default:
                song = Song(
                    videoId: "dQw4w9WgXcQ",
                    title: "Never Gonna Give You Up",
                    artist: "Rick Astley",
                    thumbnailUrl: "https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg",
                    durationText: "3:33",
                    isVideo: true
                )
            }
            if demo == "olivia" {
                // Hold this exact song for the backdrop photograph: repeat-one
                // so a stream failure or the queue's autoplay cannot move on
                // to another cover, then pause at the reference frame's place.
                player.setRepeatMode(.one)
            }
            _ = player.play([song])
            try? await Task.sleep(for: .seconds(3))
            if demo == "olivia" {
                player.pause()
                player.seek(to: 76)
            }
            router.nowPlaying.open()
        }
        .task { await openAccountDebugTarget() }
        .dockProbe()
        #endif
    }

    /// DEBUG screenshot seed only: `-azizDemoPlayer YES -nowPlayingOrientation landscape`
    /// shows the real player turned sideways (see body). Always false in Release.
    private static var demoLandscape: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "azizDemoPlayer")
            && UserDefaults.standard.string(forKey: "nowPlayingOrientation") == "landscape"
        #else
        false
        #endif
    }

    private func remindMeLater() {
        Haptics.shared.play(.tap)
        AppUpdateService.shared.remindMeLater()
    }

    private func openUpdaterFromToast() {
        Haptics.shared.play(.select)
        AppUpdateService.shared.dismissToast()
        router.openUpdater()
    }

    private var requestedBrowseItem: BrowseItem? {
        guard !router.nowPlaying.isPresented, case .browseActions(let item) = router.sheet else { return nil }
        return item
    }

    private var requestedSongItem: Song? {
        guard !router.nowPlaying.isPresented, case .songActions(let song, _) = router.sheet else { return nil }
        return song
    }

    private func syncBrowseOverlay(for next: BrowseItem?) {
        let reduceMotion = settings.reduceAnimation || systemReduceMotion
        if let next {
            browseDismissTask?.cancel()
            browseDismissTask = nil
            let dark = settings.themeMode.colorScheme.map { $0 == .dark } ?? (systemColorScheme == .dark)
            if activeBrowseItem == nil && !settings.reduceDynamicBlur {
                activeBrowseSnapshot = OverlayBackdropRenderer.captureBlurredBackdrop(dark: dark)
            }
            activeBrowseAnchor = router.menuSourceFrame
            activeBrowseItem = next
            browseOverlayExpanded = false
            DispatchQueue.main.async {
                guard activeBrowseItem == next else { return }
                withAnimation(reduceMotion ? .linear(duration: 0.14) : .spring(response: 0.36, dampingFraction: 0.65)) {
                    browseOverlayExpanded = true
                }
            }
            return
        }

        guard activeBrowseItem != nil else { return }
        if router.sheet != nil || router.nowPlaying.isPresented {
            browseDismissTask?.cancel()
            browseDismissTask = nil
            browseOverlayExpanded = false
            activeBrowseItem = nil
            activeBrowseAnchor = nil
            activeBrowseSnapshot = nil
            return
        }
        withAnimation(.easeOut(duration: reduceMotion ? 0.11 : 0.22)) {
            browseOverlayExpanded = false
        }
        browseDismissTask?.cancel()
        browseDismissTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(reduceMotion ? 115 : 230))
            } catch {
                return
            }
            guard !Task.isCancelled, requestedBrowseItem == nil else { return }
            activeBrowseItem = nil
            activeBrowseAnchor = nil
            activeBrowseSnapshot = nil
            browseDismissTask = nil
        }
    }

    private func syncSongOverlay(for next: Song?) {
        let reduceMotion = settings.reduceAnimation || systemReduceMotion
        if let next {
            songDismissTask?.cancel()
            songDismissTask = nil
            let dark = settings.themeMode.colorScheme.map { $0 == .dark } ?? (systemColorScheme == .dark)
            if activeSongItem == nil && !settings.reduceDynamicBlur {
                activeSongSnapshot = OverlayBackdropRenderer.captureBlurred(
                    dark: dark,
                    blurRadius: 11.0,
                    saturation: dark ? 1.30 : 1.15
                )
            }
            activeSongAnchor = router.menuSourceFrame
            activeSongShowsPreview = router.menuShowsPreviewCard
            activeSongItem = next
            songOverlayExpanded = false
            DispatchQueue.main.async {
                guard activeSongItem == next else { return }
                let anim: Animation = reduceMotion
                    ? .linear(duration: 0.14)
                    : .spring(response: 0.34, dampingFraction: 0.72)
                withAnimation(anim) { songOverlayExpanded = true }
            }
            return
        }

        guard activeSongItem != nil else { return }
        if router.sheet != nil || router.nowPlaying.isPresented {
            songDismissTask?.cancel()
            songDismissTask = nil
            songOverlayExpanded = false
            activeSongItem = nil
            activeSongAnchor = nil
            activeSongSnapshot = nil
            return
        }
        withAnimation(.easeOut(duration: reduceMotion ? 0.10 : 0.19)) {
            songOverlayExpanded = false
        }
        songDismissTask?.cancel()
        songDismissTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(reduceMotion ? 110 : 200))
            } catch {
                return
            }
            guard !Task.isCancelled, requestedSongItem == nil else { return }
            activeSongItem = nil
            activeSongAnchor = nil
            activeSongSnapshot = nil
            songDismissTask = nil
        }
    }

    private var modalSheetBinding: Binding<AppSheet?> {
        Binding(
            get: {
                guard !router.nowPlaying.isPresented else { return nil }
                if case .browseActions = router.sheet { return nil }
                if case .songActions = router.sheet { return nil }
                return router.sheet
            },
            set: { next in
                router.sheet = next
            }
        )
    }

    /// A sheet or cover hung from the TabView, given the environment this view reads. On a Mac
    /// (Catalyst) such a presentation does not inherit it, and its first view reading `AppModel`
    /// stops the app. Passed on from what is here rather than rebuilt from `AppModel`, so a host
    /// that wires its own player or settings keeps them.
    private func presented<Content: View>(_ content: Content, themed: Bool = true) -> some View {
        content
            .environment(model)
            .environment(router)
            .environment(player)
            .environment(settings)
            .environment(likeState)
            .environment(searchHistory)
            .environment(\.locale, locale)
            .environment(\.layoutDirection, layoutDirection)
            // Light and Dark force the theme on presented screens too (Theme.kt).
            .preferredColorScheme(themed ? settings.themeMode.colorScheme : nil)
    }

    /// Native Liquid Glass tab shell on iOS 26.1+: Apple Music-style adaptable iPad sidebar that
    /// collapses into a floating top pill (`Home`, `Radio`, `Explore`, `Search`) with Library and
    /// Playlists inside expandable sidebar sections, while keeping all 5 tabs in the bottom bar on
    /// iPhone. Uses the restrained coral-red accent over pure system black with no poster wash.
    @ViewBuilder
    private var tabShell: some View {
        if #available(iOS 26.1, *) {
            TabView(selection: sidebarSelection) {
                Tab(value: SidebarTab.home) {
                    TabStack(tab: .home, hostsLegacyAccessory: false)
                } label: {
                    Label(AppTab.home.title, systemImage: AppTab.home.symbol)
                }
                Tab(value: SidebarTab.radio) {
                    TabStack(tab: .radio, hostsLegacyAccessory: false)
                } label: {
                    Label(AppTab.radio.title, systemImage: AppTab.radio.symbol)
                }
                Tab(value: SidebarTab.explore) {
                    TabStack(tab: .explore, hostsLegacyAccessory: false)
                } label: {
                    Label(AppTab.explore.title, systemImage: AppTab.explore.symbol)
                }
                if horizontalSizeClass == .compact {
                    Tab(value: SidebarTab.library) {
                        TabStack(tab: .library, hostsLegacyAccessory: false)
                    } label: {
                        Label(AppTab.library.title, systemImage: AppTab.library.symbol)
                    }
                }
                TabSection(L10n.library) {
                    Tab(value: SidebarTab.albums) {
                        SidebarLibraryStack(destination: .albums)
                    } label: {
                        Label(L10n.albums, systemImage: AppSymbol.album)
                    }
                    Tab(value: SidebarTab.artists) {
                        SidebarLibraryStack(destination: .artists)
                    } label: {
                        Label(L10n.artists, systemImage: AppSymbol.artist)
                    }
                    Tab(value: SidebarTab.songs) {
                        SidebarLibraryStack(destination: .songs)
                    } label: {
                        Label(L10n.songs, systemImage: AppSymbol.musicNote)
                    }
                    Tab(value: SidebarTab.liked) {
                        SidebarLibraryStack(destination: .liked)
                    } label: {
                        Label(L10n.likedMusic, systemImage: AppSymbol.heart)
                    }
                    Tab(value: SidebarTab.downloads) {
                        SidebarLibraryStack(destination: .downloads)
                    } label: {
                        Label(L10n.downloads, systemImage: AppSymbol.download)
                    }
                    Tab(value: SidebarTab.localMusic) {
                        SidebarLibraryStack(destination: .localMusic)
                    } label: {
                        Label(L10n.localMusic, systemImage: "folder")
                    }
                    Tab(value: SidebarTab.history) {
                        SidebarLibraryStack(destination: .history)
                    } label: {
                        Label(L10n.history, systemImage: AppSymbol.history)
                    }
                }
                .defaultVisibility(.hidden, for: .tabBar)
                TabSection(L10n.playlists) {
                    Tab(value: SidebarTab.playlists) {
                        SidebarLibraryStack(destination: .playlists)
                    } label: {
                        Label(L10n.playlists, systemImage: AppSymbol.empty)
                    }
                    Tab(value: SidebarTab.newPlaylist) {
                        Color.clear
                    } label: {
                        Label(L10n.newPlaylist, systemImage: AppSymbol.plus)
                    }
                }
                .defaultVisibility(.hidden, for: .tabBar)
                Tab(value: SidebarTab.search, role: .search) {
                    TabStack(tab: .search, hostsLegacyAccessory: false)
                } label: {
                    Label(AppTab.search.title, systemImage: AppTab.search.symbol)
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .tint(AppTheme.fadedMauve)
            .environment(\.colorScheme, router.selectedTab == .search ? .dark : .light)
            .environment(backdrop)
            .tabBarMinimizeBehavior(.onScrollDown)
            .tabViewBottomAccessory(isEnabled: player.currentSong != nil) {
                MiniPlayerAccessoryHost(tab: router.selectedTab)
            }
            .onChange(of: activeSidebarTab, initial: true) { _, next in
                backdrop.transition(to: next.backdropStage, reduceMotion: settings.reduceAnimation || systemReduceMotion)
            }
            .onChange(of: router.selectedTab, initial: true) { _, next in
                if next != activeSidebarTab.appTab {
                    if next == .library && horizontalSizeClass != .compact {
                        activeSidebarTab = .albums
                    } else {
                        activeSidebarTab = SidebarTab(appTab: next)
                    }
                }
            }
        } else {
            TabView(selection: tabSelection) {
                ForEach(AppTab.allCases) { tab in
                    TabStack(tab: tab, hostsLegacyAccessory: true)
                        .tabItem { Label(tab.title, systemImage: tab.symbol) }
                        .tag(tab)
                }
            }
            .environment(backdrop)
            .onChange(of: router.selectedTab, initial: true) { _, next in
                backdrop.transition(
                    to: SidebarTab(appTab: next).backdropStage,
                    reduceMotion: settings.reduceAnimation || systemReduceMotion
                )
            }
        }
    }

    #if DEBUG
    /// `-accountOpen …` (AccountDebugLaunch): the account pages open on the Home tab, stacked the
    /// way they are reached (Settings → Account & integrations).
    private func openAccountDebugTarget() async {
        switch AccountDebugLaunch.target {
        case .account, .listenBrainzToken, .lastfmLogin:
            router.open(.settings)
            router.open(.account)
        case .library: router.selectedTab = .library
        case .spotifyImport:
            router.selectedTab = .library
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            router.present(.spotifyImport)
        case nil:
            if let settingsTarget = SettingsDebugLaunch.take() {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                router.open(.settings)
                if let cat = SettingsCategory(rawValue: settingsTarget) {
                    router.open(.settingsCategory(cat))
                }
            } else if let browseTarget = BrowseDebugLaunch.target {
                if ["search", "searchLibrary", "searchAddons", "searchAddonsDemo"].contains(browseTarget) {
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                    router.select(.search)
                } else if ["songMenu", "songPopover", "playlistPicker", "newPlaylist"].contains(browseTarget) {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    let sample = BrowseDebugLaunch.sampleRecents[0]
                    if browseTarget == "playlistPicker" {
                        router.present(.playlistPicker([sample]))
                    } else if browseTarget == "newPlaylist" {
                        router.present(.playlistPicker([]))
                    } else if browseTarget == "songPopover" {
                        let screenWidth = UIApplication.shared.connectedScenes
                            .compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow)?.bounds.width }
                            .first ?? 393
                        let buttonAnchor = CGRect(x: max(20, screenWidth - 56), y: 210, width: 36, height: 44)
                        router.present(.songActions(sample), sourceFrame: buttonAnchor, showsPreviewCard: false)
                    } else {
                        router.present(.songActions(sample), showsPreviewCard: true)
                    }
                }
            } else if DownloadsDemoService.isRequested, !DownloadsDemoService.openTargets.isEmpty {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                router.selectedTab = .library
                router.open(.downloads)
            }
        }
    }
    #endif

    /// Goes through the router so re-selecting a tab pops it to its root and the Search tab
    /// focuses its field.
    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { router.selectedTab },
            set: { tab in
                if tab != router.selectedTab { Haptics.shared.play(.select) }
                router.select(tab)
            }
        )
    }

    /// Maps the adaptable iPad sidebar / top pill selection onto `AppRouter`, intercepting the
    /// `+ New playlist` action row so it presents the sheet without leaving the current view.
    private var sidebarSelection: Binding<SidebarTab> {
        Binding(
            get: { activeSidebarTab },
            set: { next in
                if next == .newPlaylist {
                    Haptics.shared.play(.tap)
                    router.present(.playlistPicker([]))
                    return
                }
                if next != activeSidebarTab { Haptics.shared.play(.select) }
                if next.appTab == .library && next != .library {
                    router.setPath([], for: .library)
                    if router.selectedTab != .library {
                        router.select(.library)
                    }
                    activeSidebarTab = next
                } else {
                    activeSidebarTab = next
                    router.select(next.appTab)
                }
            }
        )
    }
}

/// Destinations for the iOS 26.1+ `sidebarAdaptable` TabView: top-level tabs sit in the collapsed
/// floating pill, while Library and Playlists shortcuts live inside expandable sidebar sections.
private enum SidebarTab: Hashable {
    case home
    case radio
    case explore
    case library
    case albums
    case artists
    case songs
    case liked
    case downloads
    case localMusic
    case history
    case playlists
    case newPlaylist
    case search

    /// Underlying `AppTab` used by `AppRouter` for navigation stacks, deep links, and playback sources.
    var appTab: AppTab {
        switch self {
        case .home: .home
        case .radio: .radio
        case .explore: .explore
        case .search: .search
        case .library, .albums, .artists, .songs, .liked, .downloads, .localMusic, .history, .playlists, .newPlaylist:
            .library
        }
    }

    var backdropStage: BackdropStage {
        switch self {
        case .home: .home
        case .radio: .radio
        case .explore: .explore
        case .albums, .artists, .songs, .liked, .downloads, .localMusic, .history: .libraryLight
        case .playlists, .library, .newPlaylist: .playlistsFull
        case .search: .search
        }
    }

    init(appTab: AppTab) {
        switch appTab {
        case .home: self = .home
        case .explore: self = .explore
        case .radio: self = .radio
        case .library: self = .library
        case .search: self = .search
        }
    }
}

/// A sidebar Library shortcut hosted inside the Library tab's NavigationStack so pushed albums,
/// playlists, artists, and Settings routes behave identically to the main tabs.
private struct SidebarLibraryStack: View {
    enum Destination {
        case albums
        case artists
        case songs
        case liked
        case downloads
        case localMusic
        case history
        case playlists

        var topBarRoute: AppRoute {
            switch self {
            case .history: .history
            case .liked, .localMusic, .playlists: .localMusic
            case .albums, .artists, .songs, .downloads: .downloads
            }
        }

        var backdropStage: BackdropStage {
            switch self {
            case .playlists: .playlistsFull
            case .albums, .artists, .songs, .liked, .downloads, .localMusic, .history: .libraryLight
            }
        }
    }

    let destination: Destination
    @Environment(AppRouter.self) private var router
    @Environment(PlayerController.self) private var player

    var body: some View {
        let path = router.path(for: .library)
        let usesArtworkWash: Bool = switch path.last {
        case .album, .playlist, .artist: true
        default: false
        }

        NavigationStack(path: pathBinding) {
            root
                .modifier(TabBackdropModifier(stage: destination.backdropStage))
                .appTopBar(TopBarPlacement(tab: .library, route: destination.topBarRoute, path: path))
                .navigationDestination(for: AppRoute.self) { route in
                    RouteDestination(route: route)
                        .appTopBar(TopBarPlacement(tab: .library, route: route, path: path))
                }
        }
        .overlay(alignment: .bottom) {
            if !usesArtworkWash {
                BottomFadeScrim(
                    withMiniPlayer: player.currentSong != nil,
                    pageColor: path.isEmpty ? HomeBackdropView.scrimColor(for: destination.backdropStage).opacity(0.05) : Color(.systemBackground)
                )
                .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private var pathBinding: Binding<[AppRoute]> {
        Binding(get: { router.path(for: .library) }, set: { router.setPath($0, for: .library) })
    }

    @ViewBuilder
    private var root: some View {
        switch destination {
        case .albums: DownloadsScreen(folder: .downloads, initialTab: .albums, showsBackdrop: false)
        case .artists: DownloadsScreen(folder: .downloads, initialTab: .artists, showsBackdrop: false)
        case .songs: DownloadsScreen(folder: .downloads, initialTab: .songs, showsBackdrop: false)
        case .liked: DownloadsScreen(folder: .localMusic, initialTab: .playlists, initialLiked: true, showsBackdrop: false)
        case .downloads: DownloadsScreen(folder: .downloads, initialTab: .songs, showsBackdrop: false)
        case .localMusic: DownloadsScreen(folder: .localMusic, initialTab: .songs, showsBackdrop: false)
        case .history: HistoryScreen()
        case .playlists: DownloadsScreen(folder: .localMusic, initialTab: .playlists, showsBackdrop: false)
        }
    }
}

/// Shared 2-phase Liquid Silk choreographer driving `HomeBackdropView` across all tabs.
@MainActor
@Observable
final class TabBackdropState {
    var stage: BackdropStage = .home
    var pose: SilkPose = .forStage(.home)
    @ObservationIgnored private var transitionTask: Task<Void, Never>?

    func transition(to next: BackdropStage, reduceMotion: Bool) {
        guard next != stage else { return }
        let previous = stage
        stage = next
        transitionTask?.cancel()
        let target = SilkPose.forStage(next)

        if reduceMotion {
            var reset = Transaction(animation: nil)
            reset.disablesAnimations = true
            withTransaction(reset) {
                pose = target
            }
            return
        }

        transitionTask = Task { @MainActor [weak self] in
            // Wait one frame so newly mounted tab hosting controllers keep the outgoing pose on Frame 0.
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, let self, self.stage == next else { return }

            if previous == .search || next == .search {
                withAnimation(.spring(duration: 0.68, bounce: 0.0)) {
                    self.pose = target
                }
                return
            }

            if previous.side != .neutral && next.side != .neutral && previous.side != next.side {
                // Phase 1: outgoing corner exhales & dissolves into Porcelain Rose mist while silkWave billows.
                var exhale = self.pose
                if previous.side == .right {
                    exhale.rightDepth = 0.0
                    exhale.rightReach = 0.46
                } else {
                    exhale.leftDepth = 0.0
                    exhale.leftReach = 0.46
                }
                exhale.noirVeil = 0.0
                exhale.silkWave = next.side == .right ? 1.0 : -1.0
                withAnimation(.spring(duration: 0.52, bounce: 0.0)) {
                    self.pose = exhale
                }

                try? await Task.sleep(for: .milliseconds(115))
                guard !Task.isCancelled, self.stage == next else { return }

                // Phase 2: destination corner blooms organically out of its own side while silkWave relaxes.
                withAnimation(.spring(duration: 0.76, bounce: 0.0)) {
                    self.pose = target
                }
            } else {
                // Same-side intensity change: subtle silk ripple paired with reach/depth settle.
                let waveKick = next.side == .right ? 0.42 : -0.42
                withAnimation(.spring(duration: 0.36, bounce: 0.0)) {
                    self.pose.silkWave = waveKick
                }
                withAnimation(.spring(duration: 0.72, bounce: 0.0)) {
                    self.pose.rightReach = target.rightReach
                    self.pose.rightDepth = target.rightDepth
                    self.pose.leftReach = target.leftReach
                    self.pose.leftDepth = target.leftDepth
                    self.pose.noirVeil = target.noirVeil
                }

                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, self.stage == next else { return }

                withAnimation(.spring(duration: 0.62, bounce: 0.0)) {
                    self.pose.silkWave = 0.0
                }
            }
        }
    }
}

/// Applies the animated Porcelain Rose dual-aura Oklab silk backdrop (or pure black on Search)
/// edge-to-edge under the floating Liquid Glass sidebar, top pill, and MiniPlayer.
private struct TabBackdropModifier: ViewModifier {
    let stage: BackdropStage
    @Environment(TabBackdropState.self) private var backdrop: TabBackdropState?

    func body(content: Content) -> some View {
        let currentPose = backdrop?.pose ?? .forStage(stage)
        let isDark = stage == .search
        content
            .background {
                if #available(iOS 26.0, *) {
                    HomeBackdropView(pose: currentPose)
                        .backgroundExtensionEffect()
                } else {
                    HomeBackdropView(pose: currentPose)
                }
            }
            .environment(\.colorScheme, isDark ? .dark : .light)
            .toolbarColorScheme(isDark ? .dark : .light, for: .navigationBar)
    }
}

/// One tab: its root screen in a NavigationStack over the router's path for it, with an eased
/// bottom fade scrim under the floating dock (and legacy inset accessory below iOS 26).
struct TabStack: View {
    let tab: AppTab
    var hostsLegacyAccessory: Bool = false
    @Environment(AppRouter.self) private var router
    @Environment(PlayerController.self) private var player

    private var backdropStage: BackdropStage {
        switch tab {
        case .home: .home
        case .radio: .radio
        case .explore: .explore
        case .library: .playlistsFull
        case .search: .search
        }
    }

    var body: some View {
        let path = router.path(for: tab)
        let usesArtworkWash: Bool = switch path.last {
        case .album, .playlist, .artist: true
        default: false
        }

        NavigationStack(path: pathBinding) {
            root
                .modifier(TabBackdropModifier(stage: backdropStage))
                .appTopBar(TopBarPlacement(tab: tab, route: nil, path: path))
                .navigationDestination(for: AppRoute.self) { route in
                    RouteDestination(route: route)
                        .appTopBar(TopBarPlacement(tab: tab, route: route, path: path))
                }
        }
        .overlay(alignment: .bottom) {
            if !usesArtworkWash {
                let rootScrim = tab == .search
                    ? Color.black.opacity(0.65)
                    : HomeBackdropView.scrimColor(for: backdropStage).opacity(0.05)
                BottomFadeScrim(
                    withMiniPlayer: player.currentSong != nil,
                    pageColor: path.isEmpty ? rootScrim : Color(.systemBackground)
                )
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .modifier(LegacyBottomAccessoryModifier(tab: tab, enabled: hostsLegacyAccessory))
    }

    private var pathBinding: Binding<[AppRoute]> {
        Binding(get: { router.path(for: tab) }, set: { router.setPath($0, for: tab) })
    }

    @ViewBuilder
    private var root: some View {
        switch tab {
        case .home: HomeScreen()
        case .explore: ExploreScreen()
        case .radio: MixesScreen()
        case .library: LibraryScreen()
        case .search: SearchScreen()
        }
    }
}

private struct LegacyBottomAccessoryModifier: ViewModifier {
    let tab: AppTab
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                BottomAccessory(tab: tab)
            }
        } else {
            content
        }
    }
}

/// The queue notice and the mini player, stacked above the tab bar on iOS 17–25.
private struct BottomAccessory: View {
    let tab: AppTab
    @Environment(AppRouter.self) private var router
    @Environment(PlayerController.self) private var player

    private let updater = AppUpdateService.shared

    var body: some View {
        VStack(spacing: 8) {
            UpdateToastOverlay(
                bottomPadding: 0,
                onRemindLater: {
                    Haptics.shared.play(.tap)
                    updater.remindMeLater()
                },
                onInstall: {
                    Haptics.shared.play(.select)
                    updater.dismissToast()
                    router.openUpdater()
                }
            )
            QueueNoticeOverlay(bottomPadding: 0)
            if player.currentSong != nil {
                MiniPlayer(tab: tab)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.bottom, player.currentSong == nil && player.notice == nil && updater.activeToastVersion == nil ? 0 : 8)
        .animation(.spring(duration: 0.3), value: updater.activeToastVersion)
        .animation(.spring(duration: 0.3), value: player.notice?.id)
        .animation(.spring(duration: 0.3), value: player.currentSong == nil)
    }
}

/// The screen for a pushed route.
struct RouteDestination: View {
    let route: AppRoute

    var body: some View {
        switch route {
        case .album(let browseId, let seed), .playlist(let browseId, let seed):
            AlbumPlaylistScreen(browseId: browseId, seed: seed)
        case .artist(let browseId, let seed):
            ArtistScreen(browseId: browseId, seed: seed)
        case .moodGenre(let moodGenre):
            MoodGenreScreen(moodGenre: moodGenre)
        case .moodGrid:
            MoodGridScreen()
        case .history:
            HistoryScreen()
        case .offlineBackup:
            OfflineBackupScreen()
        case .folder(let folder):
            DownloadsScreen(folder: folder)
        case .downloadQueue:
            DownloadManagerScreen()
        case .settings:
            SettingsScreen()
        case .settingsCategory(let category):
            SettingsScreen(category: category)
        case .checkForUpdates:
            UpdaterScreen()
        case .widgets:
            WidgetsScreen()
        case .equalizer:
            EqualizerScreen()
        case .sources:
            SourcesScreen()
        case .account:
            AccountScreen()
        case .replay:
            ReplayScreen()
        case .libraryShowAll(let browseId, let title):
            LibraryShowAllScreen(browseId: browseId, title: title)
        }
    }
}

/// The view for a sheet.
struct SheetDestination: View {
    let sheet: AppSheet
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    private var artworkWash: Color? {
        PlayerArtworkLoader.url(for: player.currentSong)
            .flatMap { ArtworkPaletteCache.shared.cachedSeed(for: $0) }?
            .palette(dark: true).wash.color
    }

    var body: some View {
        switch sheet {
        case .songActions(let song, _):
            SongActionsSheet(song: song)
        case .browseActions(let item):
            BrowseActionsSheet(item: item)
                .presentationDetents([.medium, .large])
        case .playlistPicker(let songs):
            PlaylistPickerSheet(songs: songs)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white }))
        case .spotifyImport:
            SpotifyImportSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white }))
        case .editPlaylist(let playlist, let listener):
            EditPlaylistSheet(playlist: playlist, listener: listener)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        case .downloadManager:
            DownloadManagerSheet()
        case .lyricsSources:
            LyricsSourcesSheet()
        case .lyricsProvider:
            LyricsProviderSheet()
                .presentationDetents([.medium, .large])
        case .lyricsOffset:
            LyricsOffsetSheet(tintWash: settings.disableBlendEffects ? nil : artworkWash)
        case .translationLanguage:
            TranslationLanguageSheet()
        case .audioOutput:
            let washTint = artworkWash
            AudioOutputSheet(
                accountName: nil,
                makePipeline: { AudioPipelineSheet.build(player: player, settings: settings) },
                isPlaying: player.isPlaying,
                tintWash: washTint
            )
            .presentationBackground { PlayerSheetGlassBackdrop(tintWash: washTint) }
            .preferredColorScheme(.dark)
        }
    }
}
