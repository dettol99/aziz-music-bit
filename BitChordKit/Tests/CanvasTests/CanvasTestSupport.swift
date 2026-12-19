import BitChordTestSupport
import Foundation
import XCTest
@testable import Canvas

/// A recorded response from `Fixtures/`.
enum CanvasFixture {
    static func data(_ name: String) throws -> Data {
        try FixtureLoader(bundle: .module).data(name)
    }

    static func text(_ name: String) throws -> String {
        try FixtureLoader(bundle: .module).string(name)
    }
}

/// Live tests talk to the real services and only run with `BITCHORD_LIVE_TESTS=1`.
func requireLiveCanvasTests() throws {
    guard ProcessInfo.processInfo.environment["BITCHORD_LIVE_TESTS"] == "1" else {
        throw XCTSkip("Set BITCHORD_LIVE_TESTS=1 to run tests against the real canvas services")
    }
}

/// A stubbed `URLSession` answering every request through one responder.
func canvasStubSession(_ stub: URLProtocolStub) -> URLSession {
    stub.makeSession()
}

/// Registers a canned body for every request to `host`/`path`.
func canvasRoute(_ stub: URLProtocolStub, host: String, path: String, fixture name: String) throws {
    let body = try CanvasFixture.text(name)
    stub.register(host: host, path: path, response: .text(body))
}
