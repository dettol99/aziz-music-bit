import BitChordCore
import Downloads
import InnerTube
import OSLog
import PlaybackQueue
import SwiftUI

private let localMusicViewLog = Logger(subsystem: "com.music.bitchord", category: "LocalMusicView")

// MARK: - Shared folder appearance

struct FolderBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            LinearGradient(
                stops: dark ? [
                    .init(color: Color(white: 0.14), location: 0),
                    .init(color: Color(white: 0.08), location: 0.28),
                    .init(color: Color(white: 0.03), location: 0.56),
                    .init(color: Color.black, location: 0.82),
                ] : [
                    .init(color: Color(white: 0.90), location: 0),
                    .init(color: Color(white: 0.96), location: 0.34),
                    .init(color: Color.white, location: 0.78),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            GeometryReader { proxy in
                RadialGradient(
                    stops: dark ? [
                        .init(color: Color.white.opacity(0.06), location: 0),
                        .init(color: Color.clear, location: 1),
                    ] : [
                        .init(color: Color.white.opacity(0.65), location: 0),
                        .init(color: Color.clear, location: 1),
                    ],
                    center: UnitPoint(x: 0.5, y: 0.18),
                    startRadius: 12,
                    endRadius: max(240, proxy.size.width * 0.72)
                )
                .frame(width: proxy.size.width, height: max(320, proxy.size.height * 0.52))
            }
        }
        .ignoresSafeArea()
    }
}

struct FolderCoverStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        let cardTint = dark ? Color(white: 0.08).opacity(0.84) : Color.white.opacity(0.65)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content
            .foregroundStyle(Color.secondary.opacity(dark ? 0.78 : 0.65))
            .liquidGlassSurface(in: shape, interactive: false, tint: cardTint, reduceBlur: settings.reduceDynamicBlur)
            .shadow(color: .black.opacity(dark ? 0.48 : 0.10), radius: 18, y: 10)
            .accessibilityHidden(true)
    }
}

// MARK: - Shared folder controls

struct FolderSearchToggle: View {
    @Binding var searching: Bool
    @Binding var query: String
    var focus: FocusState<Bool>.Binding
    let identifier: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            Haptics.shared.play(.select)
            withAnimation(reduceMotion ? .linear(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.86)) {
                if searching {
                    searching = false
                    query = ""
                    focus.wrappedValue = false
                } else {
                    searching = true
                }
            }
        } label: {
            Image(systemName: searching ? AppSymbol.close : AppSymbol.search)
        }
        .accessibilityLabel(searching ? L10n.closeSearch : L10n.searchThisFolder)
        .accessibilityIdentifier(identifier)
    }
}

/// A folder keeps its header above search and scrolls the input into view as the keyboard appears.
struct FolderSearchField: View {
    @Binding var query: String
    @Binding var searching: Bool
    var focus: FocusState<Bool>.Binding
    let identifier: String
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: AppSymbol.search)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(L10n.searchThisFolder, text: $query)
                .font(CollectionsType.body)
                .focused(focus)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier(identifier)
            Button {
                if query.isEmpty {
                    withAnimation(.snappy(duration: 0.25)) {
                        searching = false
                        focus.wrappedValue = false
                    }
                } else {
                    query = ""
                }
            } label: {
                Image(systemName: AppSymbol.close)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(query.isEmpty ? L10n.closeSearch : L10n.clearSearch)
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .liquidGlassSurface(
            in: RoundedRectangle(cornerRadius: 14, style: .continuous),
            interactive: false,
            reduceBlur: settings.reduceDynamicBlur
        )
        .padding(.horizontal, AppTheme.gutter)
        .padding(.top, 14)
    }
}

struct FolderSearchScroll: ViewModifier {
    let reader: ScrollViewProxy
    let searching: Bool
    var focus: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        content
            .task(id: searching) {
                guard searching else { return }
                do {
                    try await Task.sleep(for: .milliseconds(60))
                } catch {
                    return
                }
                guard !Task.isCancelled, searching else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    reader.scrollTo("localSearch", anchor: .top)
                }
                focus.wrappedValue = true
            }
    }
}

struct FolderSortChoices: View {
    let selection: LocalMusicSort?
    let onSelect: (LocalMusicSort) -> Void

    var body: some View {
        ForEach(LocalMusicSort.allCases, id: \.self) { option in
            Button {
                onSelect(option)
            } label: {
                if option == selection {
                    Label(option.label, systemImage: AppSymbol.check)
                } else {
                    Text(option.label)
                }
            }
        }
    }
}

struct FolderLayoutActions: View {
    let viewType: LibraryViewType
    let identifier: String
    let onSwitch: (LibraryViewType) -> Void
    let onReorder: (() -> Void)?

    var body: some View {
        Button {
            Haptics.shared.play(.select)
            withAnimation(.snappy(duration: 0.3)) {
                onSwitch(viewType == .grid ? .list : .grid)
            }
        } label: {
            Label(viewType == .grid ? L10n.switchToListView : L10n.switchToGridView,
                  systemImage: viewType == .grid ? AppSymbol.listView : AppSymbol.gridView)
        }
        .accessibilityIdentifier("\(identifier).viewType")
        if let onReorder {
            Button {
                Haptics.shared.play(.tap)
                onReorder()
            } label: {
                Label(DownloadsText.customReorder, systemImage: "arrow.up.and.down.text.horizontal")
            }
            .accessibilityIdentifier("\(identifier).customReorder")
        }
    }
}

/// Ports ui/screens/LocalFolder.kt & DetailScreen.kt (release layout for Downloads & Local Music):
/// a centered hero icon card, title/subtitle/duration meta, Play & Shuffle pills,
/// PillSegmentedControl tabs (Songs / Artists / Albums), collapsible top-bar search, sort/view menu,
/// View Quality sheet, and vertically aligned song rows.
struct LocalMusicView: View {
    /// The page's title, which is also what "Playing from" says.
    let title: String
    /// Subtitle shown under the hero title ("Downloaded songs", "Audio files on device", …).
    var subtitle: String? = nil
    let browseId: String
    let songs: [Song]
    var collections: [DownloadedCollection] = []
    /// Shown instead of the tabs' content when there are no songs at all.
    var emptyMessage: String?
    /// The listing hasn't answered yet.
    var isLoading = false
    /// Deletes the rows selected in the Downloads folder.
    var onDelete: (([Song]) -> Void)?
    /// Opens Files importer on Local Music (`local:all`).
    var onImport: (() -> Void)? = nil
    var onLinkFolder: (() -> Void)? = nil
    var onSyncLinkedFolder: (() -> Void)? = nil
    var onUnlinkFolder: (() -> Void)? = nil
    var onToggleMediaLibrary: (() -> Void)? = nil
    var isDownloaded: (String) -> Bool = { _ in false }
    /// Set false when hosted inside a tab/sidebar shell that supplies its own backdrop.
    var showsBackdrop: Bool = true

    @State private var state: LocalMusicState
    @State private var editingPlaylist: LocalPlaylistStore.DevicePlaylist?
    @State private var showingQuality = false
    @State private var showingReorder = false
    @State private var exportBatch: DownloadExportBatch?
    @State private var exportError: String?
    @State private var preparingExport = false
    @State private var confirmingDelete = false
    @State private var searching = false
    @State private var showNavTitle = false
    @State private var fallbackArtworkPool: [String] = []
    @State private var collageSessionSeed: UInt64 = UInt64.random(in: 1...UInt64.max)
    @State private var expandedAlbumSongs: [Song]?
    @State private var loadingExpandedAlbum = false
    @State private var qualityOverrides: [String: LocalLibraryListing.QualityRank] = [:]
    @FocusState private var searchFocused: Bool
    /// Keep directory grouping independent of the song filter and playback updates.
    private struct FolderInput: Equatable {
        let songs: [Song]
        let paths: [String: String]
        let importedTitle: String
    }
    @State private var folderGroups = ViewMemo<FolderInput, [LocalAlbumGroup]>()
    @State private var listings = ViewMemo<LocalMusicListing.Input, LocalMusicListing>()
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    init(title: String, subtitle: String? = nil, browseId: String, songs: [Song],
         collections: [DownloadedCollection] = [], isDownloads: Bool, emptyMessage: String? = nil,
         isLoading: Bool = false, initialTab: LocalMusicState.Tab = .songs, initialLiked: Bool = false,
         onDelete: (([Song]) -> Void)? = nil,
         onImport: (() -> Void)? = nil,
         onLinkFolder: (() -> Void)? = nil, onSyncLinkedFolder: (() -> Void)? = nil,
         onUnlinkFolder: (() -> Void)? = nil, onToggleMediaLibrary: (() -> Void)? = nil,
         isDownloaded: @escaping (String) -> Bool = { _ in false },
         showsBackdrop: Bool = true) {
        self.title = title
        self.subtitle = subtitle
        self.browseId = browseId
        self.songs = songs
        self.collections = collections
        self.emptyMessage = emptyMessage
        self.isLoading = isLoading
        self.onDelete = onDelete
        self.onImport = onImport
        self.onLinkFolder = onLinkFolder
        self.onSyncLinkedFolder = onSyncLinkedFolder
        self.onUnlinkFolder = onUnlinkFolder
        self.onToggleMediaLibrary = onToggleMediaLibrary
        self.isDownloaded = isDownloaded
        self.showsBackdrop = showsBackdrop
        let initial = LocalMusicState(isDownloads: isDownloads)
        let allowed = isDownloads ? LocalMusicState.Tab.basic : LocalMusicState.Tab.allCases
        if allowed.contains(initialTab) {
            initial.tab = initialTab
        }
        if initialLiked && !isDownloads {
            initial.tab = .playlists
            initial.openPlaylist(LocalPlaylistStore.DevicePlaylist.likedID)
        }
        _state = State(initialValue: initial)
    }

    private var isLocalMusic: Bool { browseId == LocalBrowseID.all }

    private var tabs: [LocalMusicState.Tab] {
        isLocalMusic ? LocalMusicState.Tab.allCases : LocalMusicState.Tab.basic
    }

    private var activePlaylist: LocalPlaylistStore.DevicePlaylist? {
        guard let id = state.playlistID else { return nil }
        return model.localPlaylists.devicePlaylists.first { $0.id == id }
    }

    /// Resolve current file URLs on each library refresh without losing temporarily missing IDs.
    private var availableSongs: [String: Song] {
        Dictionary(songs.map { ($0.videoId, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var folders: [LocalAlbumGroup] {
        guard state.tab == .folders else { return [] }
        let paths = DownloadsContext.shared(for: model).service.importFolders
        return folderGroups.value(for: FolderInput(songs: songs, paths: paths, importedTitle: L10n.importedMusic)) {
            LocalLibraryListing.folders(in: $0.songs, paths: $0.paths, importedTitle: $0.importedTitle)
        }
    }

    private var currentDrill: LocalMusicState.DrillDown? {
        if let id = state.folderID, let folder = folders.first(where: { $0.key == id }) {
            return .init(label: folder.title, songs: folder.songs, artworkUrl: folder.thumbnailUrl,
                         folderParent: folder.folderParent)
        }
        guard let playlist = activePlaylist else { return state.drillDown }
        let available = availableSongs
        let tracks = playlist.songIDs.compactMap { available[$0] }
        return .init(label: playlist.displayTitle, songs: tracks, artworkUrl: playlist.isLiked ? nil : tracks.lazy.compactMap(\.thumbnailUrl).first,
                     playlistID: playlist.id)
    }

    private var sort: LocalMusicSort {
        state.isDownloads ? settings.downloadedMusicSort : settings.localMusicSort
    }

    private func setSort(_ value: LocalMusicSort) {
        if state.isDownloads {
            settings.downloadedMusicSort = value
        } else {
            settings.localMusicSort = value
        }
    }

    private var viewType: LibraryViewType {
        state.isDownloads ? settings.downloadedMusicViewType : settings.localMusicViewType
    }

    private var customOrder: [String] {
        settings.localMusicOrder(isDownloads: state.isDownloads)
    }

    private var qualityTaskKey: String {
        guard sort == .qualityDesc else { return "" }
        return songs.map(\.videoId).joined(separator: ",")
    }

    var body: some View {
        let listing = listings.value(
            for: LocalMusicListing.Input(
                songs: songs,
                collections: collections,
                sort: sort,
                query: state.query,
                qualityOverrides: qualityOverrides,
                customOrder: customOrder
            ),
            LocalMusicListing.init(_:)
        )
        VStack(spacing: 0) {
            if state.isSelecting {
                selectionBar
                    .padding(.horizontal, AppTheme.gutter)
                    .padding(.vertical, 8)
            }
            if let drill = currentDrill {
                drillDownList(drill)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .trailing).combined(with: .opacity)))
            } else {
                GeometryReader { proxy in
                    mainScrollContent(listing, containerSize: proxy.size)
                        .coordinateSpace(name: "localFolderScroll")
                }
            }
        }
        .onChange(of: songs) { _, available in state.refreshSelection(available: available) }
        .onChange(of: state.folderID != nil && currentDrill == nil) { _, missing in
            if missing { state.leaveDrillDown() }
        }
        .animation(.snappy(duration: 0.25), value: state.isSelecting)
        .background {
            if showsBackdrop {
                FolderBackdrop()
            }
        }
        .navigationTitle(UIDevice.current.userInterfaceIdiom == .pad ? "" : (showNavTitle || state.isSelecting || state.inDrillDown ? title : ""))
        .onAppear {
            if state.isDownloads {
                collageSessionSeed = UInt64.random(in: 1...UInt64.max)
            }
        }
        .task(id: state.isDownloads) {
            guard state.isDownloads else { return }
            let catalog = await LocalLibraryCatalog.allLibrarySongs(model: model)
            let history = LocalLibraryCatalog.recentHistory(model: model).map(\.song)
            var urls: [String] = []
            for s in catalog.likedSongs + history + catalog.songs {
                if let u = s.thumbnailUrl, !u.isEmpty { urls.append(u) }
            }
            if !Task.isCancelled {
                fallbackArtworkPool = urls
            }
        }
        #if DEBUG
        .task(id: songs.count) { applyDebugTargets(listing) }
        #endif
        .task(id: qualityTaskKey) {
            await inspectQualityRanksIfNeeded()
        }
        // Cancel leaves the current album or artist open. Back then returns to the folder.
        .navigationBarBackButtonHidden(state.isSelecting || state.inDrillDown)
        .toolbar {
            if state.isSelecting {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L10n.cancel) { state.clearSelection() }
                        .accessibilityIdentifier("downloads.cancelSelection")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    let all = selectingAlbums
                        ? listing.albums.allSatisfy { state.isSelected($0) }
                        : state.allSelected(of: state.selectionScope(listing))
                    Button(all ? L10n.deselectAll : L10n.selectAll) {
                        Haptics.shared.play(.select)
                        if all {
                            state.deselectAll()
                        } else {
                            state.selectAll(state.selectionScope(listing), albums: selectingAlbums ? listing.albums : [])
                        }
                    }
                    .accessibilityIdentifier(all ? "downloads.deselectAll" : "downloads.selectAll")
                }
            } else if state.inDrillDown {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.snappy(duration: 0.3)) { _ = state.back() }
                    } label: {
                        Image(systemName: "chevron.backward")
                            .fontWeight(.semibold)
                    }
                    .accessibilityLabel(L10n.back)
                    .accessibilityIdentifier("downloads.back")
                }
                if state.isDownloads {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(L10n.select, action: startSelection)
                            .accessibilityIdentifier("downloads.select")
                    }
                }
            }
            if !state.isSelecting && !state.inDrillDown {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !songs.isEmpty || (isLocalMusic && model.localPlaylists.devicePlaylists.count > 1) {
                        FolderSearchToggle(searching: $searching, query: $state.query, focus: $searchFocused,
                                           identifier: "downloads.searchToggle")
                    }
                    Menu {
                        Section {
                            FolderSortChoices(selection: sort, onSelect: setSort)
                        }
                        Section {
                            FolderLayoutActions(viewType: viewType, identifier: "downloads", onSwitch: { next in
                                if state.isDownloads {
                                    settings.downloadedMusicViewType = next
                                } else {
                                    settings.localMusicViewType = next
                                }
                            }, onReorder: listing.sorted.isEmpty ? nil : {
                                setSort(.custom)
                                showingReorder = true
                            })
                            if let onImport {
                                Button {
                                    Haptics.shared.play(.tap)
                                    onImport()
                                } label: {
                                    Label(DownloadsText.importAudioFiles, systemImage: "folder.badge.plus")
                                }
                                .accessibilityIdentifier("downloads.importMenu")
                            }
                            if !state.isDownloads {
                                if let onLinkFolder {
                                    if settings.isLocalMusicFolderLinked {
                                        Menu {
                                            if let onSyncLinkedFolder {
                                                Button {
                                                    Haptics.shared.play(.tap)
                                                    onSyncLinkedFolder()
                                                } label: {
                                                    Label(DownloadsText.syncLinkedFolder, systemImage: "arrow.triangle.2.circlepath")
                                                }
                                            }
                                            Button {
                                                Haptics.shared.play(.tap)
                                                onLinkFolder()
                                            } label: {
                                                Label(DownloadsText.changeLinkedFolder, systemImage: "folder.badge.plus")
                                            }
                                            if let onUnlinkFolder {
                                                Button(role: .destructive) {
                                                    Haptics.shared.play(.tap)
                                                    onUnlinkFolder()
                                                } label: {
                                                    Label(DownloadsText.unlinkFolder, systemImage: "trash")
                                                }
                                            }
                                        } label: {
                                            Label(DownloadsText.linkedFolderTitle(settings.localMusicFolderName), systemImage: "folder.fill.badge.gearshape")
                                        }
                                    } else {
                                        Button {
                                            Haptics.shared.play(.tap)
                                            onLinkFolder()
                                        } label: {
                                            Label(DownloadsText.linkFolder, systemImage: "folder.badge.plus")
                                        }
                                        .accessibilityIdentifier("downloads.linkFolderMenu")
                                    }
                                }
                                if let onToggleMediaLibrary {
                                    Button {
                                        Haptics.shared.play(.select)
                                        onToggleMediaLibrary()
                                    } label: {
                                        Label(
                                            DownloadsText.appleMusicLibrary,
                                            systemImage: settings.localMusicMediaLibraryEnabled ? AppSymbol.check : "music.note.house"
                                        )
                                    }
                                    .accessibilityIdentifier("downloads.mediaLibraryToggle")
                                }
                            }
                            if state.isDownloads, state.tab == .songs, !listing.songs.isEmpty {
                                Button(action: startSelection) {
                                    Label(L10n.select, systemImage: "checkmark.circle")
                                }
                                Button {
                                    Haptics.shared.play(.select)
                                    state.selectAll(listing.songs)
                                } label: {
                                    Label(L10n.selectAll, systemImage: "checkmark.circle.fill")
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                    }
                    .accessibilityLabel(L10n.sortMusic)
                    .accessibilityIdentifier("downloads.sort")
                    TopBarAccountButton()
                }
            }
        }
        .disabled(preparingExport)
        .task(id: preparingExport) {
            guard preparingExport else { return }
            await prepareExport()
        }
        .sheet(item: $exportBatch) { batch in
            DownloadExportPicker(urls: batch.urls) {
                state.clearSelection()
            }
        }
        .alert(L10n.exportToFiles, isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button(L10n.done, role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
        .sheet(item: $editingPlaylist) { draft in
            DevicePlaylistEditor(draft: draft, songs: listing.sorted) {
                if state.playlistID == draft.id { state.leaveDrillDown() }
            }
        }
        .sheet(isPresented: $showingQuality) {
            DownloadedQualitySheet(
                title: title,
                songs: listing.songs,
                onPlay: { song in
                    if let idx = listing.songs.firstIndex(where: { $0.videoId == song.videoId }) {
                        play(listing.songs, at: idx)
                    } else {
                        play([song], at: 0)
                    }
                },
                onOpenActions: { song in
                    router.present(.songActions(song))
                }
            )
        }
        .sheet(isPresented: $showingReorder) {
            LocalMusicReorderSheet(
                title: title,
                songs: listing.sorted,
                symbol: state.isDownloads ? "arrow.down.to.line" : "folder.fill"
            ) { ids in
                setSort(.custom)
                settings.setLocalMusicOrder(ids, isDownloads: state.isDownloads)
            }
        }
    }

    #if DEBUG
    /// `-downloadsOpen` targets that set the page up (see ``DownloadsDemoService``).
    private func applyDebugTargets(_ listing: LocalMusicListing) {
        guard !songs.isEmpty else { return }
        // Let the destination consume layout options after the initial Downloads screen opens.
        if state.isDownloads && DownloadsDemoService.openTargets.contains("local") { return }
        if DownloadsDemoService.take("grid") {
            if state.isDownloads { settings.downloadedMusicViewType = .grid } else { settings.localMusicViewType = .grid }
        }
        if DownloadsDemoService.take("list") {
            if state.isDownloads { settings.downloadedMusicViewType = .list } else { settings.localMusicViewType = .list }
        }
        if DownloadsDemoService.take("artists") { state.select(.artists) }
        if DownloadsDemoService.take("albums") { state.select(.albums) }
        if isLocalMusic, DownloadsDemoService.take("folders") { state.select(.folders) }
        if DownloadsDemoService.take("drill"), let album = listing.albums.first { state.tap(album) }
        if state.isDownloads, DownloadsDemoService.take("select") {
            for song in listing.songs.prefix(3) { _ = state.hold(song, fromDrillDown: true) }
        }
        if DownloadsDemoService.take("quality") {
            showingQuality = true
        }
    }
    #endif

    // MARK: - Search and selection

    /// Inspects files on disk when sorted by Quality (High to Low) so imported files and downloads
    /// sort strictly by measured codec, bit depth, sample rate, and bitrate.
    @MainActor
    private func inspectQualityRanksIfNeeded() async {
        guard sort == .qualityDesc, !songs.isEmpty else { return }
        var resolved: [String: LocalLibraryListing.QualityRank] = [:]
        for song in songs {
            if Task.isCancelled { return }
            let url = PlaybackSourceFactory.inspectableAudioURL(
                for: song,
                savedURL: model.downloadLibrary.savedFileURL(for: song.videoId)
            )
            guard let url,
                  (!url.isFileURL || FileManager.default.fileExists(atPath: url.path(percentEncoded: false))) else {
                continue
            }
            do {
                let specs = await DownloadedAudioInspector.shared.inspect(song, fileURL: url)
                try Task.checkCancellation()
                resolved[song.videoId] = LocalLibraryListing.QualityRank(
                    tier: specs.tier.sortOrder,
                    bitDepth: specs.bitDepth ?? 0,
                    sampleRateHz: specs.sampleRateHz ?? 0,
                    kbps: specs.effectiveKbps ?? 0
                )
            } catch is CancellationError {
                return
            } catch {
                localMusicViewLog.error("Quality rank inspection failed for \(song.videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        guard !Task.isCancelled else { return }
        qualityOverrides = resolved
    }

    // MARK: - Search & Selection Bar

    private var selectingAlbums: Bool { state.tab == .albums && !state.inDrillDown }

    private func startSelection() {
        Haptics.shared.play(.select)
        state.startSelection()
    }

    private func prepareExport() async {
        defer { preparingExport = false }
        let library = model.downloadLibrary
        let store = library.store
        do {
            let chosen = songs.filter { state.isSelected($0) }
            guard !chosen.isEmpty, chosen.count == state.selectedIds.count else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            let records = try chosen.map { song in
                guard let record = library.records[song.videoId], record.path == library.saved[song.videoId] else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                return record
            }
            let work = Task.detached(priority: .userInitiated) {
                try DownloadExportBatch(records: records, store: store)
            }
            let batch = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            try Task.checkCancellation()
            exportBatch = batch
        } catch is CancellationError {
            return
        } catch {
            localMusicViewLog.error("Could not prepare selected audio files for export: \((error as NSError).code)")
            exportError = L10n.exportFailed(error.localizedDescription)
        }
    }

    private var selectionBar: some View {
        let count = state.selectedIds.count
        return HStack(spacing: 4) {
            Text("\(count) \(L10n.selected)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("downloads.selectedCount")
            Button {
                preparingExport = true
            } label: {
                if preparingExport {
                    ProgressView().frame(width: 44, height: 44)
                } else {
                    ViewThatFits(in: .horizontal) {
                        Label(L10n.exportToFiles, systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize()
                        Image(systemName: "square.and.arrow.up")
                            .frame(width: 44)
                    }
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
            }
            .disabled(count == 0)
            .accessibilityLabel(L10n.exportToFiles)
            .accessibilityIdentifier("downloads.export")
            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(count == 0)
            .accessibilityLabel(L10n.delete)
            .accessibilityIdentifier("downloads.delete")
            .confirmationDialog(L10n.deleteDownloadConfirmation(L10n.songCountPlural(count)),
                                isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button(L10n.delete, role: .destructive) {
                    onDelete?(state.takeSelection(from: songs))
                }
                Button(L10n.cancel, role: .cancel) {}
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .liquidGlassSurface(
            in: RoundedRectangle(cornerRadius: 14, style: .continuous),
            interactive: false,
            reduceBlur: settings.reduceDynamicBlur
        )
    }

    // MARK: - Folder header, tabs and content

    private var heroSymbol: String {
        switch browseId {
        case LocalBrowseID.downloads: return "arrow.down.to.line"
        case LocalBrowseID.all: return "folder.fill"
        default: return "music.note.list"
        }
    }

    private func heroSleeveSize(for size: CGSize) -> CGFloat {
        let widthCap = size.width * 0.72
        let heightCap = size.height * 0.34
        return max(180, min(280, min(widthCap, heightCap)))
    }

    private func downloadsCollageURLs(for listing: LocalMusicListing) -> [String?] {
        var pool: [String] = []
        pool.append(contentsOf: fallbackArtworkPool)
        pool.append(contentsOf: listing.songs.compactMap(\.thumbnailUrl))
        pool.append(contentsOf: listing.albums.compactMap { $0.thumbnailUrl ?? $0.songs.lazy.compactMap(\.thumbnailUrl).first })
        pool.append(contentsOf: listing.artists.compactMap { $0.songs.lazy.compactMap(\.thumbnailUrl).first })
        let salt: UInt64
        switch state.tab {
        case .artists: salt = 0x2222_BBBB_8888_2222
        case .albums: salt = 0x3333_CCCC_9999_3333
        default: salt = 0x1111_AAAA_7777_1111
        }
        return DownloadsCollageSampler.sampleRandom(from: pool, salt: salt, sessionSeed: collageSessionSeed)
    }

    private func downloadsHeroHeader(listing: LocalMusicListing, containerSize: CGSize) -> some View {
        let queue = listing.songs.isEmpty ? listing.sorted : listing.songs
        let missingDuration = listing.sorted.contains { DurationText.millis(from: $0.durationText) == 0 }
        let playtime = missingDuration ? nil : listing.sorted.playtime
        let countText = L10n.trackCountPlural(listing.sorted.count)
        let meta = [countText, playtime].compactMap { $0 }.joined(separator: " · ")
        let heroHeight = max(320, min(390, containerSize.height * 0.45))
        let tabCounts: [LocalMusicState.Tab: Int] = [
            .songs: listing.songs.count,
            .artists: listing.artists.count,
            .albums: listing.albums.count,
        ]

        return ZStack(alignment: .bottomLeading) {
            // Left-side HBO Max–style 15-card tilted fading collage (unique random set per tab + refreshes on re-entry!)
            HStack(spacing: 0) {
                DownloadsHeroCollage(urls: downloadsCollageURLs(for: listing), tab: state.tab)
                    .id("\(state.tab.rawValue)-\(collageSessionSeed)")
                    .transition(.opacity)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .white, location: 0.0),
                                .init(color: .white, location: 0.42),
                                .init(color: .white.opacity(0.24), location: 0.68),
                                .init(color: .clear, location: 0.88),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .animation(.easeInOut(duration: 0.35), value: state.tab)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // Right-side larger luxury vertical tab cards (bottom-to-top: 1=التنزيلات, 2=الفنانون, 3=الألبومات)
            HStack {
                Spacer()
                DownloadsVerticalTabRail(tabs: tabs, selection: state.tab, counts: tabCounts) { next in
                    state.select(next)
                }
                .padding(.trailing, AppTheme.gutter)
            }
            .frame(maxHeight: .infinity, alignment: .center)

            // Left-aligned title, stats & compact Play / Shuffle pills at the SAME vertical level as before
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(CollectionsType.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("localFolderScroll")).maxY } action: { maxY in
                        let shouldShow = maxY < 16
                        if showNavTitle != shouldShow { showNavTitle = shouldShow }
                    }

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if !listing.sorted.isEmpty {
                    Text(meta)
                        .font(CollectionsType.labelSmall)
                        .tracking(0.3)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if !queue.isEmpty {
                    HStack(spacing: 10) {
                        compactPlayButton { play(queue, at: 0) }
                        compactShuffleButton { shuffle(queue) }
                    }
                    .padding(.top, 10)
                }
            }
            .padding(.leading, AppTheme.gutter)
            .padding(.bottom, 16)
            .frame(maxWidth: 390, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func compactPlayButton(action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.play(.tap)
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: AppSymbol.play)
                    .font(.system(size: 13.5, weight: .bold))
                Text(L10n.play)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color(.systemBackground))
            .padding(.horizontal, 20)
            .frame(height: 40)
            .background(Color.primary, in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("downloads.play")
    }

    private func compactShuffleButton(action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.play(.tap)
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: AppSymbol.shuffle)
                    .font(.system(size: 13.5, weight: .bold))
                Text(L10n.shuffle)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 18)
            .frame(height: 40)
            .liquidGlassSurface(
                in: Capsule(style: .continuous),
                interactive: true,
                tint: Color.white.opacity(0.24),
                reduceBlur: settings.reduceDynamicBlur
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.7)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("downloads.shuffle")
    }

    private func heroHeader(listing: LocalMusicListing, containerSize: CGSize) -> some View {
        if state.isDownloads {
            return AnyView(downloadsHeroHeader(listing: listing, containerSize: containerSize))
        }
        let sleeveSize = heroSleeveSize(for: containerSize)
        let queue = listing.songs.isEmpty ? listing.sorted : listing.songs
        let missingDuration = state.isDownloads && listing.sorted.contains { DurationText.millis(from: $0.durationText) == 0 }
        let playtime = missingDuration ? nil : listing.sorted.playtime
        let countText = L10n.trackCountPlural(listing.sorted.count)
        let meta = [countText, playtime].compactMap { $0 }.joined(separator: " · ")

        return AnyView(VStack(spacing: 0) {
            Image(systemName: heroSymbol)
                .font(.system(size: sleeveSize * 0.34, weight: .bold))
                .frame(width: sleeveSize, height: sleeveSize)
                .modifier(FolderCoverStyle())
                .padding(.top, 8)

            Text(title)
                .font(CollectionsType.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, 18)
                .padding(.horizontal, CollectionsMetrics.headerGutter)
                .accessibilityAddTraits(.isHeader)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("localFolderScroll")).maxY } action: { maxY in
                    let shouldShow = maxY < 16
                    if showNavTitle != shouldShow { showNavTitle = shouldShow }
                }

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .padding(.top, 2)
                    .padding(.horizontal, CollectionsMetrics.headerGutter)
            }

            if !listing.sorted.isEmpty {
                Text(meta)
                    .font(CollectionsType.labelSmall)
                    .tracking(0.3)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 4)
                    .padding(.horizontal, CollectionsMetrics.headerGutter)
            }

            if !queue.isEmpty {
                HStack(spacing: 12) {
                    PlayPill(expanded: true, size: 48) {
                        play(queue, at: 0)
                    }
                    DetailSecondaryPill(symbol: AppSymbol.shuffle, label: L10n.shuffle, size: 48, identifier: "downloads.shuffle") {
                        shuffle(queue)
                    }
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, AppTheme.gutter)
                .padding(.top, 18)
            } else if listing.sorted.isEmpty, !isLoading, let onImport {
                VStack(spacing: 10) {
                    Button {
                        Haptics.shared.play(.tap)
                        onImport()
                    } label: {
                        Label(DownloadsText.importAudioFiles, systemImage: "folder.badge.plus")
                            .font(CollectionsType.title)
                            .foregroundStyle(Color(.systemBackground))
                            .padding(.horizontal, 24)
                            .frame(height: 46)
                            .background(Color.primary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("downloads.importPrimary")

                    if let onLinkFolder, !settings.isLocalMusicFolderLinked {
                        Button {
                            Haptics.shared.play(.tap)
                            onLinkFolder()
                        } label: {
                            Label(DownloadsText.linkFolder, systemImage: "arrow.triangle.2.circlepath")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("downloads.linkFolderPrimary")
                    }
                }
                .padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity))
    }

    private func mainScrollContent(_ listing: LocalMusicListing, containerSize: CGSize) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    if !state.isSelecting {
                        heroHeader(listing: listing, containerSize: containerSize)
                    }
                    if searching, !state.isSelecting {
                        FolderSearchField(query: $state.query, searching: $searching, focus: $searchFocused,
                                          identifier: "downloads.search")
                            .id("localSearch")
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .top)),
                                removal: .opacity.combined(with: .move(edge: .top))
                            ))
                    }
                    if isLoading {
                        ListSkeleton(rows: 8)
                            .padding(.top, 16)
                    } else if listing.sorted.isEmpty && !isLocalMusic {
                        if let emptyMessage {
                            LocalMessageState(message: emptyMessage)
                        }
                    } else {
                        if !state.isSelecting && !state.isDownloads {
                            PillSegmentedControl(
                                options: tabs.map {
                                    PillSegmentedOption(value: $0, title: $0.title, accessibilityIdentifier: "downloads.tab.\($0)")
                                },
                                selection: state.tab
                            ) { tab in
                                if tab != state.tab { Haptics.shared.play(.select) }
                                withAnimation(.snappy(duration: 0.25)) { state.select(tab) }
                            }
                            .padding(.horizontal, AppTheme.gutter)
                            .padding(.top, 18)
                            .padding(.bottom, 10)
                        }

                        if listing.sorted.isEmpty, state.tab != .playlists, state.tab != .folders, let emptyMessage {
                            LocalMessageState(message: emptyMessage)
                        } else {
                            switch state.tab {
                            case .songs: songsTab(listing.songs)
                            case .artists: artistsTab(listing.artists)
                            case .albums: albumsTab(listing.albums)
                            case .playlists: playlistsTab
                            case .folders: foldersTab
                            }
                        }
                    }
                }
            }
            .collectionsListBottomInset()
            .scrollDismissesKeyboard(.interactively)
            .modifier(FolderSearchScroll(reader: reader, searching: searching, focus: $searchFocused))
        }
    }

    private var isGrid: Bool { viewType == .grid }

    private func grid(minimum: CGFloat) -> [GridItem] {
        [GridItem(.adaptive(minimum: minimum), spacing: 12, alignment: .top)]
    }

    private func songsHeader(count: Int) -> some View {
        HStack(spacing: 8) {
            LocalSectionHeader(symbol: "music.note.list", title: L10n.songCountPlural(count))
            Spacer(minLength: 8)
            if let onImport {
                Button {
                    Haptics.shared.play(.tap)
                    onImport()
                } label: {
                    Label(DownloadsText.importShort, systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .liquidGlassSurface(
                            in: Capsule(style: .continuous),
                            interactive: true,
                            reduceBlur: settings.reduceDynamicBlur
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(DownloadsText.importAudioFiles)
                .accessibilityIdentifier("downloads.importButton")
            }
            if count > 0, !state.isSelecting {
                if state.isDownloads {
                    Button(action: startSelection) {
                        Text(L10n.select)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .liquidGlassSurface(
                                in: Capsule(style: .continuous),
                                interactive: true,
                                reduceBlur: settings.reduceDynamicBlur
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("downloads.select")
                }
                Button {
                    Haptics.shared.play(.tap)
                    showingQuality = true
                } label: {
                    Label(DownloadsText.viewQuality, systemImage: "waveform")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .liquidGlassSurface(
                            in: Capsule(style: .continuous),
                            interactive: true,
                            reduceBlur: settings.reduceDynamicBlur
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("downloads.viewQualityButton")
            }
        }
    }

    private func currentIndex(in songs: [Song]) -> Int? {
        PlayingMatch.index(in: songs, current: player.currentSong,
                           preferredIndex: player.currentSong?.playbackSourceId == browseId ? player.currentIndex : nil)
    }

    @ViewBuilder
    private func songsTab(_ rows: [Song]) -> some View {
        let current = currentIndex(in: rows)
        if rows.isEmpty, !state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            LocalMessageState(message: L10n.nothingMatches(state.query))
        } else if isGrid {
            VStack(spacing: 0) {
                songsHeader(count: rows.count)
                    .padding(.vertical, 10)
                LazyVGrid(columns: grid(minimum: 140), spacing: 16) {
                    ForEach(IndexedSong.list(rows)) { row in
                        let index = row.index, song = row.song
                        songCard(song, in: rows, at: index, current: current == index, fromDrillDown: false)
                            .prefetchingCovers(after: index, in: rows, pixels: ArtworkSize.card, covers: Self.cover)
                    }
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .accessibilityIdentifier("downloads.songs")
        } else {
            LazyVStack(spacing: 0) {
                songsHeader(count: rows.count)
                    .padding(.horizontal, AppTheme.gutter)
                    .padding(.vertical, 10)
                ForEach(IndexedSong.list(rows)) { row in
                    let index = row.index, song = row.song
                    songRow(song, in: rows, at: index, number: nil, current: current == index, fromDrillDown: false)
                        .prefetchingCovers(after: index, in: rows, covers: Self.cover)
                    if index < rows.count - 1 { LocalRowDivider() }
                }
            }
            .accessibilityIdentifier("downloads.songs")
        }
    }

    @ViewBuilder
    private func artistsTab(_ artists: [LocalArtistGroup]) -> some View {
        if artists.isEmpty, !state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            LocalMessageState(message: L10n.nothingMatches(state.query))
        } else if isGrid {
            VStack(spacing: 0) {
                LocalSectionHeader(symbol: "person.fill", title: L10n.artistCount(artists.count))
                    .padding(.vertical, 10)
                LazyVGrid(columns: grid(minimum: 130), spacing: 16) {
                    ForEach(artists) { artist in
                        LocalArtistCard(artist: artist, onTap: { open(artist) }, onHold: { hold(artist) })
                    }
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .accessibilityIdentifier("downloads.artists")
        } else {
            LazyVStack(spacing: 0) {
                LocalSectionHeader(symbol: "person.fill", title: L10n.artistCount(artists.count))
                    .padding(.horizontal, AppTheme.gutter)
                    .padding(.vertical, 12)
                ForEach(artists) { artist in
                    LocalArtistRow(artist: artist, onTap: { open(artist) }, onHold: { hold(artist) })
                    LocalRowDivider()
                }
            }
            .accessibilityIdentifier("downloads.artists")
        }
    }

    private var foldersTab: some View {
        let query = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = folders.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                || $0.folderParent?.localizedCaseInsensitiveContains(query) == true
        }
        return albumsTab(matches, directories: true)
    }

    @ViewBuilder
    private func albumsTab(_ albums: [LocalAlbumGroup], directories: Bool = false) -> some View {
        if albums.isEmpty {
            LocalMessageState(message: state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              ? (directories ? L10n.noLocalFolders : L10n.noLocalAlbums)
                              : L10n.nothingMatches(state.query))
        } else if isGrid {
            VStack(spacing: 0) {
                if !directories {
                    LocalSectionHeader(symbol: "square.stack.fill", title: L10n.albumCount(albums.count))
                        .padding(.vertical, 10)
                }
                LazyVGrid(columns: grid(minimum: 140), spacing: 16) {
                    ForEach(albums) { album in
                        LocalAlbumCard(album: album, selected: state.isSelected(album),
                                       offersMenu: isLocalMusic && !directories,
                                       onTap: { tap(album) }, onHold: { hold(album) })
                    }
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .accessibilityIdentifier(directories ? "localMusic.folders" : "downloads.albums")
        } else {
            LazyVStack(spacing: 0) {
                if !directories {
                    LocalSectionHeader(symbol: "square.stack.fill", title: L10n.albumCount(albums.count))
                        .padding(.horizontal, AppTheme.gutter)
                        .padding(.vertical, 12)
                }
                ForEach(albums) { album in
                    LocalAlbumRow(album: album, selected: state.isSelected(album),
                                  offersMenu: isLocalMusic && !directories,
                                  onTap: { tap(album) }, onHold: { hold(album) })
                    LocalRowDivider()
                }
            }
            .accessibilityIdentifier(directories ? "localMusic.folders" : "downloads.albums")
        }
    }

    @ViewBuilder
    private var playlistsTab: some View {
        let query = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let available = availableSongs
        let playlists = model.localPlaylists.devicePlaylists.filter {
            query.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(query)
        }
        if query.isEmpty {
            SheetActionRow(symbol: AppSymbol.plus, label: L10n.newPlaylist, identifier: "localMusic.newPlaylist") {
                searchFocused = false
                editingPlaylist = .init(title: "")
            }
        }
        if playlists.isEmpty {
            LocalMessageState(message: L10n.noPlaylistsMatch(query))
        } else {
            let columns = isGrid ? grid(minimum: 140) : [GridItem(.flexible())]
            LazyVGrid(columns: columns, spacing: isGrid ? 16 : 0) {
                ForEach(playlists) { playlist in
                    let group = LocalAlbumGroup.devicePlaylist(id: playlist.id, title: playlist.displayTitle,
                                                               songs: playlist.songIDs.compactMap { available[$0] })
                    let edit: (() -> Void)? = playlist.isLiked ? nil : { editingPlaylist = playlist }
                    let open = {
                        searchFocused = false
                        withAnimation(.snappy(duration: 0.3)) { state.openPlaylist(playlist.id) }
                    }
                    if isGrid {
                        LocalAlbumCard(album: group, onTap: open, onHold: edit)
                    } else {
                        LocalAlbumRow(album: group, onTap: open, onHold: edit)
                        LocalRowDivider()
                    }
                }
            }
            .padding(.horizontal, isGrid ? AppTheme.gutter : 0)
            .accessibilityIdentifier("localMusic.playlists")
        }
    }

    private func drillDownList(_ drill: LocalMusicState.DrillDown) -> some View {
        let displaySongs: [Song] = (state.isDownloads && drill.isAlbum)
            ? (expandedAlbumSongs ?? drill.songs)
            : drill.songs
        let displayDrill = LocalMusicState.DrillDown(
            label: drill.label,
            songs: displaySongs,
            artworkUrl: drill.artworkUrl,
            playlistID: drill.playlistID,
            folderParent: drill.folderParent,
            isAlbum: drill.isAlbum,
            artistHint: drill.artistHint,
            albumId: drill.albumId
        )
        let current = currentIndex(in: displaySongs)
        let drillTaskKey = "\(drill.isAlbum)|\(drill.albumId ?? "")|\(drill.label)|\(drill.artistHint ?? "")"
        return ScrollView {
            VStack(spacing: 0) {
                if state.isSelecting {
                    Text(displayDrill.label)
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.vertical, 12)
                } else {
                    DrillDownHeader(drill: displayDrill,
                                    onBack: {
                                        expandedAlbumSongs = nil
                                        withAnimation(.snappy(duration: 0.3)) { state.leaveDrillDown() }
                                    },
                                    onMore: {
                                        if let playlist = activePlaylist, !playlist.isLiked { editingPlaylist = playlist }
                                        else { openMenu(displayDrill.label, displaySongs) }
                                    })
                    if !displaySongs.isEmpty {
                        DrillDownActions(onShuffle: { shuffle(displaySongs) }, onPlay: { play(displaySongs, at: 0) })
                    } else if displayDrill.isLikedMusic {
                        LocalMessageState(message: L10n.autoEmptyLikedSubtitle)
                    }
                    if loadingExpandedAlbum {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(LanguageBundle.locale.language.languageCode?.identifier == "ar" ? "جاري جلب باقي أغاني الألبوم..." : "Loading full album…")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                    if let playlist = activePlaylist, !playlist.isLiked {
                        Button { editingPlaylist = playlist } label: {
                            Label(L10n.tr("edit_playlist"), systemImage: "pencil")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("localMusic.editPlaylist")
                    }
                }
                if isGrid {
                    LazyVGrid(columns: grid(minimum: 140), spacing: 16) {
                        ForEach(IndexedSong.list(displaySongs)) { row in
                            let index = row.index, song = row.song
                            songCard(song, in: displaySongs, at: index, current: current == index, fromDrillDown: true)
                                .prefetchingCovers(after: index, in: displaySongs, pixels: ArtworkSize.card, covers: Self.cover)
                        }
                    }
                    .padding(.horizontal, AppTheme.gutter)
                    .padding(.bottom, 8)
                } else if UIDevice.current.userInterfaceIdiom == .pad && displaySongs.count >= 4 {
                    let cols = [
                        GridItem(.flexible(), spacing: 18, alignment: .top),
                        GridItem(.flexible(), spacing: 18, alignment: .top)
                    ]
                    LazyVGrid(columns: cols, spacing: 0) {
                        ForEach(IndexedSong.list(displaySongs)) { row in
                            let index = row.index, song = row.song
                            VStack(spacing: 0) {
                                songRow(song, in: displaySongs, at: index, number: index + 1, current: current == index, fromDrillDown: true)
                                LocalRowDivider()
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(IndexedSong.list(displaySongs)) { row in
                            let index = row.index, song = row.song
                            songRow(song, in: displaySongs, at: index, number: index + 1, current: current == index, fromDrillDown: true)
                            if index < displaySongs.count - 1 { LocalRowDivider() }
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("downloads.drillDown")
        .task(id: drillTaskKey) {
            await loadFullAlbumIfNeeded(drill)
        }
    }

    private func loadFullAlbumIfNeeded(_ drill: LocalMusicState.DrillDown) async {
        expandedAlbumSongs = nil
        guard state.isDownloads, drill.isAlbum else {
            loadingExpandedAlbum = false
            return
        }
        loadingExpandedAlbum = true
        defer { loadingExpandedAlbum = false }

        do {
            var targetBrowseId = drill.albumId?.trimmingCharacters(in: .whitespacesAndNewlines)
            if targetBrowseId == nil || targetBrowseId?.isEmpty == true {
                let queryParts = [drill.label, drill.artistHint ?? ""].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let query = queryParts.joined(separator: " ")
                guard !query.isEmpty else { return }
                let results = try await model.repository.search(query: query, filter: .albums)
                guard !Task.isCancelled else { return }
                let lowerLabel = drill.label.lowercased()
                let albumItems: [BrowseItem] = results.compactMap { result in
                    if case .browse(let item) = result, item.type == .album || item.browseId.hasPrefix("MPRE") || item.browseId.hasPrefix("OLAK") {
                        return item
                    }
                    return nil
                }
                let best = albumItems.first(where: { $0.title.lowercased() == lowerLabel })
                    ?? albumItems.first(where: { $0.title.lowercased().contains(lowerLabel) || lowerLabel.contains($0.title.lowercased()) })
                    ?? albumItems.first
                targetBrowseId = best?.browseId
            }
            guard let browseId = targetBrowseId, !browseId.isEmpty, !Task.isCancelled else { return }
            let page = try await model.repository.browseSongs(browseId: browseId)
            guard !Task.isCancelled, !page.songs.isEmpty else { return }

            // Preserve downloaded local Song records (file paths, artwork, quality metadata) while listing all album tracks.
            let localById = Dictionary(drill.songs.map { ($0.videoId, $0) }, uniquingKeysWith: { first, _ in first })
            var merged: [Song] = page.songs.map { online in
                if let local = localById[online.videoId] {
                    return local
                }
                var copy = online
                if copy.thumbnailUrl == nil { copy.thumbnailUrl = drill.artworkUrl }
                if copy.albumName == nil || copy.albumName?.isEmpty == true { copy.albumName = drill.label }
                return copy
            }
            // Append any local downloaded track not present in the fetched list so nothing disappears.
            let mergedIds = Set(merged.map(\.videoId))
            for local in drill.songs where !mergedIds.contains(local.videoId) {
                merged.append(local)
            }
            if !Task.isCancelled {
                expandedAlbumSongs = merged
            }
        } catch {
            // Offline or unavailable: keep showing downloaded tracks silently.
        }
    }

    // MARK: - Rows

    /// The cover a row draws straight from its artwork string, to load ahead of the scroll.
    /// track's cover goes through the resolver instead, which a prefetch can't reach.
    private static func cover(_ song: Song) -> [String?] {
        LocalArtwork.needsResolver(song) ? [] : [song.thumbnailUrl]
    }

    private func songRow(_ song: Song, in list: [Song], at index: Int, number: Int?, current: Bool, fromDrillDown: Bool) -> some View {
        LocalSongRow(
            song: song,
            selecting: state.isSelecting,
            trackNumber: number,
            fileURL: model.downloadLibrary.savedFileURL(for: song.videoId),
            selected: state.isSelected(song),
            isCurrent: current,
            isDownloaded: isDownloaded(song.videoId),
            onTap: { tap(list, at: index) },
            onHold: { hold(song, fromDrillDown: fromDrillDown) },
            // Downloads redefines the hold as "select", so the ⋯ carries the song menu itself.
            onMore: { router.present(.songActions(song)) },
            onSwipe: { _ = player.queueFromSwipe(song) }
        )
    }

    private func songCard(_ song: Song, in list: [Song], at index: Int, current: Bool, fromDrillDown: Bool) -> some View {
        LocalSongCard(
            song: song,
            selecting: state.isSelecting,
            selected: state.isSelected(song),
            isCurrent: current,
            onTap: { tap(list, at: index) },
            onHold: { hold(song, fromDrillDown: fromDrillDown) }
        )
    }

    // MARK: - Actions (MainActivity's callbacks)

    private var source: QueueSource {
        let name = state.folderID != nil ? currentDrill?.label : activePlaylist?.displayTitle
        return QueueSource(title: name ?? title, type: .browse, id: browseId)
    }

    private func tap(_ list: [Song], at index: Int) {
        guard list.indices.contains(index) else { return }
        if !state.tap(list[index]) { play(list, at: index) }
    }

    private func hold(_ song: Song, fromDrillDown: Bool) {
        let selected = withAnimation(.snappy(duration: 0.25)) { state.hold(song, fromDrillDown: fromDrillDown) }
        if !selected { router.present(.songActions(song)) }
    }

    private func tap(_ album: LocalAlbumGroup) {
        if album.folderParent != nil { searchFocused = false }
        withAnimation(.snappy(duration: 0.3)) { state.tap(album) }
    }

    private func hold(_ album: LocalAlbumGroup) {
        let selected = withAnimation(.snappy(duration: 0.25)) { state.hold(album) }
        guard !selected else { return }
        if isLocalMusic, album.folderParent == nil {
            openGroupMenu(album.title, album.songs, type: .album)
        } else {
            openMenu(album.title, album.songs)
        }
    }

    private func hold(_ artist: LocalArtistGroup) {
        if isLocalMusic {
            openGroupMenu(artist.name, artist.songs, type: .artist)
        } else {
            openMenu(artist.name, artist.songs)
        }
    }

    /// Return Now Playing to Local Music while keeping the exact tracks of the held row or card.
    private func openGroupMenu(_ label: String, _ tracks: [Song], type: BrowseType) {
        guard !tracks.isEmpty else { return }
        searchFocused = false
        let item = BrowseItem(browseId: LocalBrowseID.all, title: label, subtitle: L10n.songCountPlural(tracks.count),
                              thumbnailUrl: tracks.lazy.compactMap(\.thumbnailUrl).first, type: type)
        CollectionsStore.shared(for: model).pageMenuContext = (item.browseId, tracks)
        router.present(.browseActions(item))
    }

    private func open(_ artist: LocalArtistGroup) {
        withAnimation(.snappy(duration: 0.3)) { state.open(artist) }
    }

    private func play(_ list: [Song], at index: Int) {
        guard !list.isEmpty else { return }
        _ = player.play(list, startAt: index, source: source)
    }

    private func shuffle(_ list: [Song]) {
        guard !list.isEmpty else { return }
        _ = player.shufflePlay(list, source: source)
    }

    /// An artist or album grouping held, or a drill-down's ⋯: the album menu with the rows already in
    /// hand, since nothing here has a browse id to fetch (MainActivity's `onCollectionLongPress`).
    /// A release downloaded whole is named by its record, so the menu can offer Delete download.
    private func openMenu(_ label: String, _ grouped: [Song]) {
        let record = collections.first { $0.title == label && $0.songs == grouped }
        let browseId = record.map { DownloadLibrary.pageId(for: $0.id) } ?? "local:group:\(label)"
        let first = grouped.first
        let credit = first?.artist ?? ""
        let item = BrowseItem(browseId: browseId, title: label, subtitle: credit == label ? "" : credit,
                              thumbnailUrl: record?.thumbnailUrl ?? first?.thumbnailUrl, type: .other)
        CollectionsStore.shared(for: model).pageMenuContext = (browseId, grouped)
        router.present(.browseActions(item))
    }
}

/// The Songs / Artists / Albums row (TabRow with LocalTab and the secondary indicator). A segmented
/// control is iOS's usual answer, but Android's tabs carry an icon beside each label and an
/// underline, and are kept.
struct LocalTabRow: View {
    let selection: LocalMusicState.Tab
    let onSelect: (LocalMusicState.Tab) -> Void
    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 0) {
            ForEach(LocalMusicState.Tab.basic) { tab in
                let selected = tab == selection
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 0) {
                        Label(tab.title, systemImage: tab.symbol)
                            .font(.subheadline.weight(.semibold))
                            .labelStyle(TabLabelStyle())
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 4)
                            .frame(maxWidth: .infinity)
                        ZStack {
                            if selected {
                                Capsule()
                                    .fill(Color.accentColor)
                                    .frame(height: 3)
                                    .matchedGeometryEffect(id: "indicator", in: indicator)
                            }
                        }
                        .frame(height: 3)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .accessibilityIdentifier("downloads.tab.\(tab)")
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(.separator)).frame(height: 0.5)
        }
    }

    private struct TabLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                configuration.icon.imageScale(.small)
                configuration.title.lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
}

/// A row of a track list and its place in it, keyed by the track: an offset would hand one row's
/// state (a remote cover still loading, a swipe half done) to whichever track lands in its slot when
/// the filter or the sort changes. Android keyed by `"${videoId}_$index"`, but with the place in the
/// key one new download at the top of "newest first" shifts every place, so every row was rebuilt
/// and its cover drawn again. A track listed twice is told apart by how many times it has
/// come up so far, as the queue's rows are.
struct IndexedSong: Identifiable {
    let index: Int
    let song: Song
    let id: String

    static func list(_ songs: [Song]) -> [IndexedSong] {
        var seen: [String: Int] = [:]
        return songs.enumerated().map { index, song in
            let repeats = seen[song.videoId, default: 0]
            seen[song.videoId] = repeats + 1
            return IndexedSong(index: index, song: song, id: repeats == 0 ? song.videoId : "\(song.videoId)#\(repeats)")
        }
    }
}

/// The hairline between rows, inset to the text (ROW_DIVIDER_INSET).
private struct LocalRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color(.separator).opacity(0.5))
            .frame(height: 0.5)
            .padding(.leading, AppTheme.gutter + 52 + 14)
            .accessibilityHidden(true)
    }
}

/// DrillDownHeader: clean `square_head` layout matching apple-music-rust's `album/square.rs` on iPad
/// (crisp rounded cover with soft shadow beside bold title and metadata — zero blurry smear bar),
/// while staying compact and centered on iPhone and keeping our exact active theme backdrop.
private struct DrillDownHeader: View {
    let drill: LocalMusicState.DrillDown
    let onBack: () -> Void
    let onMore: () -> Void

    private var heroArtwork: String? {
        drill.artworkUrl ?? drill.songs.lazy.compactMap(\.thumbnailUrl).first
    }
    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button(action: onBack) {
                    Image(systemName: "arrow.backward")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.back)
                .accessibilityIdentifier("downloads.drillDown.back")
                Spacer()
                if !drill.isLikedMusic {
                    Button(action: onMore) {
                        Image(systemName: AppSymbol.more)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.more)
                    .accessibilityIdentifier("downloads.drillDown.more")
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .padding(.top, isPad ? 64 : 8)

            if isPad {
                HStack(alignment: .center, spacing: 26) {
                    coverView(size: 210, corner: 18)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(drill.label)
                            .font(.system(size: 36, weight: .bold))
                            .lineLimit(2)
                            .foregroundStyle(.primary)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("downloads.drillDown.title")
                        Text(subtitle)
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, AppTheme.gutter)
                .padding(.bottom, 8)
            } else {
                VStack(spacing: 12) {
                    coverView(size: 188, corner: 16)
                    VStack(spacing: 4) {
                        Text(drill.label)
                            .font(.title.bold())
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("downloads.drillDown.title")
                        Text(subtitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, AppTheme.gutter)
                .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func coverView(size: CGFloat, corner: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.primary.opacity(0.08))
            if let artwork = heroArtwork, !artwork.isEmpty {
                ArtworkImage(artwork, pixels: ArtworkSize.card, cornerRadius: corner)
            } else {
                Image(systemName: placeholder)
                    .font(.system(size: size * 0.30, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.20), radius: 14, y: 6)
        .accessibilityHidden(true)
    }

    private var placeholder: String {
        if drill.isLikedMusic { return AppSymbol.heartFilled }
        if drill.folderParent != nil { return "folder.fill" }
        if drill.playlistID != nil { return "music.note.list" }
        return drill.artworkUrl == nil ? "person.fill" : "square.stack.fill"
    }

    private var subtitle: String {
        let count = L10n.trackCountPlural(drill.songs.count)
        if let parent = drill.folderParent { return parent.isEmpty ? count : parent + " · " + count }
        if drill.playlistID != nil { return L10n.playlist + " · " + count }
        return drill.artworkUrl == nil ? L10n.artist + " · " + count : count
    }
}

/// DrillDownActionRow: the round Shuffle button and the Play pill, on frosted glass.
private struct DrillDownActions: View {
    let onShuffle: () -> Void
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onShuffle) {
                Image(systemName: AppSymbol.shuffle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 50, height: 50)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.shuffle)
            .accessibilityIdentifier("downloads.drillDown.shuffle")
            Button(action: onPlay) {
                Label(L10n.play, systemImage: AppSymbol.play)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 32)
                    .frame(minHeight: 50)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("downloads.drillDown.play")
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, AppTheme.gutter)
        .padding(.vertical, 10)
        .padding(.bottom, 4)
    }
}
