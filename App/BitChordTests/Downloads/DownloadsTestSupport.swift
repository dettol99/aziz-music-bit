import BitChordCore
import Downloads
import Foundation
import InnerTube
import SwiftUI
import XCTest
@testable import BitChord

// A stand-in for the Downloads screens' outside world, over a real DownloadLibrary on a throwaway
// store (so deletes really delete and free real bytes), and the helpers that host a Downloads screen
// in the unit-test host.

@MainActor
final class FakeDownloadsService: DownloadsService {
    let library: DownloadLibrary
    let session = DownloadSession()
    private(set) var cancelled: [String] = []
    private(set) var retried: [String] = []
    /// Every folder read, so a render test can tell the page loaded itself.
    private(set) var folderReads: [LocalFolder] = []

    init(library: DownloadLibrary) {
        self.library = library
    }

    var libraryVersion: Int {
        var hasher = Hasher()
        hasher.combine(library.saved)
        hasher.combine(library.records.count)
        return hasher.finalize()
    }

    func songs(in folder: LocalFolder) -> [Song] {
        folderReads.append(folder)
        return folder == .downloads ? library.songs(includeImported: false) : library.importedSongs()
    }
    func collections(among songs: [Song]) -> [DownloadedCollection] { library.collectionsAmong(songs) }
    func isDownloaded(_ videoId: String) -> Bool { library.isDownloaded(videoId) }
    func delete(_ videoIds: [String]) -> DownloadDeletion { library.delete(videoIds) }
    func importFiles(at urls: [URL]) async -> LocalImportResult {
        await LocalMusicImporter(library: library).importItems(at: urls)
    }
    func cancelDownload(_ videoId: String) {
        cancelled.append(videoId)
        session.forget(videoId)
    }
    func retryDownload(_ videoId: String) {
        retried.append(videoId)
        if let item = session.item(videoId) { session.queued(item.song, from: item.from) }
    }
    var isWaitingForWiFi = false

}

/// A library on a fresh store under the temporary directory.
@MainActor
func makeTestDownloadLibrary(_ test: XCTestCase) -> DownloadLibrary {
    let root = makeTemporaryDirectory(test).appending(path: "Downloads", directoryHint: .isDirectory)
    let store = DownloadStore(root: root)
    try? store.prepare()
    return DownloadLibrary(store: store)
}

/// Real, distinct audio files imported into `library` (a Files import — the Local Music path), so
/// rows have files with bytes behind them.
@MainActor
func importTones(_ count: Int, into library: DownloadLibrary, test: XCTestCase) async throws -> [Song] {
    let directory = makeTemporaryDirectory(test)
    var urls: [URL] = []
    for index in 0..<count {
        // Different lengths, so the importer's content-hash dedupe keeps every one.
        urls.append(try TestAudio.tone(seconds: 1 + Double(index) * 0.5, format: .m4a, in: directory, name: "Tone \(index + 1)"))
    }
    let result = await LocalMusicImporter(library: library).importItems(at: urls)
    XCTAssertEqual(result.imported.count, count, "skipped: \(result.skipped)")
    return result.imported
}

/// An app to host Downloads screens in, with `service` installed as its Downloads context.
@MainActor
func makeDownloadsTestModel(_ test: XCTestCase, service: FakeDownloadsService) -> (AppModel, DownloadsContext) {
    let suite = "bitchord.downloads.tests.\(UUID().uuidString)"
    var launch = AppLaunchOptions()
    launch.restoresQueue = false
    launch.integratesWithSystem = false
    let model = AppModel(
        settings: makeTestSettings(),
        likeState: LikeState(),
        searchHistory: SearchHistory(defaults: UserDefaults(suiteName: suite)!),
        network: NetworkMonitor(),
        innerTube: InnerTubeClient(),
        audioCache: nil,
        launch: launch
    )
    let context = DownloadsContext(service: service)
    context.notify = { [weak model] message, symbol in model?.player.notice = QueueNotice(message: message, symbol: symbol) }
    DownloadsContext.install(context, for: model)
    let engine = model.engine
    test.addTeardownBlock { @MainActor in engine.shutdown() }
    return (model, context)
}

/// Fixture rows.
enum DownloadsFixtures {
    static func song(_ id: String, _ title: String, artist: String = "Daft Punk", album: String? = nil,
                     added: Int64? = nil) -> Song {
        Song(videoId: id, title: title, artist: artist, durationText: "3:30", albumName: album,
             localUri: "file:///tmp/\(id).m4a", localDateAddedSeconds: added, localDateModifiedSeconds: added)
    }
}

/// Hosting asserts that the page drew at phone size. (SwiftUI builds no accessibility tree in the
/// unit-test host without an assistive client, so rendered text can't be read back here; what a page
/// shows is checked through its state and the service calls its tasks made.)
@MainActor
func assertDrew(_ controller: UIViewController, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(controller.view.bounds.width, 393, file: file, line: line)
    XCTAssertGreaterThan(controller.view.bounds.height, 0, file: file, line: line)
    XCTAssertNotNil(controller.view.window, file: file, line: line)
}
