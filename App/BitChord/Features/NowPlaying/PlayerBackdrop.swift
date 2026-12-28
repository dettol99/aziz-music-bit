import BitChordCore
import Canvas
import CoreImage
import Foundation
import SwiftUI
import Theming
import UIKit

// Ports ui/player/PlayerMeshBackdrop.kt (the artwork's own colours reduced to a mesh, hung from
// where the sleeve stops), its PlayerArtworkBlurBackdrop (one pre-blurred cover for the lyrics and
// the queue), and MeshGradient.kt (v1.5's four drifting blobs, behind the legacy switch). The
// colours come from Theming; this is how they're drawn. iOS 18 draws the mesh with SwiftUI's
// MeshGradient; iOS 17 stretches the resampled texture, as Android did.


// MARK: - Apple-system composition backdrop (simulation winner, 2026-12-22)
//
// Composition of the two simulation candidates that beat the frozen
// ColorfulX x0.85 baseline on all five reference screens:
//  A: extracted-colour field (8 clusters, inverse-distance LAB blend,
//     lightness-graded, saturation x0.85), flattened toward its median
//     with spatial chroma residuals from the poster.
//  B: direct poster field in Oklab (continuous luminance curve from the
//     poster median, asymmetric luminance-deviation compression so pale
//     subjects on dark covers never form a patch, slight centre warp).
// A and B are blended by a ratio that depends on the poster median
// lightness, then graded once. Rendered as a 5x5 MeshGradient drifting
// at Apple pace (~0.7%/sec) with dither grain; 0.95s crossfade kept.
//
// Poster-flow concept port (2026-12-23): the concept video was an
// image-processing simulation -- poster field, domain-warp flow,
// velvet depth, grain, midtone richness. Build110/115 approximated
// it with a flattened/desaturated field and came out grey on device.
// This port keeps the field texture itself at concept chroma and
// lightness (no chroma ease, no heavy vignette/blur wash).
// Poster-flow (Aziz approved 2026-12-22, building on the loved build109):
// the poster field itself slowly flows -- mesh control points are warped
// by a low-frequency domain-warp field (sum of slow sines, no rotation,
// no designed spot), velvet edge depth + top light, finer film grain,
// midtone-only chroma richness, and an Oklab colour journey on track
// change (a richer intermediate grade that settles). Buttons, player,
// lyrics, settings and widget are untouched.
struct OctaveBackdrop: View {
    let url: URL?
    var fallbackImage: UIImage? = nil
    var isPlaying: Bool = true
    var reduceMotion: Bool = false

    // Octave ambient backdrop (v11, mirror-padded sRGB blur + linear-light grade + continuous GPU spin):
    // - Pads the 128x128 square artwork by 64px via reflect-mirroring (256x256 tile) so 360-degree
    //   counter-rotation never clips or zooms into only the center subject on iPad or iPhone.
    // - Runs 3-pass separable box blur (radius 20) in perceptual sRGB, then grades in linear light
    //   with Rec.709 saturation boost, gentle gamut softening, hue-preserving smooth S-curve,
    //   clean readability darken, shadow velvet toe, and high-only highlight cap for white covers.
    // - Animates two counter-rotating tile layers purely on the GPU via TimelineView (zero CPU
    //   pixel loops per frame).
    private static let sourceSide = 128
    private static let padSide = 64
    private static let tileSide = sourceSide + padSide * 2 // 256
    private static let blurRadius = 20

    private struct PreparedBackdrop: Equatable, Sendable {
        let id: UUID
        let tile: UIImage
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @State private var current: PreparedBackdrop?
    @State private var previous: PreparedBackdrop?
    @State private var fadeOpacity: Double = 1
    @State private var isVisible = false
    @State private var preparedFor: ObjectIdentifier?
    @State private var loadedURL: URL?
    @State private var startDate = Date()

    var body: some View {
        GeometryReader { proxy in
            let demoTurned = Self.demoTurned && proxy.size.height > proxy.size.width
            let size = demoTurned
                ? CGSize(width: proxy.size.height, height: proxy.size.width)
                : proxy.size

            ZStack {
                Color(red: 0.03, green: 0.03, blue: 0.035)
                if let previous {
                    ambientLayer(previous, size: size, animated: false)
                }
                if let current {
                    ambientLayer(current, size: size, animated: isPlaying && !reduceMotion && isVisible)
                        .opacity(fadeOpacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .rotationEffect(.degrees(demoTurned ? -90 : 0))
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: fallbackImage.map(ObjectIdentifier.init)) {
            guard let fallbackImage else {
                preparedFor = nil
                return
            }
            let id = ObjectIdentifier(fallbackImage)
            guard preparedFor != id else { return }
            let baked = await Task.detached(priority: .userInitiated) {
                Self.prepare(fallbackImage)
            }.value
            guard !Task.isCancelled, let baked else { return }
            preparedFor = id
            loadedURL = url
            transition(to: baked)
        }
        .task(id: url) {
            await loadFromURL()
        }
        .task(id: current?.id) {
            guard previous != nil else { return }
            try? await Task.sleep(for: .seconds(0.95))
            guard !Task.isCancelled else { return }
            previous = nil
        }
        .onAppear {
            isVisible = true
        }
        .onDisappear {
            isVisible = false
        }
    }

    @ViewBuilder
    private func ambientLayer(_ item: PreparedBackdrop, size: CGSize, animated: Bool) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !animated)) { timeline in
            let diag = hypot(size.width, size.height)
            let minDim = min(size.width, size.height)
            let tile0 = max(diag * 1.25, minDim * 2.36)
            let tile1 = tile0 * 1.18

            let elapsed = reduceMotion ? 0.0 : timeline.date.timeIntervalSince(startDate)
            let ang0 = (165.0 + elapsed * 3.2).truncatingRemainder(dividingBy: 360.0)
            let ox0 = minDim * 0.06 * CGFloat(cos(elapsed * 0.14 + 0.5))
            let oy0 = minDim * 0.06 * CGFloat(sin(elapsed * 0.11 + 0.9))

            let ang1 = (-25.0 - elapsed * 4.3).truncatingRemainder(dividingBy: 360.0)
            let ox1 = -minDim * 0.08 * CGFloat(sin(elapsed * 0.13 + 0.3))
            let oy1 = minDim * 0.07 * CGFloat(cos(elapsed * 0.10 + 1.1))

            ZStack {
                Image(uiImage: item.tile)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: tile0, height: tile0)
                    .rotationEffect(.degrees(ang0))
                    .offset(x: ox0, y: oy0)
                Image(uiImage: item.tile)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: tile1, height: tile1)
                    .rotationEffect(.degrees(ang1))
                    .offset(x: ox1, y: oy1)
                    .opacity(0.24)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    private func transition(to next: PreparedBackdrop) {
        if current == nil || reduceMotion {
            previous = nil
            current = next
            fadeOpacity = 1
            return
        }
        previous = current
        current = next
        fadeOpacity = 0
        withAnimation(.easeInOut(duration: 0.85)) {
            fadeOpacity = 1
        }
    }

    private func loadFromURL() async {
        guard let url, loadedURL != url else { return }
        var small = url.absoluteString
        small = small.replacingOccurrences(of: "=w544-h544", with: "=w300-h300")
        small = small.replacingOccurrences(of: "=w1200-h1200", with: "=w300-h300")
        guard let fetchURL = URL(string: small),
              let raw = await ArtworkImageCache.shared.image(for: fetchURL) else { return }
        if loadedURL == url, preparedFor != nil { return }
        let baked = await Task.detached(priority: .userInitiated) {
            Self.prepare(raw)
        }.value
        guard !Task.isCancelled, let baked else { return }
        loadedURL = url
        transition(to: baked)
    }

    private static var demoTurned: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "azizDemoPlayer")
            && UserDefaults.standard.string(forKey: "nowPlayingOrientation") == "landscape"
        #else
        false
        #endif
    }

    nonisolated private static func prepare(_ raw: UIImage) -> PreparedBackdrop? {
        guard let cgSource = raw.cgImage, cgSource.width > 0, cgSource.height > 0 else { return nil }
        guard let fill = aspectFillRGB(cgSource, width: sourceSide, height: sourceSide, scaleMult: 1.0) else { return nil }
        let padded = reflectPadRGB(fill, width: sourceSide, height: sourceSide, pad: padSide)
        let blurred = gaussianApproxRGB(padded, width: tileSide, height: tileSide, radius: blurRadius)
        let bytes = gradeTile(blurred, width: tileSide, height: tileSide)
        guard let tile = makeUIImage(bytes: bytes, width: tileSide, height: tileSide) else { return nil }
        return PreparedBackdrop(id: UUID(), tile: tile)
    }

    nonisolated private static func reflectPadRGB(_ input: [Float], width w: Int, height h: Int, pad: Int) -> [Float] {
        let outW = w + pad * 2
        let outH = h + pad * 2
        var out = [Float](repeating: 0, count: outW * outH * 3)
        guard w > 1, h > 1 else { return out }

        func reflectIndex(_ k: Int, side: Int) -> Int {
            let rawIdx = k - pad
            let idx: Int
            if rawIdx < 0 {
                idx = -rawIdx
            } else if rawIdx >= side {
                idx = 2 * (side - 1) - rawIdx
            } else {
                idx = rawIdx
            }
            return min(side - 1, max(0, idx))
        }

        for y in 0..<outH {
            let sy = reflectIndex(y, side: h)
            let srcRow = sy * w
            let dstRow = y * outW
            for x in 0..<outW {
                let sx = reflectIndex(x, side: w)
                let srcIdx = (srcRow + sx) * 3
                let dstIdx = (dstRow + x) * 3
                out[dstIdx] = input[srcIdx]
                out[dstIdx + 1] = input[srcIdx + 1]
                out[dstIdx + 2] = input[srcIdx + 2]
            }
        }
        return out
    }

    /// Verified v11 grade across all 4 Octave references (full 360° spin):
    /// linear-light Rec.709 saturation boost and gentle gamut softening, followed by a
    /// hue-preserving smooth S-curve, clean readability darken, shadow velvet toe, and
    /// high-only soft highlight cap for white covers.
    nonisolated private static func gradeTile(_ rgb: [Float], width w: Int, height h: Int) -> [UInt8] {
        let sat = 1.355
        let desat = 0.935
        let scV = 0.715
        let dark = 0.606
        let toe = 0.034
        let knee = 0.525
        let cap = 0.575
        let minFloor = 0.020

        let count = w * h
        var out = [UInt8](repeating: 255, count: count * 4)
        guard count > 0 else { return out }

        for idx in 0..<count {
            let i = idx * 3
            var rl = srgbToLinear(Double(rgb[i]))
            var gl = srgbToLinear(Double(rgb[i + 1]))
            var bl = srgbToLinear(Double(rgb[i + 2]))

            let y1 = 0.2126 * rl + 0.7152 * gl + 0.0722 * bl
            rl = min(1.0, max(0.0, y1 + sat * (rl - y1)))
            gl = min(1.0, max(0.0, y1 + sat * (gl - y1)))
            bl = min(1.0, max(0.0, y1 + sat * (bl - y1)))

            let y2 = 0.2126 * rl + 0.7152 * gl + 0.0722 * bl
            rl = min(1.0, max(0.0, y2 + desat * (rl - y2)))
            gl = min(1.0, max(0.0, y2 + desat * (gl - y2)))
            bl = min(1.0, max(0.0, y2 + desat * (bl - y2)))

            let sr = linearToSRGB(rl)
            let sg = linearToSRGB(gl)
            let sb = linearToSRGB(bl)

            let mx = max(sr, max(sg, sb))
            let vSC = min(1.0, max(0.0, mx + scV * mx * (1.0 - mx) * (2.0 * mx - 1.0)))
            let v0 = vSC * dark + toe * (1.0 - exp(-mx * 10.0))
            let v1 = v0 <= knee ? v0 : knee + (cap - knee) * tanh((v0 - knee) / (cap - knee))
            let sc = mx > 1e-6 ? v1 / mx : 0.0

            let rr = max(minFloor, min(1.0, sr * sc))
            let gg = max(minFloor, min(1.0, sg * sc))
            let bb = max(minFloor, min(1.0, sb * sc))

            let o = idx * 4
            out[o] = UInt8(min(255, max(0, Int((rr * 255.0).rounded()))))
            out[o + 1] = UInt8(min(255, max(0, Int((gg * 255.0).rounded()))))
            out[o + 2] = UInt8(min(255, max(0, Int((bb * 255.0).rounded()))))
            out[o + 3] = 255
        }
        return out
    }

    nonisolated private static func srgbToLinear(_ c: Double) -> Double {
        let clamped = min(1.0, max(0.0, c))
        return clamped <= 0.04045 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
    }

    nonisolated private static func linearToSRGB(_ c: Double) -> Double {
        let clamped = min(1.0, max(0.0, c))
        return clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
    }

    nonisolated private static func aspectFillRGB(_ cgSource: CGImage, width w: Int, height h: Int, scaleMult: CGFloat) -> [Float]? {
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        let srcW = max(CGFloat(cgSource.width), 1)
        let srcH = max(CGFloat(cgSource.height), 1)
        let scale = max(CGFloat(w) / srcW, CGFloat(h) / srcH) * scaleMult
        let drawW = srcW * scale
        let drawH = srcH * scale
        ctx.draw(
            cgSource,
            in: CGRect(x: (CGFloat(w) - drawW) / 2, y: (CGFloat(h) - drawH) / 2, width: drawW, height: drawH)
        )
        var out = [Float](repeating: 0, count: w * h * 3)
        let count = w * h
        for idx in 0..<count {
            let p = idx * 4
            let o = idx * 3
            out[o] = Float(pixels[p]) / 255.0
            out[o + 1] = Float(pixels[p + 1]) / 255.0
            out[o + 2] = Float(pixels[p + 2]) / 255.0
        }
        return out
    }

    nonisolated private static func gaussianApproxRGB(_ input: [Float], width w: Int, height h: Int, radius: Int) -> [Float] {
        let r = max(1, radius)
        var buf = input
        var tmp = [Float](repeating: 0, count: input.count)
        for _ in 0..<3 {
            boxBlurH(buf, into: &tmp, width: w, height: h, radius: r)
            boxBlurV(tmp, into: &buf, width: w, height: h, radius: r)
        }
        return buf
    }

    nonisolated private static func boxBlurH(_ src: [Float], into dst: inout [Float], width w: Int, height h: Int, radius r: Int) {
        let inv = 1.0 / Float(r * 2 + 1)
        for y in 0..<h {
            let row = y * w
            var s0: Float = 0, s1: Float = 0, s2: Float = 0
            for k in -r...r {
                let sx = min(w - 1, max(0, k))
                let idx = (row + sx) * 3
                s0 += src[idx]; s1 += src[idx + 1]; s2 += src[idx + 2]
            }
            for x in 0..<w {
                let o = (row + x) * 3
                dst[o] = s0 * inv; dst[o + 1] = s1 * inv; dst[o + 2] = s2 * inv
                let addX = min(w - 1, x + r + 1)
                let remX = max(0, x - r)
                let ai = (row + addX) * 3
                let ri = (row + remX) * 3
                s0 += src[ai] - src[ri]
                s1 += src[ai + 1] - src[ri + 1]
                s2 += src[ai + 2] - src[ri + 2]
            }
        }
    }

    nonisolated private static func boxBlurV(_ src: [Float], into dst: inout [Float], width w: Int, height h: Int, radius r: Int) {
        let inv = 1.0 / Float(r * 2 + 1)
        for x in 0..<w {
            var s0: Float = 0, s1: Float = 0, s2: Float = 0
            for k in -r...r {
                let sy = min(h - 1, max(0, k))
                let idx = (sy * w + x) * 3
                s0 += src[idx]; s1 += src[idx + 1]; s2 += src[idx + 2]
            }
            for y in 0..<h {
                let o = (y * w + x) * 3
                dst[o] = s0 * inv; dst[o + 1] = s1 * inv; dst[o + 2] = s2 * inv
                let addY = min(h - 1, y + r + 1)
                let remY = max(0, y - r)
                let ai = (addY * w + x) * 3
                let ri = (remY * w + x) * 3
                s0 += src[ai] - src[ri]
                s1 += src[ai + 1] - src[ri + 1]
                s2 += src[ai + 2] - src[ri + 2]
            }
        }
    }

    nonisolated private static func makeUIImage(bytes: [UInt8], width w: Int, height h: Int) -> UIImage? {
        var mutable = bytes
        guard let ctx = CGContext(
            data: &mutable,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ), let cg = ctx.makeImage() else { return nil }
        return UIImage(cgImage: cg)
    }
}


// MARK: - Artwork mesh

/// The player's backdrop: the mesh hung from `seam` (where the artwork stops) and stretched over
/// everything below it, with its first row held above. A new mesh — a track skip, or a frame off a
/// playing clip — is drawn over the one on screen and eased in over 0.9 s (``PlayerMeshFade``).
///
/// The outgoing mesh stays fully drawn until the incoming one covers it: the floor colour under
/// the mesh is never what shows. An opacity *transition* on each mesh did let it show — the old
/// layer left at once and the new one faded up from near-black, which read as the screen going
/// black for a beat every time a clip's colours arrived.
struct PlayerMeshBackdrop: View {
    let mesh: ArtworkMesh?
    var url: URL? = nil
    var fallbackImage: UIImage? = nil
    /// How far down the surface the artwork's bottom edge sits, in points; 0 puts the whole mesh
    /// on screen.
    var seam: CGFloat = 0
    var reduceBlur = false
    var reduceMotion = false
    var isPlaying = true

    @State private var fade = PlayerMeshFade()

    var body: some View {
        if let url {
            OctaveBackdrop(url: url, fallbackImage: fallbackImage, isPlaying: isPlaying, reduceMotion: reduceMotion)
        } else {
            meshBody
        }
    }

    private var meshBody: some View {
        GeometryReader { proxy in
            let fraction = proxy.size.height > 0 ? min(max(seam / proxy.size.height, 0), 1) : 0
            TimelineView(.animation(minimumInterval: nil, paused: fade.incoming == nil)) { timeline in
                let now = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    ArtworkMeshBackdropStyle.fallback.color
                    ForEach(fade.layers(at: now)) { layer in
                        MeshLayerView(mesh: layer.mesh, seamFraction: fraction)
                            .opacity(layer.opacity)
                    }
                }
            }
            .blur(radius: ArtworkMeshBackdropStyle.blurRadius(reduceDynamicBlur: reduceBlur), opaque: true)
            .overlay(PlayerScrimGradient(stops: ArtworkMeshBackdropStyle.scrimStops))
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.45),
                        .init(color: .black.opacity(0.24), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
        .onChange(of: mesh, initial: true) { _, next in
            fade.receive(next, at: Date.timeIntervalSinceReferenceDate, reduceMotion: reduceMotion)
        }
        .task(id: fade.incoming?.id) {
            // Collapses a finished fade to one layer, which also stops the timeline.
            guard fade.incoming != nil else { return }
            try? await Task.sleep(for: .seconds(PlayerMeshFade.duration + 0.05))
            guard !Task.isCancelled else { return }
            fade.settle(at: Date.timeIntervalSinceReferenceDate)
        }
    }
}

/// One mesh, drawn once.
private struct MeshLayerView: View {
    let mesh: ArtworkMesh
    let seamFraction: Double

    var body: some View {
        if #available(iOS 18.0, *) {
            mesh.gridLayout(seamFraction: seamFraction).meshGradient()
        } else {
            MeshTextureLayer(mesh: mesh, seamFraction: seamFraction)
        }
    }
}

/// iOS 17: two draws of one small texture, both stretched by the sampler — the seam row held above
/// the seam, the whole texture below it (Android's `drawMesh`).
private struct MeshTextureLayer: View {
    let mesh: ArtworkMesh
    let seamFraction: Double

    var body: some View {
        Canvas { context, size in
            let regions = ArtworkMesh.textureRegions(in: size, seam: size.height * seamFraction)
            if regions.held.height > 0, let row = mesh.seamRowImage() {
                context.draw(Image(decorative: row, scale: 1).interpolation(.medium).resizable(), in: regions.held)
            }
            if let texture = mesh.textureImage() {
                context.draw(Image(decorative: texture, scale: 1).interpolation(.medium).resizable(), in: regions.body)
            }
        }
    }
}

/// A vertical gradient from Theming's stops.
struct PlayerScrimGradient: View {
    let stops: [ThemeGradientStop]

    var body: some View {
        LinearGradient(stops: stops.map { Gradient.Stop(color: $0.color.color, location: $0.location) }, startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
    }
}

// MARK: - Full-cover blur

/// A full-surface, still-art backdrop for the surfaces that have no artwork edge to continue from:
/// the lyrics, the queue, and the landscape player. One copy of the cover cropped across the whole
/// surface and blurred in place, from a pre-blurred thumbnail Theming keeps.
struct PlayerArtworkBlurBackdrop: View {
    let url: URL?
    let palettes: ArtworkPaletteCache
    var fallbackImage: UIImage? = nil
    var isPlaying: Bool = true
    var reduceMotion: Bool = false

    @State private var image: CGImage?
    @State private var shownURL: URL?

    /// Starts on the cached blur when there is one, so a player reopened on the lyrics or the queue
    /// paints it on its first frame rather than the floor colour until the task runs.
    init(url: URL?, palettes: ArtworkPaletteCache, fallbackImage: UIImage? = nil, isPlaying: Bool = true, reduceMotion: Bool = false) {
        self.url = url
        self.palettes = palettes
        self.fallbackImage = fallbackImage
        self.isPlaying = isPlaying
        self.reduceMotion = reduceMotion
        let cached = url.flatMap(palettes.cachedBlurredArtwork(for:))?.makeCGImage()
        _image = State(initialValue: cached)
        _shownURL = State(initialValue: cached == nil ? nil : url)
    }

    var body: some View {
        OctaveBackdrop(url: url, fallbackImage: fallbackImage, isPlaying: isPlaying, reduceMotion: reduceMotion)
    }
}

/// Full-screen looping Canvas backdrop behind fullscreen lyrics with adjustable blur and contrast scrim.
struct PlayerCanvasBlurBackdrop: View {
    let canvas: CanvasArtwork
    let isPlaying: Bool
    var pausedForTransition = false
    var blurRadius: CGFloat

    @State private var rendered = false

    var body: some View {
        GeometryReader { proxy in
            PlayerCanvasView(
                canvas: canvas,
                isPlaying: isPlaying,
                pausedForTransition: pausedForTransition,
                contentMode: .fill,
                blurRadius: blurRadius,
                onRenderedChange: { rendered = $0 }
            )
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .overlay(PlayerScrimGradient(stops: ArtworkBlur.scrimStops))
            .opacity(rendered ? 1 : 0)
            .animation(.easeOut(duration: 0.36), value: rendered)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: canvas.url) {
            rendered = false
        }
    }
}

// MARK: - v1.5's blob mesh

/// Four luminous blobs sampled from the art, blurred into a mesh (MeshGradient.kt), kept behind
/// Settings' legacy backdrop switch. They drift when there is a reason to — the player opening or
/// the track changing — and then come to rest: a full-screen blur redrawn at display rate for
/// motion nobody is watching was the most expensive thing the old app did.
struct PlayerLegacyMeshBackdrop: View {
    let palette: MeshPalette
    let trackKey: String?
    var reduceMotion = false

    @State private var phase: Double = 0

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                BlobLayer(colors: MeshGradientColors(palette: palette), phase: phase)
                    .id(palette)
                    .transition(.opacity)
            }
            .blur(radius: MeshGradientLayout.defaultBlurRadius, opaque: true)
            .scaleEffect(MeshGradientLayout.overscale)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .overlay(PlayerScrimGradient(stops: MeshGradientLayout.scrimStops))
        .animation(reduceMotion ? nil : .easeInOut(duration: MeshGradientMotion.colorFadeDuration), value: palette)
        .accessibilityHidden(true)
        .onChange(of: trackKey, initial: true) {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: MeshGradientMotion.defaultDriftDuration)) {
                phase += MeshGradientMotion.driftRadians
            }
        }
    }
}

/// The four blobs at one drift phase; animatable, so a settle glides rather than jumps.
private struct BlobLayer: View, Animatable {
    let colors: MeshGradientColors
    var phase: Double

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    var body: some View {
        Canvas { context, size in
            for blob in MeshGradientLayout.blobs(colors: colors, phase: phase, in: size) {
                let rect = CGRect(x: blob.center.x - blob.radius, y: blob.center.y - blob.radius, width: blob.radius * 2, height: blob.radius * 2)
                context.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(
                        Gradient(colors: [blob.color.color, blob.color.withAlpha(0).color]),
                        center: blob.center, startRadius: 0, endRadius: blob.radius
                    )
                )
            }
        }
        .background(colors.base.color)
    }
}
