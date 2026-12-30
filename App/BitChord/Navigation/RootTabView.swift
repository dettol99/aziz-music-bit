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
    @State private var ipadSidebarOpen = false
    @State private var floatingSubpageTitle: String = ""
    @State private var pinsSectionExpanded = true
    @State private var librarySectionExpanded = true
    @State private var showingBackdropThemeSheet = false
    @Namespace private var ipadTopPillNS
    @Namespace private var ipadSidebarNS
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
            if #available(iOS 26.1, *), horizontalSizeClass == .compact, !router.nowPlaying.isPresented {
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
        .sheet(isPresented: $showingBackdropThemeSheet) {
            presented(BackdropThemeSheet())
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

    /// On iPad regular width (iOS 26+), replaces the rigid full-height system sidebar column with
    /// a floating Liquid Glass top pill and a shorter, rounded floating glass sidebar card over one
    /// continuous edge-to-edge `HomeBackdropView` (zero white edge slab, unclipped MiniPlayer).
    /// Compact iPhone keeps the native iOS 26.1+ `TabView` with scroll-down minimization.
    @ViewBuilder
    private var tabShell: some View {
        let palette = BackdropPalette.resolve(from: settings)
        let userDark = settings.themeMode.colorScheme.map { $0 == .dark } ?? (systemColorScheme == .dark)
        let currentPath = router.path(for: router.selectedTab)
        let onSettingsRoute = currentPath.contains { route in
            switch route {
            case .settings, .settingsCategory: return true
            default: return false
            }
        }
        let shellDark = (router.selectedTab == .search || onSettingsRoute) ? userDark : palette.prefersDarkChrome

        if #available(iOS 26.0, *), horizontalSizeClass != .compact {
            iPadLiquidGlassShell(palette: palette, isDark: shellDark)
                .tint(palette.accentColor)
                .environment(\.colorScheme, shellDark ? .dark : .light)
                .environment(backdrop)
                .onChange(of: activeSidebarTab, initial: true) { _, next in
                    if next.isLibrarySubItem && !librarySectionExpanded {
                        librarySectionExpanded = true
                    }
                    backdrop.transition(to: next.backdropStage, reduceMotion: settings.reduceAnimation || systemReduceMotion)
                }
                .onChange(of: router.selectedTab, initial: true) { _, next in
                    if next != activeSidebarTab.appTab {
                        activeSidebarTab = next == .library ? .albums : SidebarTab(appTab: next)
                    }
                }
        } else if #available(iOS 26.1, *) {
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
                    Tab(value: SidebarTab.recentlyAdded) {
                        SidebarLibraryStack(destination: .recentlyAdded)
                    } label: {
                        Label(isArabicLocale ? "المضاف حديثًا" : "Recently Added", systemImage: "clock")
                    }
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
                    Tab(value: SidebarTab.podcasts) {
                        SidebarLibraryStack(destination: .podcasts)
                    } label: {
                        Label(isArabicLocale ? "البودكاست" : "Podcasts", systemImage: "mic")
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
            .tint(palette.accentColor)
            .environment(\.colorScheme, shellDark ? .dark : .light)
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

    private var isArabicLocale: Bool {
        LanguageBundle.locale.language.languageCode?.identifier == "ar"
    }

    private var pinnedSidebarPlaylists: [(browseId: String, title: String)] {
        let store = CollectionsStore.shared(for: model)
        let localMap = Dictionary(
            store.service.localPlaylists.map { ($0.browseId, $0.title) },
            uniquingKeysWith: { first, _ in first }
        )
        let downloadedMap = Dictionary(
            store.service.downloadedPlaylists.map { (LocalBrowseID.playlistPrefix + $0.id, $0.title) },
            uniquingKeysWith: { first, _ in first }
        )
        return settings.pinnedPlaylists.compactMap { id in
            if let title = localMap[id] ?? downloadedMap[id] {
                return (id, title)
            }
            return nil
        }
    }

    /// Full-bleed iPad Liquid Glass navigation shell: one shared `HomeBackdropView` beneath the
    /// active full-width `NavigationStack`, a centered floating top pill, a compact rounded
    /// floating sidebar card (shorter top & bottom, zero white edge column), and an unclipped
    /// full-width floating `MiniPlayer`.
    @available(iOS 26.0, *)
    private func iPadLiquidGlassShell(palette: BackdropPalette, isDark: Bool) -> some View {
        let reduceMotion = settings.reduceAnimation || systemReduceMotion
        let sidebarAnimation: Animation = reduceMotion
            ? .linear(duration: 0.14)
            : .spring(response: 0.34, dampingFraction: 0.86)
        let toggleSidebar = {
            Haptics.shared.play(.tap)
            withAnimation(sidebarAnimation) {
                ipadSidebarOpen.toggle()
            }
        }

        return ZStack {
            if router.selectedTab == .search {
                (isDark ? Color.black : Color.white)
                    .ignoresSafeArea()
            } else {
                HomeBackdropView(pose: backdrop.pose)
                    .ignoresSafeArea()
            }

            activeIPadStack
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    IPadNavBarTitleInterceptor { title in
                        if floatingSubpageTitle != title {
                            floatingSubpageTitle = title
                        }
                    }
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                )

            if ipadSidebarOpen {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(sidebarAnimation) {
                            ipadSidebarOpen = false
                        }
                    }
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .top) {
            if !ipadSidebarOpen {
                VStack(spacing: 6) {
                    iPadFloatingTopPill(
                        palette: palette,
                        isDark: isDark,
                        reduceMotion: reduceMotion,
                        onToggleSidebar: toggleSidebar
                    )
                    .padding(.top, 4)
                    .padding(.horizontal, 108)

                    if !floatingSubpageTitle.isEmpty {
                        Text(floatingSubpageTitle)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isDark ? Color.white.opacity(0.92) : Color.black.opacity(0.84))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                            .liquidGlassSurface(
                                in: Capsule(style: .continuous),
                                interactive: false,
                                tint: isDark ? Color.white.opacity(0.10) : Color.white.opacity(0.42),
                                reduceBlur: settings.reduceDynamicBlur
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(isDark ? 0.16 : 0.48), lineWidth: 0.6)
                            )
                            .allowsHitTesting(false)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(.easeInOut(duration: 0.18), value: floatingSubpageTitle)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .overlay(alignment: .leading) {
            if ipadSidebarOpen {
                iPadFloatingSidebarCard(
                    palette: palette,
                    isDark: isDark,
                    reduceMotion: reduceMotion,
                    onCollapse: toggleSidebar
                )
                .padding(.leading, 18)
                .padding(.top, 56)
                .padding(.bottom, player.currentSong != nil ? 96 : 48)
                .frame(maxHeight: .infinity, alignment: .center)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .leading)
                            .combined(with: .scale(scale: 0.95, anchor: .leading))
                            .combined(with: .opacity)
                )
            }
        }
        .overlay(alignment: .bottom) {
            if !router.nowPlaying.isPresented {
                VStack(spacing: 8) {
                    UpdateToastOverlay(
                        bottomPadding: 0,
                        onRemindLater: { remindMeLater() },
                        onInstall: { openUpdaterFromToast() }
                    )
                    QueueNoticeOverlay(bottomPadding: 0)
                    if player.currentSong != nil {
                        MiniPlayer(tab: router.selectedTab, inSystemAccessory: false)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.bottom, 12)
                .animation(reduceMotion ? nil : .spring(duration: 0.3), value: player.currentSong == nil)
            }
        }
    }

    @available(iOS 26.0, *)
    @ViewBuilder
    private var activeIPadStack: some View {
        switch activeSidebarTab {
        case .home:
            TabStack(tab: .home, hostsLegacyAccessory: false, drawsBackdrop: false)
                .id(SidebarTab.home)
        case .radio:
            TabStack(tab: .radio, hostsLegacyAccessory: false, drawsBackdrop: false)
                .id(SidebarTab.radio)
        case .explore:
            TabStack(tab: .explore, hostsLegacyAccessory: false, drawsBackdrop: false)
                .id(SidebarTab.explore)
        case .search:
            TabStack(tab: .search, hostsLegacyAccessory: false, drawsBackdrop: false)
                .id(SidebarTab.search)
        case .recentlyAdded:
            SidebarLibraryStack(destination: .recentlyAdded, drawsBackdrop: false)
                .id(SidebarTab.recentlyAdded)
        case .albums:
            SidebarLibraryStack(destination: .albums, drawsBackdrop: false)
                .id(SidebarTab.albums)
        case .artists:
            SidebarLibraryStack(destination: .artists, drawsBackdrop: false)
                .id(SidebarTab.artists)
        case .podcasts:
            SidebarLibraryStack(destination: .podcasts, drawsBackdrop: false)
                .id(SidebarTab.podcasts)
        case .songs:
            SidebarLibraryStack(destination: .songs, drawsBackdrop: false)
                .id(SidebarTab.songs)
        case .liked:
            SidebarLibraryStack(destination: .liked, drawsBackdrop: false)
                .id(SidebarTab.liked)
        case .downloads:
            SidebarLibraryStack(destination: .downloads, drawsBackdrop: false)
                .id(SidebarTab.downloads)
        case .localMusic:
            SidebarLibraryStack(destination: .localMusic, drawsBackdrop: false)
                .id(SidebarTab.localMusic)
        case .history:
            SidebarLibraryStack(destination: .history, drawsBackdrop: false)
                .id(SidebarTab.history)
        case .pinnedPlaylist(let browseId, let title):
            SidebarLibraryStack(destination: .pinnedPlaylist(browseId: browseId, title: title), drawsBackdrop: false)
                .id(activeSidebarTab)
        case .playlists, .library, .newPlaylist:
            SidebarLibraryStack(destination: .playlists, drawsBackdrop: false)
                .id(SidebarTab.playlists)
        }
    }

    @available(iOS 26.0, *)
    private func iPadFloatingTopPill(palette: BackdropPalette, isDark: Bool, reduceMotion: Bool,
                                     onToggleSidebar: @escaping () -> Void) -> some View {
        let inactiveInk = isDark ? Color.white.opacity(0.88) : Color.primary.opacity(0.86)
        let activeInk = isDark ? palette.lightColor : palette.accentColor
        let items: [(id: String, title: String, target: SidebarTab)] = [
            ("home", AppTab.home.title, .home),
            ("radio", AppTab.radio.title, .radio),
            ("explore", AppTab.explore.title, .explore),
            ("podcasts", isArabicLocale ? "البودكاست" : "Podcasts", .podcasts),
            ("library", AppTab.library.title, .albums),
            ("playlists", L10n.playlists, .playlists)
        ]
        let selectedIndex: Int = {
            switch activeSidebarTab {
            case .home: return 0
            case .radio: return 1
            case .explore: return 2
            case .podcasts: return 3
            case .playlists, .library: return 5
            case .search: return UISegmentedControl.noSegment
            default: return 4
            }
        }()
        let isRTL = layoutDirection == .rightToLeft || isArabicLocale

        return GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(inactiveInk)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel(L10n.library)
                .accessibilityIdentifier("ipad.sidebar.toggle")

                NativeAppleGlassSegmentedBar(
                    titles: items.map(\.title),
                    selectedIndex: selectedIndex,
                    isDark: isDark,
                    isRTL: isRTL,
                    onSelect: { idx in
                        guard items.indices.contains(idx) else { return }
                        selectSidebarDestination(items[idx].target)
                    }
                )
                .frame(height: 40)
                .fixedSize(horizontal: true, vertical: false)

                Button {
                    selectSidebarDestination(.search)
                } label: {
                    Image(systemName: AppSymbol.search)
                        .font(.system(size: 16, weight: activeSidebarTab == .search ? .semibold : .medium))
                        .foregroundStyle(activeSidebarTab == .search ? activeInk : inactiveInk)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel(AppTab.search.title)
                .accessibilityIdentifier("ipad.topPill.search")
            }
        }
    }

    @available(iOS 26.0, *)
    private func iPadFloatingSidebarCard(palette: BackdropPalette, isDark: Bool, reduceMotion: Bool,
                                         onCollapse: @escaping () -> Void) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let cardTint = isDark ? Color.black.opacity(0.28) : palette.lightColor.opacity(0.10)
        let toggleAnimation: Animation = reduceMotion
            ? .linear(duration: 0.14)
            : .spring(response: 0.30, dampingFraction: 0.86)
        let arabic = isArabicLocale
        let pinnedItems = pinnedSidebarPlaylists

        let rowsContent = VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Button(action: onCollapse) {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(isDark ? Color.white.opacity(0.86) : Color.primary.opacity(0.82))
                        .frame(width: 34, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ipad.sidebar.collapse")

                Spacer(minLength: 0)

                WaveMark(height: 17, tint: isDark ? Color.white.opacity(0.70) : Color.primary.opacity(0.55))
                    .padding(.trailing, 6)
            }
            .padding(.bottom, 6)

            // Top primary destinations (matching octave hierarchy)
            sidebarRow(tab: .search, title: AppTab.search.title, systemImage: AppSymbol.search, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
            sidebarRow(tab: .home, title: AppTab.home.title, systemImage: AppSymbol.home, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
            sidebarRow(tab: .explore, title: AppTab.explore.title, systemImage: AppSymbol.explore, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
            sidebarRow(tab: .radio, title: AppTab.radio.title, systemImage: AppSymbol.radio, palette: palette, isDark: isDark, reduceMotion: reduceMotion)

            sidebarDivider(isDark: isDark)

            // Pins section (المثبّتة)
            sidebarSectionHeader(title: arabic ? "المثبّتة" : "Pins", isExpanded: pinsSectionExpanded, isDark: isDark) {
                withAnimation(toggleAnimation) {
                    pinsSectionExpanded.toggle()
                }
            }
            if pinsSectionExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    sidebarRow(tab: .liked, title: L10n.likedMusic, systemImage: AppSymbol.heart, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    ForEach(pinnedItems, id: \.browseId) { pinned in
                        sidebarRow(
                            tab: .pinnedPlaylist(browseId: pinned.browseId, title: pinned.title),
                            title: pinned.title,
                            systemImage: "pin.fill",
                            palette: palette,
                            isDark: isDark,
                            reduceMotion: reduceMotion
                        )
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            sidebarDivider(isDark: isDark)

            // Full Library section (المكتبة — matching octave items + Podcasts)
            sidebarSectionHeader(title: L10n.library, isExpanded: librarySectionExpanded, isDark: isDark) {
                withAnimation(toggleAnimation) {
                    librarySectionExpanded.toggle()
                }
            }
            if librarySectionExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    sidebarRow(tab: .recentlyAdded, title: arabic ? "المضاف حديثًا" : "Recently Added", systemImage: "clock", palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    sidebarRow(tab: .playlists, title: L10n.playlists, systemImage: AppSymbol.empty, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    sidebarRow(tab: .artists, title: L10n.artists, systemImage: AppSymbol.artist, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    sidebarRow(tab: .albums, title: L10n.albums, systemImage: AppSymbol.album, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    sidebarRow(tab: .podcasts, title: arabic ? "البودكاست" : "Podcasts", systemImage: "mic", palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    sidebarRow(tab: .songs, title: L10n.songs, systemImage: AppSymbol.musicNote, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    sidebarRow(tab: .downloads, title: L10n.downloads, systemImage: "arrow.down", palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    sidebarRow(tab: .localMusic, title: L10n.localMusic, systemImage: "folder", palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                    sidebarRow(tab: .history, title: L10n.history, systemImage: AppSymbol.history, palette: palette, isDark: isDark, reduceMotion: reduceMotion)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            sidebarDivider(isDark: isDark)

            // Bottom creation + Backdrop Theme Studio + Settings
            sidebarRow(tab: .newPlaylist, title: L10n.newPlaylist, systemImage: AppSymbol.plus, palette: palette, isDark: isDark, reduceMotion: reduceMotion)

            sidebarActionRow(
                title: arabic ? "ثيم وألوان الخلفية" : "Backdrop Theme",
                systemImage: "paintpalette.fill",
                palette: palette,
                isDark: isDark
            ) {
                Haptics.shared.play(.tap)
                showingBackdropThemeSheet = true
            }

            sidebarActionRow(
                title: L10n.settings,
                systemImage: "gearshape",
                palette: palette,
                isDark: isDark
            ) {
                Haptics.shared.play(.tap)
                withAnimation(toggleAnimation) {
                    ipadSidebarOpen = false
                }
                router.open(.settings)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)

        return ViewThatFits(in: .vertical) {
            rowsContent
            ScrollView(.vertical, showsIndicators: false) {
                rowsContent
            }
        }
        .frame(width: 256)
        .glassEffect(.regular.tint(cardTint), in: cardShape)
        .contentShape(cardShape)
    }

    private func sidebarDivider(isDark: Bool) -> some View {
        Rectangle()
            .fill(Color.primary.opacity(isDark ? 0.12 : 0.08))
            .frame(height: 0.5)
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
    }

    private func sidebarSectionHeader(title: String, isExpanded: Bool, isDark: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(AppTheme.Typeface.styled(.system(size: 13), .semibold))
                    .foregroundStyle(isDark ? Color.white.opacity(0.62) : Color.primary.opacity(0.55))
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isDark ? Color.white.opacity(0.52) : Color.primary.opacity(0.45))
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sidebarRow(tab: SidebarTab, title: String, systemImage: String,
                            palette: BackdropPalette, isDark: Bool, reduceMotion: Bool) -> some View {
        let isSelected = tab != .newPlaylist && activeSidebarTab == tab
        let activeInk = isDark ? palette.lightColor : palette.accentColor
        let rowInk = isDark ? Color.white.opacity(0.88) : Color.primary.opacity(0.86)
        let activeFill = palette.accentColor.opacity(isDark ? 0.34 : 0.21)

        return Button {
            selectSidebarDestination(tab)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? activeInk : (isDark ? Color.white.opacity(0.74) : Color.primary.opacity(0.68)))
                    .frame(width: 22, alignment: .center)
                Text(title)
                    .font(AppTheme.Typeface.styled(.system(size: 15), isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? (isDark ? Color.white : Color.primary) : rowInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(activeFill)
                        .matchedGeometryEffect(id: "ipadSidebarActiveRow", in: ipadSidebarNS)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: activeSidebarTab)
    }

    private func sidebarActionRow(title: String, systemImage: String,
                                  palette: BackdropPalette, isDark: Bool,
                                  action: @escaping () -> Void) -> some View {
        let rowInk = isDark ? Color.white.opacity(0.88) : Color.primary.opacity(0.86)
        return Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(isDark ? palette.lightColor.opacity(0.9) : palette.accentColor)
                    .frame(width: 22, alignment: .center)
                Text(title)
                    .font(AppTheme.Typeface.styled(.system(size: 15), .regular))
                    .foregroundStyle(rowInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func selectSidebarDestination(_ next: SidebarTab) {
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
    case recentlyAdded
    case albums
    case artists
    case podcasts
    case songs
    case liked
    case downloads
    case localMusic
    case history
    case pinnedPlaylist(browseId: String, title: String)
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
        case .library, .recentlyAdded, .albums, .artists, .podcasts, .songs, .liked,
             .downloads, .localMusic, .history, .pinnedPlaylist, .playlists, .newPlaylist:
            .library
        }
    }

    var isLibrarySubItem: Bool {
        switch self {
        case .recentlyAdded, .albums, .artists, .podcasts, .songs, .liked, .downloads, .localMusic, .history: true
        default: false
        }
    }

    var backdropStage: BackdropStage {
        switch self {
        case .home: .home
        case .radio: .radio
        case .explore: .explore
        case .recentlyAdded, .albums, .artists, .podcasts, .songs, .liked, .downloads, .localMusic, .history: .libraryLight
        case .pinnedPlaylist, .playlists, .library, .newPlaylist: .playlistsFull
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
        case recentlyAdded
        case albums
        case artists
        case podcasts
        case songs
        case liked
        case downloads
        case localMusic
        case history
        case pinnedPlaylist(browseId: String, title: String)
        case playlists

        var topBarRoute: AppRoute {
            switch self {
            case .history: .history
            case .liked, .localMusic, .playlists, .podcasts: .localMusic
            case .pinnedPlaylist(let browseId, _): .playlist(browseId: browseId, seed: nil)
            case .recentlyAdded, .albums, .artists, .songs, .downloads: .downloads
            }
        }

        var backdropStage: BackdropStage {
            switch self {
            case .playlists, .pinnedPlaylist: .playlistsFull
            case .recentlyAdded, .albums, .artists, .podcasts, .songs, .liked, .downloads, .localMusic, .history: .libraryLight
            }
        }
    }

    let destination: Destination
    var drawsBackdrop: Bool = true
    @Environment(AppRouter.self) private var router
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let path = router.path(for: .library)
        let usesArtworkWash: Bool = switch path.last {
        case .album, .playlist, .artist: true
        default: false
        }
        let palette = BackdropPalette.resolve(from: settings)

        NavigationStack(path: pathBinding) {
            root
                .modifier(TabBackdropModifier(stage: destination.backdropStage, drawsBackdrop: drawsBackdrop))
                .appTopBar(TopBarPlacement(tab: .library, route: destination.topBarRoute, path: path))
                .navigationDestination(for: AppRoute.self) { route in
                    RouteDestination(route: route)
                        .appTopBar(TopBarPlacement(tab: .library, route: route, path: path))
                }
        }
        .overlay(alignment: .bottom) {
            if !usesArtworkWash && (drawsBackdrop || !path.isEmpty) {
                BottomFadeScrim(
                    withMiniPlayer: player.currentSong != nil,
                    pageColor: path.isEmpty ? HomeBackdropView.scrimColor(for: destination.backdropStage, palette: palette).opacity(0.05) : Color(.systemBackground)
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
        case .recentlyAdded:
            LocalRecentlyAddedScreen()
        case .albums:
            LocalLibraryAlbumsScreen()
        case .artists:
            LocalLibraryArtistsScreen()
        case .podcasts:
            PodcastsScreen()
        case .songs:
            LocalLibrarySongsScreen()
        case .liked:
            LocalLibrarySongsScreen(likedOnly: true)
        case .downloads:
            DownloadsScreen(folder: .downloads, initialTab: .songs, showsBackdrop: false)
        case .localMusic:
            DownloadsScreen(folder: .localMusic, initialTab: .songs, showsBackdrop: false)
        case .history:
            LocalHistoryScreen()
        case .pinnedPlaylist(let browseId, _):
            AlbumPlaylistScreen(browseId: browseId, seed: nil)
        case .playlists:
            DownloadsScreen(folder: .localMusic, initialTab: .playlists, showsBackdrop: false)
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
                // Phase 1: outgoing corner exhales & dissolves into light mist while silkWave billows.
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

/// Applies the animated dual-aura Oklab silk backdrop (or pure black on Search)
/// edge-to-edge under the floating Liquid Glass sidebar, top pill, and MiniPlayer.
private struct TabBackdropModifier: ViewModifier {
    let stage: BackdropStage
    var drawsBackdrop: Bool = true
    @Environment(TabBackdropState.self) private var backdrop: TabBackdropState?
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var systemColorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        let currentPose = backdrop?.pose ?? .forStage(stage)
        let palette = BackdropPalette.resolve(from: settings)
        let userDark = settings.themeMode.colorScheme.map { $0 == .dark } ?? (systemColorScheme == .dark)
        let isDark = stage == .search ? userDark : palette.prefersDarkChrome
        if drawsBackdrop {
            content
                .background {
                    if stage == .search {
                        (isDark ? Color.black : Color.white)
                            .ignoresSafeArea()
                    } else if #available(iOS 26.0, *) {
                        HomeBackdropView(pose: currentPose)
                            .backgroundExtensionEffect()
                    } else {
                        HomeBackdropView(pose: currentPose)
                    }
                }
                .environment(\.colorScheme, isDark ? .dark : .light)
                .toolbarColorScheme(isDark ? .dark : .light, for: .navigationBar)
        } else if stage == .search {
            content
                .background((isDark ? Color.black : Color.white).ignoresSafeArea())
                .environment(\.colorScheme, isDark ? .dark : .light)
                .toolbarColorScheme(isDark ? .dark : .light, for: .navigationBar)
        } else if #available(iOS 18.0, *) {
            content
                .containerBackground(Color.clear, for: .navigation)
                .environment(\.colorScheme, isDark ? .dark : .light)
                .toolbarColorScheme(isDark ? .dark : .light, for: .navigationBar)
        } else {
            content
                .background(Color.clear)
                .environment(\.colorScheme, isDark ? .dark : .light)
                .toolbarColorScheme(isDark ? .dark : .light, for: .navigationBar)
        }
    }
}

/// One tab: its root screen in a NavigationStack over the router's path for it, with an eased
/// bottom fade scrim under the floating dock (and legacy inset accessory below iOS 26).
struct TabStack: View {
    let tab: AppTab
    var hostsLegacyAccessory: Bool = false
    var drawsBackdrop: Bool = true
    @Environment(AppRouter.self) private var router
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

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
        let palette = BackdropPalette.resolve(from: settings)

        NavigationStack(path: pathBinding) {
            root
                .modifier(TabBackdropModifier(stage: backdropStage, drawsBackdrop: drawsBackdrop))
                .appTopBar(TopBarPlacement(tab: tab, route: nil, path: path))
                .navigationDestination(for: AppRoute.self) { route in
                    RouteDestination(route: route)
                        .appTopBar(TopBarPlacement(tab: tab, route: route, path: path))
                }
        }
        .overlay(alignment: .bottom) {
            if !usesArtworkWash && (drawsBackdrop || !path.isEmpty) {
                let rootScrim = tab == .search
                    ? Color.black.opacity(0.65)
                    : HomeBackdropView.scrimColor(for: backdropStage, palette: palette).opacity(0.05)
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
            LocalHistoryScreen()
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

/// Official Apple UIKit `UISegmentedControl` — on iPadOS 26 the system automatically renders its
/// genuine Liquid Glass capsule and interactive optical magnifying droplet lens on tap and drag.
private struct NativeAppleGlassSegmentedBar: UIViewRepresentable {
    let titles: [String]
    let selectedIndex: Int
    let isDark: Bool
    let isRTL: Bool
    let onSelect: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: titles)
        control.apportionsSegmentWidthsByContent = true
        control.selectedSegmentIndex = selectedIndex
        control.semanticContentAttribute = isRTL ? .forceRightToLeft : .forceLeftToRight
        control.overrideUserInterfaceStyle = isDark ? .dark : .light
        control.addTarget(context.coordinator, action: #selector(Coordinator.valueChanged(_:)), for: .valueChanged)
        applyTypography(to: control, isDark: isDark)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.onSelect = onSelect
        let currentTitles = (0..<control.numberOfSegments).compactMap { control.titleForSegment(at: $0) }
        if currentTitles != titles {
            control.removeAllSegments()
            for (idx, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: idx, animated: false)
            }
            control.apportionsSegmentWidthsByContent = true
        }
        control.semanticContentAttribute = isRTL ? .forceRightToLeft : .forceLeftToRight
        control.overrideUserInterfaceStyle = isDark ? .dark : .light
        applyTypography(to: control, isDark: isDark)
        if control.selectedSegmentIndex != selectedIndex {
            control.selectedSegmentIndex = selectedIndex
        }
    }

    private func applyTypography(to control: UISegmentedControl, isDark: Bool) {
        let normalColor: UIColor = isDark ? UIColor.white.withAlphaComponent(0.84) : UIColor.label.withAlphaComponent(0.82)
        let selectedColor: UIColor = isDark ? .white : .label
        control.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: normalColor
        ], for: .normal)
        control.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: selectedColor
        ], for: .selected)
    }

    @MainActor
    final class Coordinator: NSObject {
        var onSelect: (Int) -> Void

        init(onSelect: @escaping (Int) -> Void) {
            self.onSelect = onSelect
        }

        @objc func valueChanged(_ sender: UISegmentedControl) {
            guard sender.selectedSegmentIndex != UISegmentedControl.noSegment else { return }
            onSelect(sender.selectedSegmentIndex)
        }
    }
}

/// Prevents UIKit's inline UINavigationBar title from colliding behind `iPadFloatingTopPill`
/// across all pushed screens (`استكشاف`, `الفنانون`, `الألبومات`, `السجل`, etc.) while reporting
/// the live top-screen title so the shell draws it neatly underneath the floating tabs pill.
private struct IPadNavBarTitleInterceptor: UIViewRepresentable {
    let onTitleChange: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTitleChange: onTitleChange)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isHidden = true
        view.isUserInteractionEnabled = false
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onTitleChange = onTitleChange
        context.coordinator.sync()
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject {
        var onTitleChange: (String) -> Void
        private weak var hostView: UIView?
        nonisolated(unsafe) private var timer: Timer?
        private var lastTitle: String = ""

        init(onTitleChange: @escaping (String) -> Void) {
            self.onTitleChange = onTitleChange
        }

        func attach(to view: UIView) {
            hostView = view
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.sync()
                }
            }
            DispatchQueue.main.async { [weak self] in
                self?.sync()
            }
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        deinit {
            timer?.invalidate()
        }

        func sync() {
            guard let window = hostView?.window ?? UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first(where: \.isKeyWindow),
                  let root = window.rootViewController else {
                return
            }
            var navs: [UINavigationController] = []
            collectNavControllers(from: root, into: &navs)

            // Hide only the colliding inline center title text while leaving bar buttons & large titles intact.
            for nav in navs {
                let bar = nav.navigationBar
                hideInlineTitle(on: bar)
            }

            let activeTitle = navs.last?.topViewController.flatMap { vc -> String? in
                let raw = (vc.navigationItem.title ?? vc.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return raw.isEmpty ? nil : raw
            } ?? ""

            if activeTitle != lastTitle {
                lastTitle = activeTitle
                let callback = onTitleChange
                DispatchQueue.main.async {
                    callback(activeTitle)
                }
            }
        }

        private func hideInlineTitle(on bar: UINavigationBar) {
            func clearInline(_ source: UINavigationBarAppearance?) -> UINavigationBarAppearance {
                let copy = source.map { $0.copy() as! UINavigationBarAppearance } ?? UINavigationBarAppearance()
                copy.configureWithTransparentBackground()
                copy.titleTextAttributes = [.foregroundColor: UIColor.clear]
                return copy
            }
            let currentStandard = bar.standardAppearance
            let isAlreadyClear = (currentStandard.titleTextAttributes[.foregroundColor] as? UIColor) == UIColor.clear
            if !isAlreadyClear {
                let clean = clearInline(currentStandard)
                bar.standardAppearance = clean
                bar.compactAppearance = clean
                bar.scrollEdgeAppearance = clean
                if #available(iOS 15.0, *) {
                    bar.compactScrollEdgeAppearance = clean
                }
            }
        }

        private func collectNavControllers(from vc: UIViewController, into out: inout [UINavigationController]) {
            if let presented = vc.presentedViewController {
                // Skip modal sheets so they keep their own native navigation title.
                _ = presented
            }
            if let nav = vc as? UINavigationController {
                if !nav.view.isHidden && nav.view.alpha > 0.01 {
                    out.append(nav)
                }
            }
            for child in vc.children {
                collectNavControllers(from: child, into: &out)
            }
        }
    }
}
