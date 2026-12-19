import AudioCache
import BitChordCore
import InnerTube
import Integrations
import XCTest
@testable import BitChord

// The app's own wiring between the player, the settings and the services behind them. Each test
// drives the real call a screen makes and reads what arrives on the other side: a request on the
// wire, or a source the player can read. (PORTING.md "Likes and dislikes" and "Scrobbling".)

/// An app container that never restores a queue, integrates with the system or reaches the network
/// by itself: `innerTube` and `settings` are what a test answers for.
@MainActor
func makeAppModel(_ test: XCTestCase, settings: AppSettings? = nil, innerTube: InnerTubeClient? = nil) -> AppModel {
    var launch = AppLaunchOptions()
    launch.restoresQueue = false
    launch.integratesWithSystem = false
    launch.isUITest = true
    let model = AppModel(
        settings: settings ?? makeTestSettings(),
        likeState: LikeState(),
        searchHistory: SearchHistory(defaults: UserDefaults(suiteName: "bitchord.wiring.\(UUID().uuidString)")!),
        network: NetworkMonitor(),
        innerTube: innerTube ?? InnerTubeClient(session: makeAccountOfflineSession()),
        audioCache: nil,
        launch: launch
    )
    let engine = model.engine
    test.addTeardownBlock { @MainActor in engine.shutdown() }
    return model
}

/// "Likes and dislikes": signed out, the heart stays on device and no rating is sent.
@MainActor
final class RatingsReachTheAccountTests: XCTestCase {
    private let likeAnswer = #"{"responseContext":{},"actions":[{"addToToastAction":{"item":{"notificationTextRenderer":{"successResponseText":{"runs":[{"text":"Saved to liked music"}]}}}}}]}"#

    func testLikingAndDislikingASongSendsNoRatingWhileSignedOut() async throws {
        let http = HTTPRecordingStub { _ in
            StubbedHTTPResponse(headers: ["Content-Type": "text/html"], body: Data("<html></html>".utf8))
        }
        let client = InnerTubeClient(session: http.session, retryBaseDelay: .milliseconds(1))
        let app = makeAppModel(self, innerTube: client)
        let song = Song(videoId: "rateMe00001", title: "Rated", artist: "Artist")
        app.player.toggleLike(song)
        app.player.toggleDislike(song)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(http.requests(toPath: "/youtubei/v1/like/like").isEmpty)
        XCTAssertTrue(http.requests(toPath: "/youtubei/v1/like/dislike").isEmpty)
    }
}
