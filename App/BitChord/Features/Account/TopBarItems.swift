import BitChordCore
import Downloads
import InnerTube
import SwiftUI
import UIKit

// The trailing items of MainActivity.kt's FrostedTopBar (the `actions` block, ~lines 3090–3200),
// placed by RootTabView on every page of every tab: the History clock (Library's own page only),
// the download-batch ring (only while there is a batch to report on), and the account photo.
//
// Android shows none of them while Settings or Account & integrations is open, nor on the pages
// opened from those (they stay "open" underneath); here, that is any page whose tab has Settings or
// the account page on its stack. The app-update icon is not ported (in-app updates are out of scope,
// PORTING.md). Sort buttons on album/playlist pages and "Show all" grids sit here too, left of the
// photo as on Android: from a page's own toolbar they landed right of it and pushed it along.

/// Where a page sits, which decides the trailing top-bar items.
struct TopBarPlacement: Equatable {
    let tab: AppTab
    /// Nil for the tab's own page.
    let route: AppRoute?
    /// The tab's whole stack.
    let path: [AppRoute]

    /// Android hides every trailing item under Settings and Account & integrations.
    var showsItems: Bool {
        !path.contains(where: \.isSettingsOrAccount)
    }

    var showsDownloadButton: Bool {
        showsItems && route != .downloadQueue
    }

    /// History sits left of the photo, and only on Library itself: a history is a record of what
    /// was played, which reads as that tab's business rather than every tab's.
    var showsHistory: Bool {
        showsItems && tab == .library && route == nil
    }

    enum SortButton: Equatable {
        case songs(browseId: String)
        case library
    }

    /// The page's sort: an album or playlist's track list (the device's folders carry their own
    /// control), or a Library "Show all" grid.
    var sortButton: SortButton? {
        guard showsItems else { return nil }
        switch route {
        case .album(let browseId, _), .playlist(let browseId, _):
            let hasOwnControl = LocalBrowseID.isLocal(browseId) && !browseId.hasPrefix(LocalBrowseID.playlistPrefix)
            return hasOwnControl ? nil : .songs(browseId: browseId)
        case .libraryShowAll:
            return .library
        default:
            return nil
        }
    }

    /// Browse id when positioned on an album or playlist detail page (`isReleaseDetail`).
    var releaseBrowseId: String? {
        guard showsItems else { return nil }
        switch route {
        case .album(let browseId, _), .playlist(let browseId, _): return browseId
        default: return nil
        }
    }

    var isReleaseDetail: Bool { releaseBrowseId != nil }

    private var isLocalFolderRoute: Bool {
        switch route {
        case .folder, .offlineBackup: return true
        default: return false
        }
    }

    /// Android leaves the profile avatar off album/playlist detail pages (already crowded by
    /// Search / Sort / More), and `LocalMusicView` places the account button itself at the
    /// trailing end of `[Search | Sort | Account]` matching Android's folder top bar.
    var showsAccountButton: Bool {
        showsItems && !isReleaseDetail && !isLocalFolderRoute
    }
}

extension View {
    /// Adds the shared trailing top-bar items for a page at `placement`.
    func appTopBar(_ placement: TopBarPlacement) -> some View {
        modifier(AppTopBarItems(placement: placement))
    }
}

private struct AppTopBarItems: ViewModifier {
    let placement: TopBarPlacement
    @Environment(AppRouter.self) private var router

    func body(content: Content) -> some View {
        // Keep a tab root's trailing toolbar items structurally mounted while Settings/Account
        // are pushed over it (and while Now Playing's clear `.fullScreenCover` opens/closes):
        // conditionally removing them from a backgrounded root causes iOS 26/27 `UINavigationBar`
        // to drop the trailing profile button when returning to Home.
        let keepRootItems = placement.route == nil
        let showActionsGroup = placement.showsItems && (
            placement.showsHistory ||
            placement.releaseBrowseId != nil ||
            placement.sortButton != nil
        )
        let showsAccountItem = keepRootItems || placement.showsAccountButton

        content
            .background {
                TopBarNavigationRedraw(
                    playerPresented: router.nowPlaying.isPresented,
                    sheetPresented: router.sheet != nil,
                    showsAccount: placement.showsAccountButton
                )
            }
            .toolbar {
                if showActionsGroup || placement.showsItems {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if placement.showsHistory {
                            Button {
                                router.open(.history)
                            } label: {
                                Image(systemName: AppSymbol.history)
                            }
                            .accessibilityLabel(L10n.listeningHistory)
                            .accessibilityIdentifier("topBar.history")
                        }
                        if let releaseId = placement.releaseBrowseId {
                            DetailTopBarSearchButton(browseId: releaseId)
                        }
                        switch placement.sortButton {
                        case .songs(let browseId): SongSortButton(browseId: browseId)
                        case .library: LibrarySortButton()
                        case nil: EmptyView()
                        }
                        if let releaseId = placement.releaseBrowseId {
                            DetailTopBarMoreButton(browseId: releaseId)
                        }
                        if placement.showsDownloadButton {
                            TopBarDownloadButton()
                        }
                    }
                }
                if showsAccountItem {
                    ToolbarItem(placement: .topBarTrailing) {
                        TopBarAccountButton()
                            .opacity(placement.showsAccountButton ? 1 : 0)
                            .allowsHitTesting(placement.showsAccountButton)
                            .accessibilityHidden(!placement.showsAccountButton)
                    }
                }
            }
    }
}

/// Forces UIKit's `UINavigationBar` to lay out trailing bar items after route pops, tab switches,
/// and `.fullScreenCover` dismissals (with `.presentationBackground(.clear)`, UIKit does not fire
/// `viewDidAppear` on the presenting navigation controller when closing Now Playing).
private struct TopBarNavigationRedraw: UIViewControllerRepresentable {
    let playerPresented: Bool
    let sheetPresented: Bool
    let showsAccount: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        let wasPresented = context.coordinator.wasPlayerPresented
        let wasSheet = context.coordinator.wasSheetPresented
        let couldShowAccount = context.coordinator.wasShowingAccount
        context.coordinator.wasPlayerPresented = playerPresented
        context.coordinator.wasSheetPresented = sheetPresented
        context.coordinator.wasShowingAccount = showsAccount

        let coverJustClosed = wasPresented && !playerPresented
        let sheetJustClosed = wasSheet && !sheetPresented
        let accountRestored = !couldShowAccount && showsAccount
        if coverJustClosed || sheetJustClosed || accountRestored {
            controller.scheduleRedraw()
        }
    }

    final class Coordinator {
        var wasPlayerPresented = false
        var wasSheetPresented = false
        var wasShowingAccount = true
    }

    final class Controller: UIViewController {
        private var pendingWork: [DispatchWorkItem] = []

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            redrawNow()
        }

        func scheduleRedraw() {
            cancelPending()
            redrawNow()
            for delay in [0.06, 0.25] {
                let work = DispatchWorkItem { [weak self] in
                    self?.redrawNow()
                }
                pendingWork.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }

        private func cancelPending() {
            for work in pendingWork { work.cancel() }
            pendingWork.removeAll()
        }

        private func redrawNow() {
            guard let navBar = navigationController?.navigationBar else { return }
            navBar.setNeedsLayout()
            navBar.layoutIfNeeded()
        }
    }
}

private final class TopBarButtonFrameBox {
    var rect: CGRect = .zero
}

private struct DetailTopBarSearchButton: View {
    let browseId: String
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        let songs = model.map { CollectionsStore.shared(for: $0).page(browseId)?.songs.value ?? [] } ?? []
        if !songs.isEmpty, let router {
            let searching = router.detailSearchingBrowseId == browseId
            let reduceMotion = (settings?.reduceAnimation ?? false) || systemReduceMotion
            Button {
                Haptics.shared.play(.tap)
                withAnimation(reduceMotion ? .linear(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.86)) {
                    router.detailSearchingBrowseId = searching ? nil : browseId
                }
            } label: {
                Image(systemName: searching ? AppSymbol.close : AppSymbol.search)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(searching ? L10n.closeSearch : L10n.searchThisList)
            .accessibilityIdentifier("detail.search")
        }
    }
}

private struct DetailTopBarMoreButton: View {
    let browseId: String
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(AppSettings.self) private var settings: AppSettings?
    @State private var frameBox = TopBarButtonFrameBox()

    var body: some View {
        if let model,
           let page = CollectionsStore.shared(for: model).page(browseId),
           let rawSongs = page.songs.value,
           !rawSongs.isEmpty {
            Button {
                let store = CollectionsStore.shared(for: model)
                let sort = settings?.detailSongSort(for: browseId) ?? .default
                // Keep the page menu, but let its actions fetch every track if paging is unfinished.
                let sorted = store.incompletePages.contains(browseId) ? [] : rawSongs.sortedForDetail(sort)
                let stamped = sorted.map { song -> Song in
                    var copy = song.withFallbackArtwork(page.thumbnailUrl)
                    if page.type == .album, copy.albumName == nil {
                        copy.albumName = page.title
                    }
                    return copy
                }
                store.pageMenuContext = (browseId, stamped)
                Haptics.shared.play(.tap)
                let item = BrowseItem(
                    browseId: browseId,
                    title: page.title,
                    subtitle: page.subtitle,
                    thumbnailUrl: page.thumbnailUrl,
                    type: page.type
                )
                router?.present(.browseActions(item), sourceFrame: frameBox.rect)
            } label: {
                Image(systemName: AppSymbol.more)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rect in
                frameBox.rect = rect
            }
            .accessibilityLabel(L10n.more)
            .accessibilityIdentifier("detail.more")
        }
    }
}

// MARK: - Account photo

/// The account affordance at the end of the bar: a fixed person glyph (the app is always
/// signed out), opening Settings where scrobbling lives.
struct TopBarAccountButton: View {
    @Environment(AppRouter.self) private var router

    /// Android `AVATAR_SIZE`.
    static let avatarSize: CGFloat = 28

    var body: some View {
        Button {
            router.open(.settings)
        } label: {
            AccountAvatar(url: nil, size: Self.avatarSize)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .fixedSize()
        .accessibilityLabel(L10n.accountScrobbling)
        .accessibilityIdentifier("topBar.account")
    }
}

// MARK: - Download batch

/// The download-batch indicator left of the photo (Android `TopBarDownloadButton`): present only
/// while a batch is running or finished-but-unseen, a ring of the whole batch's progress with an
/// arrow inside while busy, then a tick — or a warning if anything failed. Opens the download
/// manager.
///
/// It waits for the app to have opened the download manager itself (a moment after launch, off the
/// first frame) rather than opening it early to ask.
struct TopBarDownloadButton: View {
    @Environment(AppModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.downloadsReady) private var downloadsReady

    var body: some View {
        if downloadsReady {
            DownloadBatchIndicator(state: model.downloads.session.state) {
                Haptics.shared.play(.select)
                router.open(.downloadQueue)
            }
        }
    }
}

/// The indicator for one batch state.
struct DownloadBatchIndicator: View {
    let state: DownloadSession.State
    let action: () -> Void

    var body: some View {
        if state.visible {
            let failed = state.failed > 0
            let tint: Color = failed ? .red : .accentColor
            Button(action: action) {
                ZStack {
                    if state.busy {
                        Circle().stroke(tint.opacity(0.22), lineWidth: 2)
                        // Never quite zero: a ring pinned at nothing reads as stalled.
                        Circle()
                            .trim(from: 0, to: max(state.fraction, 0.02))
                            .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeInOut(duration: 0.3), value: state.fraction)
                    }
                    Image(systemName: DownloadBatchIndicator.symbol(for: state))
                        .font(.system(size: state.busy ? 11 : 17, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 26, height: 26)
            }
            .accessibilityLabel(DownloadBatchIndicator.accessibilityLabel(for: state))
            .accessibilityIdentifier("topBar.downloads")
            .transition(.opacity.combined(with: .scale))
        }
    }

    static func symbol(for state: DownloadSession.State) -> String {
        if state.failed > 0 { return "exclamationmark.circle" }
        return state.busy ? "arrow.down" : "checkmark.circle"
    }

    static func accessibilityLabel(for state: DownloadSession.State) -> String {
        if state.busy { return L10n.downloadsProgress(Int(state.fraction * 100)) }
        if state.failed > 0 { return L10n.downloadsFailedCount(state.failed) }
        return L10n.downloadsFinished
    }
}

private struct DownloadsReadyKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True once the app has opened its download manager (RootTabView sets it a moment after
    /// launch), so the top bar can read the batch without forcing it open on the first frame.
    var downloadsReady: Bool {
        get { self[DownloadsReadyKey.self] }
        set { self[DownloadsReadyKey.self] = newValue }
    }
}
