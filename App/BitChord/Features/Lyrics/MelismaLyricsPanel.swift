import Lyrics
import SwiftUI

/// MelismaKit (AGPL-3.0, vendored under Features/Lyrics/MelismaKit) rendering
/// the panel's synced lines: word-by-word white sweep, held-word swell,
/// depth blur and per-line springs come from the library instead of our own
/// Canvas layer. The host only converts its lines to TTML and feeds the
/// media clock; engine, playback, settings and widget are untouched.
struct MelismaLyricsPanel: View {
    let lines: [LyricLine]
    let trackKey: String
    let clock: LyricFrameClock
    let isPlaying: Bool
    let onSeek: (Int) -> Void

    @Environment(\.lyricsPanelChrome) private var chrome
    @State private var host = MelismaHost()

    var body: some View {
        MelismaKitViewRepresentable(view: host.view)
            .accessibilityIdentifier("lyrics.panel.melisma")
            .onChange(of: isPlaying, initial: true) { _, playing in
                host.isPlaying = playing
                host.sync(positionMs: clock.positionMs, playing: playing && host.chromeActive && clock.isPlaying)
            }
            .onChange(of: chrome.active, initial: true) { _, active in
                host.chromeActive = active
                host.sync(positionMs: clock.positionMs, playing: host.isPlaying && active && clock.isPlaying)
            }
            .task(id: trackKey + "|" + String(lines.count) + "|" + String(lines.first?.timeMs ?? 0)) {
                host.isPlaying = isPlaying
                host.chromeActive = chrome.active
                host.install(
                    lines: lines,
                    positionMs: clock.positionMs,
                    playing: host.isPlaying && host.chromeActive && clock.isPlaying
                )
                host.onSeek = onSeek
                // Event-rate sampling is the library's clock contract; 10 Hz
                // keeps prediction honest without a per-frame SwiftUI render.
                // Read live flags from `host` and `clock` (reference types) rather than
                // capturing struct `isPlaying` by value on task creation.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled else { break }
                    let livePlaying = host.isPlaying && host.chromeActive && clock.isPlaying
                    host.sync(positionMs: clock.positionMs, playing: livePlaying)
                }
            }
    }
}

@MainActor
private final class MelismaHost {
    let view = LyricsView(frame: .zero)
    var onSeek: ((Int) -> Void)?
    var isPlaying = false
    var chromeActive = true

    init() {
        var config = LyricsConfiguration()
        // Octave's iPad column: ~40pt bold, focus slightly above centre.
        config.fontSize = 46.5
        config.fontWeight = 0.6
        config.alignPosition = 0.43
        config.springDuration = 0.63
        config.springBounce = 0.15
        config.wordFadeWidth = 0.5
        // Octave's active line carries a wide, soft dark halo, not a
        // white glow: black shadow from the glyphs themselves.
        config.palette.emphasisGlow = .black
        config.glowRadiusScale = 1.55
        // Octave's inactive rows melt softer than AMLL's default blur
        // (measured gradient energy far below ours in build89).
        config.motion.blurRadius = 1.6
        config.motion.maximumBlurRadius = 7.5
        config.motion.blurTransition = 0.6
        config.showTranslation = false
        config.showRomanization = false
        config.showRuby = false
        view.configuration = config
        view.onSeek = { [weak self] seconds in
            self?.onSeek?(Int((seconds * 1_000).rounded()))
        }
    }

    func install(lines: [LyricLine], positionMs: Int, playing: Bool) {
        let ttml = MelismaTTML.document(from: lines)
        try? view.load(ttml: Data(ttml.utf8),
                       time: Double(positionMs) / 1_000, playing: playing)
    }

    func sync(positionMs: Int, playing: Bool) {
        view.synchronize(time: Double(positionMs) / 1_000, playing: playing)
    }
}

/// Host lines -> TTML the library decodes. Word timings become spans;
/// line-only lines get one span over their sung stretch; gaps stay gaps.
enum MelismaTTML {
    static func document(from lines: [LyricLine]) -> String {
        var body = ""
        for (index, line) in lines.enumerated() {
            let start = max(line.timeMs, 0)
            let nextStart = index + 1 < lines.count ? lines[index + 1].timeMs : start + 4_000
            let end = max(line.sungUntilMs ?? line.words.last?.endMs ?? nextStart, start + 1)
            if line.text.trimmingCharacters(in: .whitespaces).isEmpty {
                body += "<p begin=\"\(seconds(start))\" end=\"\(seconds(end))\"></p>"
                continue
            }
            var spans = ""
            if line.words.isEmpty {
                spans = "<span begin=\"\(seconds(start))\" end=\"\(seconds(end))\">\(escape(line.text))</span>"
            } else {
                for word in line.words where !word.text.isEmpty {
                    spans += "<span begin=\"\(seconds(word.startMs))\" end=\"\(seconds(max(word.endMs, word.startMs + 1)))\">\(escape(word.text)) </span>"
                }
            }
            body += "<p begin=\"\(seconds(start))\" end=\"\(seconds(end))\">\(spans)</p>"
            if let background = line.background, !background.text.isEmpty {
                let bStart = max(background.timeMs, 0)
                let bEnd = max(background.sungUntilMs ?? background.words.last?.endMs ?? end, bStart + 1)
                var bSpans = ""
                if background.words.isEmpty {
                    bSpans = "<span begin=\"\(seconds(bStart))\" end=\"\(seconds(bEnd))\">\(escape(background.text))</span>"
                } else {
                    for word in background.words where !word.text.isEmpty {
                        bSpans += "<span begin=\"\(seconds(word.startMs))\" end=\"\(seconds(max(word.endMs, word.startMs + 1)))\">\(escape(word.text)) </span>"
                    }
                }
                body += "<p begin=\"\(seconds(bStart))\" end=\"\(seconds(bEnd))\" ttm:role=\"x-bg\">\(bSpans)</p>"
            }
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xml:lang="und">
        <head><metadata><ttm:title>AzizMusic</ttm:title></metadata></head>
        <body>\(body)</body></tt>
        """
    }

    private static func seconds(_ ms: Int) -> String {
        String(format: "%.3fs", Double(ms) / 1_000)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
