import BitChordCore
import PlaybackQueue
import SwiftUI

extension EnvironmentValues {
    @Entry var playerControlScale: CGFloat = 1
}

/// The player in a landscape window — a phone on its side, or a tablet (ports
/// ui/player/LandscapePlayer.kt).
///
/// Two columns of equal width. The left one is the same in every state: the sleeve, and under it
/// the lyrics / output / queue row — the controls for which of three things the right column
/// shows. The right one is that thing: the credits and transport, the lyrics, or the queue, turned
/// like a page. Nothing is drawn twice and nothing moves between columns. The whole screen stands
/// on one blurred copy of the cover: there is no artwork edge here for a mesh to continue from.
struct LandscapePlayer: View {
    let song: Song
    let model: NowPlayingModel
    let size: CGSize
    var insets: EdgeInsets = EdgeInsets()

    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// True while the player's drag is alive. SwiftUI resets it even when the system cancels the
    /// drag and `onEnded` never runs.
    @GestureState private var dragging = false
    @GestureState private var swiping = false
    @State private var sleeveDragAxis: Axis?
    @State private var artistDrawerOpen = false
    @State private var showingArtistBioDetail = false
    @State private var artistLoader = ArtistAboutLoader()

    private var isArabicUI: Bool {
        LanguageBundle.locale.language.languageCode?.identifier == "ar"
    }

    private var artistShortName: String {
        song.artist
            .components(separatedBy: CharacterSet(charactersIn: "·,&،"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? song.artist
    }

    /// The widest the two columns get between them; lyrics are read down, not across.
    static let maxWidth: CGFloat = 1320

    /// The lyric column's width on a roomy landscape window, measured from Aziz's
    /// Octave frame: the words occupy about 37% of the screen's width (this frame
    /// includes the panel's side gutter) and
    /// wrap there ("past all the college girls / and the drunk guys"), with the
    /// rest of the right side left as breathing room. Narrower windows keep the
    /// full column. The CI lyric shot uses this same width so its frame is the
    /// player's frame, not a wider stand-in.
    static func lyricColumnWidth(screenWidth: CGFloat) -> CGFloat {
        guard screenWidth >= 880 else { return .infinity }
        return min(screenWidth * 0.520, 700)
    }

    var body: some View {
        let compact = size.height < NowPlayingLayout.landscapeCompactHeight
        let gutter: CGFloat = compact ? 20 : NowPlayingLayout.gutter
        let drawerAnim: Animation = (systemReduceMotion || settings.reduceAnimation)
            ? .linear(duration: 0.16)
            : .spring(response: 0.44, dampingFraction: 0.86)

        ZStack(alignment: .top) {
            PlayerArtworkBlurBackdrop(url: PlayerArtworkLoader.url(for: song), palettes: app.palettes, fallbackImage: model.artwork.image ?? PlayerArtworkLoader.standIn(for: song), isPlaying: player.isPlaying, reduceMotion: systemReduceMotion || settings.reduceAnimation)
                .dockFade()
            // OctaveBackdrop alone: canvas overlay washed the sky purple/pink (build54 proof).
            HStack(spacing: 0) {
                // Left column: artwork + controls fade smoothly away when swiping up to the Spotify-style Artist About cards.
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        GeometryReader { geo in
                            let side = min(geo.size.width, geo.size.height)
                            sleeve(side: side)
                                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                        }
                        Spacer().frame(height: compact ? 8 : 16)
                        leftControls(compact: compact, drawerAnim: drawerAnim)
                    }
                    .opacity(artistDrawerOpen ? 0 : 1)
                    .scaleEffect(artistDrawerOpen ? 0.94 : 1, anchor: .top)
                    .offset(y: artistDrawerOpen ? -28 : 0)
                    .allowsHitTesting(!artistDrawerOpen)

                    if artistDrawerOpen {
                        ArtistAboutDrawerView(
                            song: song,
                            loader: artistLoader,
                            isArabic: isArabicUI,
                            onShowFullBio: {
                                Haptics.shared.play(.select)
                                withAnimation(drawerAnim) {
                                    showingArtistBioDetail = true
                                }
                            },
                            onClose: {
                                Haptics.shared.play(.tap)
                                withAnimation(drawerAnim) {
                                    artistDrawerOpen = false
                                    showingArtistBioDetail = false
                                }
                            }
                        )
                        .padding(.top, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, gutter)
                .frame(width: min(max(size.width * 0.44, 360), 620))
                .animation(drawerAnim, value: artistDrawerOpen)

                // Right column: big lyrics, queue, or full Artist Bio ("عرض المزيد") matching Spotify photo-5.
                ZStack {
                    if showingArtistBioDetail {
                        ArtistAboutDetailPane(
                            song: song,
                            loader: artistLoader,
                            isArabic: isArabicUI,
                            onClose: {
                                Haptics.shared.play(.tap)
                                withAnimation(drawerAnim) {
                                    showingArtistBioDetail = false
                                }
                            }
                        )
                        .padding(.horizontal, NowPlayingLayout.gutter)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                    } else {
                        switch model.panes.pane {
                        case .main, .lyrics:
                            LyricsPanel()
                                .environment(\.lyricsPanelChrome, LyricsPanelChrome(followFraction: 0.43))
                                .padding(.horizontal, NowPlayingLayout.gutter)
                                .frame(maxWidth: Self.lyricColumnWidth(screenWidth: size.width), alignment: .leading)
                                .transition(.opacity)
                        case .queue:
                            QueuePanel()
                                .padding(.horizontal, NowPlayingLayout.gutter)
                                .transition(.opacity)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .clipped()
                .animation(.easeInOut(duration: 0.24), value: model.panes.pane)
                .animation(drawerAnim, value: showingArtistBioDetail)
            }
            .frame(maxWidth: Self.maxWidth)
            .safeAreaPadding(insets)
            .padding(.top, 24)
            .padding(.bottom, compact ? 6 : 12)
            .dockFade()

            Button {
                router.nowPlaying.close()
            } label: {
                PlayerHandle()
                    .frame(width: 88, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .safeAreaPadding(.top, insets.top)
            .padding(.top, 2)
            .accessibilityLabel(L10n.close)
            .accessibilityIdentifier("nowPlaying.close")
            .dockFade()

            DockEdgeShade()
                .ignoresSafeArea()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlayPreferenceValue(ArtworkSlotKey.self) { slots in
            artworkOverlay(slots)
        }
        .task(id: song.videoId) {
            if artistDrawerOpen {
                await artistLoader.loadIfNeeded(for: song, repository: app.repository)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 20, coordinateSpace: .global)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { value in
                    let down = value.translation.height > 0 && abs(value.translation.width) < value.translation.height
                    let dock = router.nowPlaying
                    let reach = PlayerDockMotion.reach(value.translation.height, from: value.startLocation.y, toward: dock.travel, travel: dock.travel)
                    dock.hold(offset: down ? reach : 0)
                }
                .onEnded { value in
                    if value.translation.height > 120, abs(value.translation.width) < value.translation.height {
                        router.nowPlaying.close(velocity: value.velocity.height)
                    } else {
                        router.nowPlaying.open(velocity: value.velocity.height)
                    }
                }
        )
        .onChange(of: dragging) { _, now in
            if !now { router.nowPlaying.abandonHold(settlingOpen: true) }
        }
        .onChange(of: swiping) { _, now in
            if !now {
                sleeveDragAxis = nil
                withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { model.swipeTranslation = 0 }
                if !dragging { router.nowPlaying.abandonHold(settlingOpen: true) }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    /// The sleeve's place in the left column stays the same in every state. The artwork itself is
    /// drawn by ``artworkOverlay``: the still cover with the clip over it, which keeps playing
    /// whichever pane is up. With a panel up, tapping it is the way back. Sideways drags skip,
    /// vertical drags dismiss: here only, because the right column is full of horizontal sliders.
    private func sleeve(side: CGFloat) -> some View {
        let panelOpen = model.panes.panelOpen
        // Octave card: always a big square sleeve filling the column, even for video
        // tracks whose thumbnail is 16:9 (the sleeve centre-crops it).
        return Color.clear
            .frame(width: side, height: side)
            .artworkSlot(.landscape)
            .contentShape(Rectangle())
            .onTapGesture {
                if panelOpen { withAnimation(.easeInOut(duration: 0.22)) { model.panes.showMain() } }
            }
            .gesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .updating($swiping) { _, state, _ in state = true }
                    .onChanged { value in
                        if sleeveDragAxis == nil {
                            sleeveDragAxis = abs(value.translation.width) > abs(value.translation.height) ? .horizontal : .vertical
                        }
                        switch sleeveDragAxis {
                        case .horizontal:
                            model.swipeTranslation = value.translation.width
                        case .vertical:
                            let down = value.translation.height > 0
                            let dock = router.nowPlaying
                            let reach = PlayerDockMotion.reach(value.translation.height, from: value.startLocation.y, toward: dock.travel, travel: dock.travel)
                            dock.hold(offset: down ? reach : 0)
                        case nil:
                            break
                        }
                    }
                    .onEnded { value in
                        let axis = sleeveDragAxis
                        sleeveDragAxis = nil
                        switch axis {
                        case .horizontal:
                            switch PlayerSkipSwipe.outcome(translation: model.swipeTranslation, controlsLocked: player.controlsLocked, rightToLeft: false) {
                            case .next:
                                Haptics.shared.play(.skipNext)
                                player.next()
                            case .previous:
                                Haptics.shared.play(.skipPrevious)
                                player.previous()
                            case .blocked:
                                player.notice = QueueNotice(message: L10n.listenTogetherHostOnlyNotice, symbol: nil)
                            case .none:
                                break
                            }
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { model.swipeTranslation = 0 }
                        case .vertical:
                            if PlayerVerticalDrag.outcome(translation: value.translation.height, predictedEnd: value.predictedEndTranslation.height, queueTravel: 0) == .dismiss {
                                router.nowPlaying.close(velocity: value.velocity.height)
                            } else {
                                router.nowPlaying.open(velocity: value.velocity.height)
                            }
                        case nil:
                            break
                        }
                    }
            )
            .accessibilityIdentifier("nowPlaying.landscapeArtwork")
    }

    /// The sleeve, once, above the player and outside its fade, and the stats on its foot. Paused,
    /// scrubbing and playing are its three settled poses.
    private func artworkOverlay(_ slots: [ArtworkSlot]) -> some View {
        GeometryReader { proxy in
            if let slot = slots.last(where: { $0.surface == .landscape }) {
                let rect = proxy[slot.bounds]
                let image = model.artwork.image ?? PlayerArtworkLoader.standIn(for: song)
                let pose = ArtworkPose(
                    scale: PlayerArtworkPose.landscapeScale(isPlaying: player.playWhenReady, scrubbing: model.scrub.scrubbing),
                    offset: CGSize(width: PlayerSkipSwipe.artworkOffset(translation: model.swipeTranslation), height: 0)
                )
                let sleeveCanvas = model.panes.lyricsOpen
                    ? (model.canvas.canvas?.squareCoverArtwork ?? model.canvas.canvas)
                    : model.canvas.canvas
                ZStack {
                    PlayerSleeve(
                        image: image,
                        canvas: sleeveCanvas,
                        isPlaying: player.isPlaying,
                        pausedForTransition: router.nowPlaying.isMoving || model.sheet != nil,
                        onCanvasRendered: { model.canvas.rendered = $0 }
                    )
                    .docked(open: rect, shape: ArtworkShape(corner: 14, castsShadow: image != nil), pose: pose)
                    .animation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 0.5), value: player.playWhenReady)
                    .animation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 0.5), value: model.scrub.scrubbing)
                    .opacity(artistDrawerOpen ? 0 : 1)
                    .scaleEffect(artistDrawerOpen ? 0.94 : 1, anchor: .top)
                    .animation(.spring(response: 0.42, dampingFraction: 0.86), value: artistDrawerOpen)
                    .allowsHitTesting(false)
                    ArtworkFootOverlay(
                        song: song,
                        model: model,
                        rect: rect,
                        pose: pose,
                        visible: !model.panes.panelOpen && !artistDrawerOpen
                    )
                }
            }
        }
        .ignoresSafeArea()
    }

    /// Credits, hairline scrubber, transport, volume and the lyrics/output/queue row,
    /// plus a subtle peek strip at the bottom that opens the Spotify-style Artist About cards.
    private func leftControls(compact: Bool, drawerAnim: Animation) -> some View {
        let roomy = UIDevice.current.userInterfaceIdiom == .pad && size.width >= 880 && size.height >= 560
        let scale: CGFloat = roomy ? 1.12 : 1
        return VStack(alignment: .leading, spacing: compact ? 2 : 6) {
            PlayerCredits(song: song, model: model)
            PlayerScrubberView(scrub: model.scrub, loading: player.isSwappingVersion,
                               badge: PlayerQuality.badge(player: player, app: app))
            PlayerTransport(compact: compact)
            if settings.hideVolumeBar {
                Color.clear.frame(height: 32)
            } else {
                PlayerVolumeRow { model.volumeDragging = $0 }
            }
            Spacer().frame(height: compact ? 2 : 6)
            PlayerActions(song: song, model: model)

            if !song.isPodcast {
                ArtistAboutPeekStrip(artistName: artistShortName, isArabic: isArabicUI) {
                    Haptics.shared.play(.select)
                    withAnimation(drawerAnim) {
                        artistDrawerOpen = true
                    }
                    Task { await artistLoader.loadIfNeeded(for: song, repository: app.repository) }
                }
                .padding(.top, 6)
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onEnded { value in
                            if value.translation.height < -24 {
                                Haptics.shared.play(.select)
                                withAnimation(drawerAnim) {
                                    artistDrawerOpen = true
                                }
                                Task { await artistLoader.loadIfNeeded(for: song, repository: app.repository) }
                            }
                        }
                )
            }
        }
        .environment(\.playerControlScale, scale)
    }
}
