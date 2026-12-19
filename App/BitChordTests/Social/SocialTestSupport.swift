import BitChordCore
import InnerTube
import Replay
import SwiftUI
import XCTest
@testable import BitChord

// Fakes and hosts for the Social tests: fixed Replay data, and a window to lay a screen out in.

struct FixedReplaySource: ReplayDataSource {
    var summaries: [ReplayPeriod: ReplaySummary]
    var since: String? = "01/26"

    func summary(for period: ReplayPeriod) async -> ReplaySummary {
        summaries[period] ?? ReplaySummary(period: period, label: "")
    }

    func memberSince() async -> String? { since }
}

/// An app container that never touches the network, for the screens' environment.
@MainActor
func makeSocialApp() -> AppModel {
    var launch = AppLaunchOptions()
    launch.restoresQueue = false
    launch.integratesWithSystem = false
    launch.isUITest = true
    let suite = "bitchord.social.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let settings = AppSettings(defaults: defaults, credentials: InMemoryCredentialStore())
    return AppModel(settings: settings, likeState: LikeState(),
                    searchHistory: SearchHistory(defaults: UserDefaults(suiteName: suite + ".h")!),
                    network: NetworkMonitor(), innerTube: InnerTubeClient(), audioCache: nil, launch: launch)
}

extension View {
    @MainActor
    func socialEnvironment(_ app: AppModel) -> some View {
        environment(app)
            .environment(app.player)
            .environment(app.router)
            .environment(app.settings)
            .environment(app.likeState)
            .environment(app.searchHistory)
    }
}

/// Hosts `view` in a window, forces layout, and lets SwiftUI settle.
@MainActor
@discardableResult
func hostSocial<V: View>(_ view: V, size: CGSize = CGSize(width: 393, height: 852), settle: TimeInterval = 0.4) -> UIHostingController<V> {
    let host = UIHostingController(rootView: view)
    let window = UIWindow(frame: CGRect(origin: .zero, size: size))
    window.rootViewController = host
    window.makeKeyAndVisible()
    host.view.frame = window.bounds
    host.view.layoutIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(settle))
    host.view.layoutIfNeeded()
    return host
}

@MainActor
func assertSocialRendered<V: View>(_ host: UIHostingController<V>, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertNotNil(host.view.window, file: file, line: line)
    XCTAssertGreaterThan(host.view.bounds.height, 0, file: file, line: line)
    let drew = !(host.view.layer.sublayers ?? []).isEmpty || !host.view.subviews.isEmpty
    XCTAssertTrue(drew, "nothing was drawn", file: file, line: line)
}

/// Writes what `host` drew to `$UI_SNAPSHOT_DIR/<name>.png` when that is set, so a UI change
/// can be looked at as images after a test run.
/// Locally, pass `TEST_RUNNER_UI_SNAPSHOT_DIR=…` to xcodebuild. Does nothing when unset.
@MainActor
func uiSnapshot<V: View>(_ host: UIHostingController<V>, _ name: String) {
    guard let dir = ProcessInfo.processInfo.environment["UI_SNAPSHOT_DIR"], !dir.isEmpty else { return }
    let renderer = UIGraphicsImageRenderer(bounds: host.view.bounds)
    let image = renderer.image { _ in host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true) }
    try? image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
}
