import BitChordCore
import Downloads
import Foundation
import Observation

// The outside world the Downloads screens stand on — the parts of MainActivity.kt and
// MainViewModel.kt that fed LocalMusicScreen and DownloadManagerSheet: the device folders' track
// lists (`openDetail` / `reloadLocalDetail` for `local:downloads` and `local:all`), the download
// record's releases (`Downloads.collectionsAmong`), delete (`Downloads.delete`), the queue's
// cancel/retry. Behind a protocol so tests and the screenshot fixtures can stand in for
// the disk and the network.

/// Which on-device folder a ``DownloadsScreen`` shows. Android drew both with the same
/// LocalMusicScreen; only the list, the empty message and whether it is the Downloads folder
/// (long-press selects, releases lead the Albums tab) differ.
enum LocalFolder: String, Hashable, CaseIterable {
    /// `local:downloads` — what this app downloaded.
    case downloads
    /// `local:all` — every track on the device. On iOS there is no MediaStore to scan (PORTING Q8):
    /// the files are the ones imported through Files, plus the downloads, as Android's Music folder
    /// held both.
    case localMusic

    var browseId: String {
        switch self {
        case .downloads: return LocalBrowseID.downloads
        case .localMusic: return LocalBrowseID.all
        }
    }

    /// The folder a device-folder browse id names, nil for any other id. Read back out of
    /// ``browseId`` rather than repeating the ids, so the pair can't drift.
    init?(browseId: String) {
        guard let folder = LocalFolder.allCases.first(where: { $0.browseId == browseId }) else { return nil }
        self = folder
    }

    /// The Library card's title, which is what the page bills itself as (`page.title`).
    var title: String {
        switch self {
        case .downloads: return L10n.downloads
        case .localMusic: return L10n.localMusic
        }
    }

    /// Hero subtitle under the title, matching Android (`Downloaded songs` / `Audio files on device`).
    var subtitle: String {
        switch self {
        case .downloads: return L10n.downloadedSongs
        case .localMusic: return L10n.audioFilesOnDevice
        }
    }

    /// What the page says when it has no tracks (MainViewModel's `UiState.Error` for the folder).
    var emptyMessage: String {
        switch self {
        // Android hard-coded "No downloaded tracks"; it lives in Downloads.xcstrings here.
        case .downloads: return DownloadsText.noDownloadedTracks
        case .localMusic: return L10n.noLocalAudioFound
        }
    }
}

/// What the Downloads screens need from the app.
@MainActor
protocol DownloadsService: AnyObject {
    /// This sitting's download batch, for the manager sheet and the top-bar indicator.
    var session: DownloadSession { get }
    /// Changes whenever what is on disk or on record changes, so an open folder re-reads itself
    /// (MainActivity's `LaunchedEffect(savedDownloads, savedCollections)`). Reading it from a view
    /// body registers the dependency.
    var libraryVersion: Int { get }
    /// User-visible directory paths keyed by imported track ID.
    var importFolders: [String: String] { get }
    /// The folder's tracks. Checks the files off the main actor and may prune the record, so call it
    /// outside a view body.
    func songs(in folder: LocalFolder) async -> [Song]
    /// The releases downloaded whole among `songs` (`Downloads.collectionsAmong`).
    func collections(among songs: [Song]) -> [DownloadedCollection]
    /// Whether the record says `videoId` is saved — the row's downloaded badge.
    func isDownloaded(_ videoId: String) -> Bool
    /// Deletes the files behind `videoIds` and reports the space freed.
    @discardableResult func delete(_ videoIds: [String]) -> DownloadDeletion
    /// Copies audio picked in Files into the library (the Local Music folder's source on iOS).
    func importFiles(at urls: [URL]) async -> LocalImportResult
    /// Syncs a user-linked folder bookmark and/or enabled Apple Music Library songs into Local Music.
    func syncLocalMusic(force: Bool) async -> Int
    /// Links `folderURL` via a persistent security-scoped bookmark and imports its eligible tracks.
    func linkLocalFolder(at folderURL: URL) async -> Int
    /// Removes the linked Files folder bookmark and its scan index.
    func unlinkLocalFolder()
    /// Enables or disables optional Apple Music / Media Library syncing. Returns the resulting authorization state.
    func setMediaLibrarySync(enabled: Bool) async -> MediaLibraryPermission
    func cancelDownload(_ videoId: String)
    func retryDownload(_ videoId: String)
    /// Re-queues every failed item in the sitting.
    func retryAllFailedDownloads()
    /// Clears settled session rows and dismisses stale active failure badges.
    func clearDownloadSession()
    /// Whether the queue is holding for Wi-Fi (Wi-Fi only on, connection metered) — the held row's
    /// "why it isn't moving" label on the manager sheet.
    var isWaitingForWiFi: Bool { get }

    /// Format/quality metadata for a completed download row.
    func downloadSpecs(for song: Song) -> DownloadedAudioSpecs?
}

extension DownloadsService {
    func downloadSpecs(for song: Song) -> DownloadedAudioSpecs? { nil }
    func syncLocalMusic(force: Bool) async -> Int { 0 }
    func linkLocalFolder(at folderURL: URL) async -> Int { 0 }
    func unlinkLocalFolder() {}
    func setMediaLibrarySync(enabled: Bool) async -> MediaLibraryPermission { .unavailable }

    func retryAllFailedDownloads() {
        let failed = session.state.items
            .filter { if case .failed = $0.progress { return true }; return false }
            .sorted { $0.sequence < $1.sequence }
        failed.forEach { retryDownload($0.videoId) }
    }

    func clearDownloadSession() {
        session.clear()
    }
}

/// The running app's downloads and library.
@MainActor
final class LiveDownloadsService: DownloadsService {
    private unowned let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    private var library: DownloadLibrary { model.downloadLibrary }
    private var settings: AppSettings { model.settings }

    var session: DownloadSession { model.downloads.session }

    var libraryVersion: Int {
        var hasher = Hasher()
        hasher.combine(library.saved)
        hasher.combine(library.records.count)
        hasher.combine(library.collections.keys.sorted())
        hasher.combine(model.localMusicSyncRevision)
        hasher.combine(settings.localMusicMediaLibraryEnabled)
        hasher.combine(settings.localMusicFolderName)
        return hasher.finalize()
    }

    private let folderPaths = ViewMemo<[String: SavedTrackRecord], [String: String]>()
    var importFolders: [String: String] {
        folderPaths.value(for: library.records) { $0.compactMapValues(\.sourceFolder) }
    }

    func songs(in folder: LocalFolder) async -> [Song] {
        switch folder {
        case .downloads:
            return await library.listSongs(includeImported: false)
        case .localMusic:
            let imported = await library.listImportedSongs()
            guard settings.localMusicMediaLibraryEnabled else {
                LocalMediaLibrarySync.shared.clearCache()
                return imported
            }
            let mediaSongs = await LocalMediaLibrarySync.shared.refreshIfAuthorized(store: library.store, force: false)
            if mediaSongs.isEmpty { return imported }
            var seen = Set(imported.map(\.videoId))
            return imported + mediaSongs.filter { seen.insert($0.videoId).inserted }
        }
    }

    func collections(among songs: [Song]) -> [DownloadedCollection] { library.collectionsAmong(songs) }
    func isDownloaded(_ videoId: String) -> Bool { library.isDownloaded(videoId) }

    func downloadSpecs(for song: Song) -> DownloadedAudioSpecs? {
        guard let record = library.records[song.videoId] else { return nil }
        let fileURL = library.savedFileURL(for: song.videoId)
        var annotated = song
        annotated.downloadFormat = record.downloadFormat ?? song.downloadFormat
        annotated.localPath = fileURL?.path(percentEncoded: false) ?? song.localPath
        return DownloadedAudioSpecs.fallback(for: annotated, fileURL: fileURL)
    }
    func delete(_ videoIds: [String]) -> DownloadDeletion { library.delete(videoIds) }

    func importFiles(at urls: [URL]) async -> LocalImportResult {
        await LocalMusicImporter(library: library).importItems(at: urls)
    }

    func syncLocalMusic(force: Bool) async -> Int {
        var added = 0
        var folderUnreadable = false
        if let bookmark = settings.localMusicFolderBookmark {
            let syncer = LocalFolderSync(library: library)
            let outcome = await syncer.sync(bookmarkData: bookmark)
            folderUnreadable = outcome.bookmarkUnreadable
            if let refreshed = outcome.refreshedBookmark, settings.localMusicFolderBookmark == bookmark {
                settings.setLinkedLocalFolder(bookmark: refreshed, name: settings.localMusicFolderName)
            }
            added += outcome.importedCount
        }
        if settings.localMusicMediaLibraryEnabled {
            let previousIds = Set(LocalMediaLibrarySync.shared.cachedSongs.map(\.videoId))
            let songs = await LocalMediaLibrarySync.shared.refreshIfAuthorized(store: library.store, force: force)
            let currentIds = Set(songs.map(\.videoId))
            let newlyAdded = currentIds.subtracting(previousIds).count
            added += newlyAdded
            if added > 0 || currentIds != previousIds {
                model.localMusicSyncRevision &+= 1
            }
        } else if added > 0 {
            model.localMusicSyncRevision &+= 1
        }
        return folderUnreadable ? -1 : added
    }

    func linkLocalFolder(at folderURL: URL) async -> Int {
        let syncer = LocalFolderSync(library: library)
        do {
            let bookmark = try syncer.createBookmark(for: folderURL)
            let name = folderURL.lastPathComponent.isEmpty ? L10n.localMusicFolder : folderURL.lastPathComponent
            let outcome = await syncer.sync(bookmarkData: bookmark, replacingFolder: true)
            guard !outcome.bookmarkUnreadable else { return -1 }
            settings.setLinkedLocalFolder(bookmark: outcome.refreshedBookmark ?? bookmark, name: name)
            model.localMusicSyncRevision &+= 1
            return outcome.importedCount
        } catch {
            DebugLog.e("Downloads", "could not link local music folder \(folderURL.lastPathComponent)", error: error)
            return -1
        }
    }

    func unlinkLocalFolder() {
        LocalFolderSync(library: library).clearIndex()
        settings.setLinkedLocalFolder(bookmark: nil, name: "")
        model.localMusicSyncRevision &+= 1
    }

    func setMediaLibrarySync(enabled: Bool) async -> MediaLibraryPermission {
        guard enabled else {
            settings.localMusicMediaLibraryEnabled = false
            LocalMediaLibrarySync.shared.clearCache()
            model.localMusicSyncRevision &+= 1
            return LocalMediaLibrarySync.shared.permission
        }
        let status = await LocalMediaLibrarySync.shared.requestPermission()
        if status == .authorized {
            settings.localMusicMediaLibraryEnabled = true
            _ = await LocalMediaLibrarySync.shared.refreshIfAuthorized(store: library.store, force: true)
            model.localMusicSyncRevision &+= 1
        } else {
            settings.localMusicMediaLibraryEnabled = false
            LocalMediaLibrarySync.shared.clearCache()
            model.localMusicSyncRevision &+= 1
        }
        return status
    }

    func cancelDownload(_ videoId: String) { model.downloads.cancel(videoId) }
    func retryDownload(_ videoId: String) { model.downloads.retry(videoId) }
    func retryAllFailedDownloads() { model.downloads.retryAllFailed() }
    func clearDownloadSession() { model.downloads.clearSession() }
    var isWaitingForWiFi: Bool { model.downloads.isWaitingForWiFi }

}

/// One ``DownloadsService`` per running app, plus what the Downloads screens share across pages.
@MainActor
@Observable
final class DownloadsContext {
    @ObservationIgnored let service: DownloadsService
    /// Shows a one-line confirmation above the mini player (Android's queue-notice toast).
    @ObservationIgnored var notify: (String, String?) -> Void = { _, _ in }

    /// Coalesces concurrent Local Music folder/media sync scans.
    @ObservationIgnored private var localSyncTask: Task<Int, Never>?
    @ObservationIgnored private var lastLocalAutoSyncAt: Date?

    /// Runs a Local Music auto-sync scan (linked folder + enabled Media Library), coalescing overlapping calls.
    func syncLocalMusic(force: Bool, notifyWhenEmpty: Bool = false) async {
        if let running = localSyncTask {
            _ = await running.value
            return
        }
        if !force, let lastLocalAutoSyncAt, Date().timeIntervalSince(lastLocalAutoSyncAt) < 30 {
            return
        }
        let task = Task { @MainActor [weak self] () -> Int in
            guard let self else { return 0 }
            return await self.service.syncLocalMusic(force: force)
        }
        localSyncTask = task
        let added = await task.value
        localSyncTask = nil
        lastLocalAutoSyncAt = Date()
        if added < 0 {
            if notifyWhenEmpty {
                notify(DownloadsText.linkedFolderUnreadable(L10n.localMusicFolder), AppSymbol.error)
            }
        } else if added > 0 {
            notify(DownloadsText.localSyncAdded(added), "arrow.triangle.2.circlepath")
        } else if notifyWhenEmpty {
            notify(DownloadsText.localSyncUpToDate, "checkmark.circle")
        }
    }

    func linkLocalFolder(at folderURL: URL) async {
        let added = await service.linkLocalFolder(at: folderURL)
        lastLocalAutoSyncAt = Date()
        if added < 0 {
            notify(DownloadsText.linkedFolderUnreadable(folderURL.lastPathComponent), AppSymbol.error)
        } else if added > 0 {
            notify(DownloadsText.localSyncAdded(added), "folder.badge.plus")
        } else {
            notify(DownloadsText.localSyncUpToDate, "checkmark.circle")
        }
    }

    func unlinkLocalFolder() {
        service.unlinkLocalFolder()
    }

    func setMediaLibrarySync(enabled: Bool) async -> MediaLibraryPermission {
        let status = await service.setMediaLibrarySync(enabled: enabled)
        lastLocalAutoSyncAt = Date()
        if enabled, status == .authorized {
            let count = LocalMediaLibrarySync.shared.cachedSongs.count
            if count > 0 {
                notify(DownloadsText.localSyncAdded(count), "music.note.list")
            } else {
                notify(DownloadsText.localSyncUpToDate, "checkmark.circle")
            }
        }
        return status
    }

    init(service: DownloadsService) {
        self.service = service
    }

    /// One context per model. The model is held weakly beside its context and checked on the way
    /// out: an identifier is only an address, and a model made where a released one lived (tests
    /// build many) must not inherit a context whose service points at the dead one.
    private struct Entry {
        weak var model: AppModel?
        let context: DownloadsContext
    }

    @ObservationIgnored private static var contexts: [ObjectIdentifier: Entry] = [:]

    static func shared(for model: AppModel) -> DownloadsContext {
        let key = ObjectIdentifier(model)
        if let entry = contexts[key], entry.model === model { return entry.context }
        var service: DownloadsService = LiveDownloadsService(model: model)
        #if DEBUG
        if let demo = DownloadsDemoService.requested() { service = demo }
        #endif
        let context = DownloadsContext(service: service)
        context.notify = { [weak model] message, symbol in model?.player.notice = QueueNotice(message: message, symbol: symbol) }
        contexts[key] = Entry(model: model, context: context)
        return context
    }

    /// Puts `context` in place for `model` (tests and the screenshot fixtures).
    static func install(_ context: DownloadsContext, for model: AppModel) {
        contexts[ObjectIdentifier(model)] = Entry(model: model, context: context)
    }

}
