import Lyrics
import SwiftUI
import UIKit

// MARK: - Lyric drawing layer (built from scratch, 2026-12-20)
//
// One Canvas per lyric line. The layout is measured once per width and never
// moves: words are placed on fixed rows, and everything the singing does —
// the white pass travelling through a word, the word swelling as it is held,
// the soft dark halo behind lit letters — is a paint-time transform around
// those fixed positions. Nothing reflows, nothing is clipped by a row band,
// so no hard edge can appear around a letter.
//
// Timing model: every word owns [startMs, endMs] from the provider. The fill
// fraction inside a word is the singer's own progress through that word, so a
// held note fills slowly and a rattled-off word snaps — the pass moves at the
// singer's speed because it *is* the singer's clock. The swell envelope is
// tied to the same fraction and grows with the word's duration: short words
// barely breathe, held words rise and settle.

/// What the line view needs to draw one voice. (Interface kept for the panel
/// and the strip; the drawing underneath is new.)
struct LyricVoiceStyle: Equatable {
    var typeface: LyricTypeface
    var alignEnd = false
    /// Room inside the view for the halo to spread into.
    var room: CGFloat = 0
    /// Word-synced lines sweep; others light whole.
    var sweeps = true
    /// Words lift and swell (off with Reduce Motion).
    var rises = true
    /// The sweep's edge is feathered (only on the line being sung).
    var feather = false
    /// At most this many rows, ending in "…" (0: wrap freely).
    var maxLines = 0
    /// Takes only the width the words need.
    var hugs = false
}

// MARK: - Layout

/// A word placed on a fixed row. Positions are in view coordinates, room included.
private struct PlacedWord {
    let text: String
    let origin: CGPoint          // top-left of the word's box
    let size: CGSize
    let startMs: Int
    let endMs: Int
    var center: CGPoint { CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2) }
}

private struct LineLayout {
    let words: [PlacedWord]
    let height: CGFloat
    let inkedWidth: CGFloat
    let rightToLeft: Bool
}

private enum LyricLayoutEngine {
    static func layout(line: LyricLine, style: LyricVoiceStyle, width: CGFloat) -> LineLayout {
        let font = style.typeface.font
        let room = style.room
        let inner = max(width - room * 2, 1)
        let rtl = line.text.unicodeScalars.contains {
            (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFDFF).contains($0.value)
        }
        let tokens = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !tokens.isEmpty else {
            return LineLayout(words: [], height: style.typeface.lineHeight + room * 2,
                              inkedWidth: 0, rightToLeft: rtl)
        }
        // Word timings: the provider's when they line up with the tokens,
        // otherwise the line's span shared out by word length.
        let timings: [(Int, Int)]
        if line.words.count == tokens.count {
            timings = line.words.map { ($0.startMs, max($0.endMs, $0.startMs + 1)) }
        } else if !line.words.isEmpty {
            // Syllable-split timings: walk tokens across the timed words by text.
            var result: [(Int, Int)] = []
            var cursor = 0
            for token in tokens {
                var start = line.words[min(cursor, line.words.count - 1)].startMs
                var end = start
                var gathered = ""
                while cursor < line.words.count {
                    let w = line.words[cursor]
                    if gathered.isEmpty { start = w.startMs }
                    gathered += w.text
                    end = w.endMs
                    cursor += 1
                    if gathered.count >= token.count { break }
                }
                result.append((start, max(end, start + 1)))
            }
            timings = result
        } else {
            let span = max(line.endMs - line.timeMs, tokens.count * 280)
            let totalChars = max(tokens.reduce(0) { $0 + $1.count + 1 }, 1)
            var at = line.timeMs
            timings = tokens.map { token in
                let dur = span * (token.count + 1) / totalChars
                defer { at += dur }
                return (at, at + max(dur, 1))
            }
        }

        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        let widths = tokens.map { ($0 as NSString).size(withAttributes: [.font: font]).width }

        // Wrap into rows by whole words.
        var rows: [[Int]] = [[]]
        var rowWidth: CGFloat = 0
        for (i, w) in widths.enumerated() {
            let extra = rows[rows.count - 1].isEmpty ? w : w + spaceWidth
            if !rows[rows.count - 1].isEmpty, rowWidth + extra > inner,
               style.maxLines == 0 || rows.count < style.maxLines {
                rows.append([i])
                rowWidth = w
            } else {
                rows[rows.count - 1].append(i)
                rowWidth += extra
            }
        }
        var truncated = false
        if style.maxLines > 0, rows.count > style.maxLines {
            rows = Array(rows.prefix(style.maxLines))
            truncated = true
        }

        var placed: [PlacedWord] = []
        var inked: CGFloat = 0
        for (rowIndex, row) in rows.enumerated() {
            let rowInk = row.reduce(0) { $0 + widths[$1] } + spaceWidth * CGFloat(max(row.count - 1, 0))
            inked = max(inked, rowInk)
            // Start x: leading edge normally, trailing for the answering voice.
            var x: CGFloat
            if rtl {
                x = room + (style.alignEnd ? rowInk : inner)
            } else {
                x = room + (style.alignEnd ? inner - rowInk : 0)
            }
            let y = room + CGFloat(rowIndex) * style.typeface.lineHeight
            for (pos, i) in row.enumerated() {
                var text = tokens[i]
                if truncated, rowIndex == rows.count - 1, pos == row.count - 1 { text += "…" }
                let w = widths[i]
                let originX = rtl ? x - w : x
                placed.append(PlacedWord(
                    text: text,
                    origin: CGPoint(x: originX, y: y),
                    size: CGSize(width: w, height: style.typeface.lineHeight),
                    startMs: timings[i].0, endMs: timings[i].1
                ))
                x += rtl ? -(w + spaceWidth) : (w + spaceWidth)
            }
        }
        return LineLayout(
            words: placed,
            height: CGFloat(rows.count) * style.typeface.lineHeight + room * 2,
            inkedWidth: inked + room * 2,
            rightToLeft: rtl
        )
    }
}

// MARK: - Voice view

struct LyricVoice: View {
    let line: LyricLine
    let style: LyricVoiceStyle
    /// Brightness of the unsung tail (1 once the line is fully sung).
    let dimAlpha: Double
    /// Strength of the halo on the sung line (0 elsewhere).
    let glowAlpha: CGFloat
    let clock: LyricFrameClock?
    var particleTrigger = 0
    var reduceMotion = false

    var body: some View {
        LyricCanvasLayout(line: line, style: style) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isLive)) { _ in
                Canvas { context, size in
                    let layout = LyricLayoutEngine.layout(line: line, style: style, width: size.width)
                    draw(layout: layout, in: &context, positionMs: clock?.positionMs ?? line.timeMs)
                }
            }
        }
    }

    private var isLive: Bool {
        guard style.sweeps, let clock else { return false }
        let pos = clock.positionMs
        return pos >= line.timeMs - 500 && pos <= line.endMs + 700
    }

    // MARK: Painting

    private func draw(layout: LineLayout, in context: inout GraphicsContext, positionMs: Int) {
        let font = Font(style.typeface.font as CTFont)
        for word in layout.words {
            let fill = fillFraction(word: word, positionMs: positionMs)
            let swell = style.rises && !reduceMotion ? swellAmount(word: word, fill: fill) : 0
            var ctx = context
            if swell > 0.0005 {
                let scale = 1 + swell
                let lift = swell * style.typeface.size * 0.22
                ctx.translateBy(x: word.center.x, y: word.center.y - lift)
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -word.center.x, y: -word.center.y)
            }
            // Unsung tail: the whole word at tail brightness.
            ctx.draw(
                Text(word.text).font(font).foregroundColor(.white.opacity(dimAlpha)),
                at: word.center, anchor: .center
            )
            guard fill > 0 else { continue }
            // Lit pass inside a transparency layer so the feathered clip and
            // the halo are masked together by the singer's progress.
            ctx.drawLayer { layer in
                if glowAlpha > 0 {
                    // Halo: the letterforms themselves, blurred wide then
                    // tighter, black and faint — depth, never an edge.
                    var wide = layer
                    wide.addFilter(.blur(radius: style.typeface.size * 0.34))
                    wide.draw(
                        Text(word.text).font(font)
                            .foregroundColor(.black.opacity(0.30 * Double(glowAlpha) / 0.35)),
                        at: word.center, anchor: .center
                    )
                    var tight = layer
                    tight.addFilter(.blur(radius: style.typeface.size * 0.13))
                    tight.draw(
                        Text(word.text).font(font)
                            .foregroundColor(.black.opacity(0.26 * Double(glowAlpha) / 0.35)),
                        at: word.center, anchor: .center
                    )
                }
                layer.draw(
                    Text(word.text).font(font).foregroundColor(.white),
                    at: word.center, anchor: .center
                )
                // Feathered white-pass edge travelling through the word.
                let feather = style.feather ? style.typeface.size * 0.45 : 0
                let edge: CGFloat
                let rect: CGRect
                if layout.rightToLeft {
                    edge = word.origin.x + word.size.width * (1 - fill)
                    rect = CGRect(x: edge - feather, y: word.origin.y - style.room,
                                  width: word.origin.x + word.size.width - edge + feather,
                                  height: word.size.height + style.room * 2)
                } else {
                    edge = word.origin.x + word.size.width * fill
                    rect = CGRect(x: word.origin.x - style.room, y: word.origin.y - style.room,
                                  width: edge - word.origin.x + style.room + feather,
                                  height: word.size.height + style.room * 2)
                }
                var mask = layer
                mask.blendMode = .destinationIn
                if feather > 0, fill < 1 {
                    let start = layout.rightToLeft
                        ? CGPoint(x: edge + feather, y: word.center.y)
                        : CGPoint(x: edge - feather, y: word.center.y)
                    let end = CGPoint(x: edge, y: word.center.y)
                    mask.clip(to: Path(rect))
                    mask.fill(
                        Path(rect),
                        with: .linearGradient(
                            Gradient(colors: [.white, .white.opacity(0)]),
                            startPoint: start, endPoint: end
                        )
                    )
                } else {
                    mask.clip(to: Path(rect))
                    mask.fill(Path(rect), with: .color(.white))
                }
            }
        }
    }

    /// The singer's progress through this word, 0…1, eased at both ends so the
    /// white arrives and leaves like breath, not a shutter.
    private func fillFraction(word: PlacedWord, positionMs: Int) -> CGFloat {
        guard style.sweeps else { return positionMs >= line.timeMs ? 1 : 0 }
        if positionMs <= word.startMs { return 0 }
        if positionMs >= word.endMs { return 1 }
        let raw = CGFloat(positionMs - word.startMs) / CGFloat(max(word.endMs - word.startMs, 1))
        return raw * raw * (3 - 2 * raw)
    }

    /// Swell envelope: rises through the first part of the word, settles as it
    /// ends. Amplitude grows with how long the word is held.
    private func swellAmount(word: PlacedWord, fill: CGFloat) -> CGFloat {
        guard fill > 0, fill < 1 else { return 0 }
        let duration = CGFloat(word.endMs - word.startMs)
        let amplitude = min(0.085, 0.018 + duration / 14_000)
        return amplitude * pow(sin(fill * .pi), 0.75)
    }
}

/// Sizes the canvas from the measured lyric layout: full proposed width (or
/// the inked width when hugging), height from the wrapped rows.
private struct LyricCanvasLayout: Layout {
    let line: LyricLine
    let style: LyricVoiceStyle

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 640
        let layout = LyricLayoutEngine.layout(line: line, style: style, width: width)
        return CGSize(width: style.hugs ? min(layout.inkedWidth, width) : width,
                      height: layout.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}
