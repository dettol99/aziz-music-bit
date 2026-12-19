import BitChordCore
import Foundation
import InnerTube
import Lyrics
import Playback
import PlaybackQueue
import Sources
import StreamResolution

// The small protocols each module declares for what it needs from another (README "Module
// boundaries"), implemented here where both sides are visible.

/// StreamResolution's view of the signed-in session, read from InnerTube on every resolve so a
/// profile switch applies to the next stream (InnerTube report, "Wiring the app has to write").
struct InnerTubeStreamAuth: StreamAuthProvider {
    let client: InnerTubeClient

    func streamAuthSession() async -> StreamAuthSession? {
        let identity = await client.requestIdentity()
        guard let cookie = identity.cookie else { return nil }
        return StreamAuthSession(
            cookie: cookie,
            authUser: identity.authUser,
            pageId: identity.pageId,
            dataSyncId: identity.onBehalfOfUser,
            // Only a visitor id minted for this session: an anonymous one would sign requests as
            // somebody else.
            visitorData: identity.visitorDataIsSessionBound ? identity.visitorData : nil,
            webRemixClientVersion: identity.liveClientVersion
        )
    }
}

/// YouTube's own streams as Core's ``StreamResolving``: what Sources injects as its YouTube leg
/// and what the refresh of an expired YouTube URL goes back to. Never the SourceResolver itself,
/// which would recurse (Sources report).
struct YouTubeStreamResolving: StreamResolving {
    let resolver: StreamResolver

    /// Only a confirmed restriction should stop the engine's automatic retry loop.
    private struct RestrictedAudio: PermanentPlaybackError, AudioSourceUnavailable {
        let verdict: String
        var errorDescription: String? { verdict }
    }

    func resolveStream(for song: Song, request: StreamRequest) async throws -> ResolvedStream {
        switch request.purpose {
        case .download:
            do {
                let stream = try await resolver.resolveForDownload(
                    song.videoId, maxKbps: request.maxKbps ?? Int.max, codec: request.youtubeDownloadCodec ?? .aac
                )
                return Self.resolved(stream)
            } catch StreamResolutionError.permanentlyUnplayable(let reason) {
                TrackLog.w("Downloads", reason, about: song.videoId)
                throw RestrictedAudio(verdict: reason)
            } catch StreamResolutionError.downloadUnavailable(let message) {
                TrackLog.w("Downloads", message, about: song.videoId)
                throw AudioSourcesExhausted(L10n.tr("track_audio_unavailable"))
            }
        case .playback:
            // The playback ceiling is read by the resolver itself through its configuration
            // (`playbackCeilingKbps`), which follows the same per-network setting.
            do {
                return Self.resolved(try await resolver.resolve(song.videoId))
            } catch StreamResolutionError.permanentlyUnplayable(let reason) {
                // Guest-only since sign-in was removed: a verdict can be bound to the
                // burned visitor session, not the track. One fresh-session retry,
                // single-flight through the gate below.
                TrackLog.w("Player", "verdict (\(reason)); retrying with a fresh session", about: song.videoId)
                return try await freshRetry(song)
            } catch StreamResolutionError.noPlayableStream(let detail) {
                TrackLog.w("Player", "first walk exhausted (\(detail)); retrying with a fresh session", about: song.videoId)
                return try await freshRetry(song)
            }
        }
    }

    /// One fresh-session retry. The reset is single-flight and rate-limited through
    /// ``FreshSessionRetryGate``: build10/11 let every waiter call `onSessionChanged()`
    /// itself, and that call fails every in-flight walk — including another waiter's
    /// retry — so concurrent resolves (play + preload/read-ahead) killed each other
    /// and surfaced as Audio unavailable.
    private func freshRetry(_ song: Song) async throws -> ResolvedStream {
        await FreshSessionRetryGate.shared.resetOnce(resolver)
        do {
            return Self.resolved(try await resolver.resolve(song.videoId))
        } catch StreamResolutionError.permanentlyUnplayable(let reason) {
            throw RestrictedAudio(verdict: reason)
        } catch StreamResolutionError.noPlayableStream(let detail) {
            TrackLog.w("Player", detail, about: song.videoId)
            throw AudioSourcesExhausted(L10n.tr("track_audio_unavailable"))
        }
    }

    static func resolved(_ stream: ResolvedYouTubeStream) -> ResolvedStream {
        ResolvedStream(
            url: stream.url,
            origin: .youtube,
            mimeType: stream.mimeType,
            format: StreamFormat(codec: codec(of: stream.mimeType), kbps: stream.kbps),
            headers: stream.mediaHeaders,
            loudnessDb: stream.loudnessDb,
            contentLength: stream.contentLength,
            expiresAt: stream.expiresAt,
            durationSeconds: stream.approxDurationMs.map { Int($0 / 1_000) }
        )
    }

    /// `audio/mp4; codecs="mp4a.40.2"` → "aac"; `audio/webm; codecs="opus"` → "opus".
    static func codec(of mimeType: String) -> String? {
        let lower = mimeType.lowercased()
        if lower.contains("mp4a") { return "aac" }
        if lower.contains("opus") { return "opus" }
        if lower.contains("mp4") { return "aac" }
        return nil
    }
}

/// InnerTube's songs search, for Sources' YouTube source and for matching device files to a
/// YouTube seed.
struct InnerTubeSongSearch: YouTubeSongSearching {
    let repository: YTMusicRepository

    func searchSongs(_ query: String) async throws -> [Song] {
        try await repository.search(query: query, filter: .songs).compactMap(\.song)
    }
}

/// AutoPlay and "Start radio" from YouTube Music's `RDAMVM` watch queue.
struct InnerTubeRadioSource: AutoplayRadioSource {
    let repository: YTMusicRepository

    /// A source-backed row (`src:<config>::<track>`) has no YouTube id, so it is matched on YouTube
    /// first, as Android's `youtubeSeedFor` did; a file on this device has no station at all.
    func youtubeSeed(for song: Song) async -> String? {
        if song.localUri != nil || song.videoId.hasPrefix("file:") || song.videoId.hasPrefix("ipod-library:")
            || song.videoId.hasPrefix(LocalBrowseID.playlistPrefix) || song.videoId.hasPrefix("local:") {
            return nil
        }
        guard SourceRegistry.parseTrackKey(song.videoId) != nil else { return song.videoId }
        let query = "\(song.title) \(song.primaryArtist)"
        let candidates = (try? await repository.search(query: query, filter: .songs).compactMap(\.song)) ?? []
        let target = TrackMatcher.targetOf(song)
        return (TrackMatcher.best(candidates, target) ?? candidates.first)?.videoId
    }

    func radio(seedVideoId: String) async throws -> [Song] {
        try await repository.radio(videoId: seedVideoId)
    }
}

/// The two YouTube lyric sources reach InnerTube through the signed-in client, so lyrics that need
/// the account (and the account's region) come back the same as on YouTube Music.
struct InnerTubeLyricsClient: LyricsInnerTubeClient {
    let client: InnerTubeClient

    func next(videoId: String) async throws -> Data {
        try await client.next(videoId: videoId).serialized()
    }

    func browse(browseId: String, params: String?) async throws -> Data {
        try await client.browse(browseId, params: params).serialized()
    }

    func browseMobile(browseId: String, params: String?) async throws -> Data {
        try await client.browseMobile(browseId, params: params).serialized()
    }

    func transcript(videoId: String) async throws -> Data {
        try await client.transcript(videoId: videoId).serialized()
    }
}
/// Serialises guest-session resets: at most one `onSessionChanged()` in flight, and
/// at most one per minute, however many tracks fail at once. Waiters share the reset
/// and then resolve under the fresh visitor id instead of resetting again.
actor FreshSessionRetryGate {
    static let shared = FreshSessionRetryGate()
    private var inFlight: Task<Void, Never>?
    private var lastReset: Date?

    func resetOnce(_ resolver: StreamResolver) async {
        if let inFlight { await inFlight.value; return }
        if let lastReset, Date().timeIntervalSince(lastReset) < 60 { return }
        let task = Task { await resolver.onSessionChanged() }
        inFlight = task
        await task.value
        lastReset = Date()
        inFlight = nil
    }
}
