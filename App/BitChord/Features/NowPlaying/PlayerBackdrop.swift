import BitChordCore
import Canvas
import CoreImage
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

    // Literal port of make_luxury_deep_concept_v2.py (Aziz approved v2):
    //   field  = GaussianBlur(screen, 16)
    //   detail = screen - field
    //   dx = 7 sin(Y/190 + t*0.55) + 5 sin((X+Y)/320 - t*0.38)
    //   dy = 6 cos(X/230 - t*0.47) + 4 sin(Y/260 + t*0.31)
    //   s  = 1 + 0.006 sin(t*0.9)              (scale breathing)
    //   frame = (warp(field) + detail) * (1 + 0.015 sin(t*2.1))
    //   crossfade smoothstep over 0.6 s
    // Script canvas is 1280x720; the app renders the identical pipeline
    // at half resolution (640x360) and scales coordinates by 2, so every
    // constant above is used verbatim. The artwork card mask in the
    // script protected the UI card composited into the concept frame;
    // in the app the card is real UI above this backdrop, so no mask.
    // No vignette, grain, saturation or colour grading: the script
    // has none.
    private static let canvasW = 640
    private static let canvasH = 360

    private struct PreparedBackdrop: Equatable, Sendable {
        let id: UUID
        let field: [Float]
        let detail: [Float]
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @State private var current: PreparedBackdrop?
    @State private var previous: PreparedBackdrop?
    @State private var fadeStart: TimeInterval = 0
    @State private var preparedFor: ObjectIdentifier?
    @State private var loadedURL: URL?

    var body: some View {
        GeometryReader { proxy in
            let demoTurned = Self.demoTurned && proxy.size.height > proxy.size.width
            let size = demoTurned
                ? CGSize(width: proxy.size.height, height: proxy.size.width)
                : proxy.size

            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isPlaying || reduceMotion)) { timeline in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Color(red: 0.06, green: 0.06, blue: 0.07)
                    if let previous {
                        frameImage(previous, time: t, size: size)
                    }
                    if let current {
                        let a = previous == nil ? 1.0 : Self.smoothstep((t - fadeStart) / 0.6)
                        frameImage(current, time: t, size: size)
                            .opacity(a)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .rotationEffect(.degrees(demoTurned ? -90 : 0))
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
            }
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
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled else { return }
            previous = nil
        }
    }

    private static func smoothstep(_ x: Double) -> Double {
        let a = min(1.0, max(0.0, x))
        return a * a * (3 - 2 * a)
    }

    @ViewBuilder
    private func frameImage(_ item: PreparedBackdrop, time t: TimeInterval, size: CGSize) -> some View {
        if let img = Self.render(item, time: t) {
            Image(uiImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipped()
        }
    }

    private func transition(to next: PreparedBackdrop) {
        if current == nil || reduceMotion {
            previous = nil
            current = next
            return
        }
        previous = current
        current = next
        fadeStart = Date.timeIntervalSinceReferenceDate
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

    /// prepare() from the script: screen resized to canvas, field =
    /// GaussianBlur(16) (sigma 8 at half resolution), detail = orig-field.
    nonisolated private static func prepare(_ raw: UIImage) -> PreparedBackdrop? {
        guard let cgSource = raw.cgImage else { return nil }
        let w = canvasW, h = canvasH
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cgSource, in: CGRect(x: 0, y: 0, width: w, height: h))

        var orig = [Float](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            orig[i * 3] = Float(pixels[i * 4])
            orig[i * 3 + 1] = Float(pixels[i * 4 + 1])
            orig[i * 3 + 2] = Float(pixels[i * 4 + 2])
        }
        let field = gaussianBlurRGB(orig, width: w, height: h, sigma: 8.0)
        var detail = [Float](repeating: 0, count: orig.count)
        for i in orig.indices { detail[i] = orig[i] - field[i] }
        return PreparedBackdrop(id: UUID(), field: field, detail: detail)
    }

    /// render() from the script, verbatim constants. Coordinates are
    /// evaluated in script space (1280x720) and halved for the canvas.
    nonisolated private static func render(_ item: PreparedBackdrop, time t: TimeInterval) -> UIImage? {
        let w = canvasW, h = canvasH
        let field = item.field
        let detail = item.detail
        // Precompute the separable sine terms (identical math).
        var rowDx = [Double](repeating: 0, count: h)
        var rowDy = [Double](repeating: 0, count: h)
        for y in 0..<h {
            let yy = Double(y) * 2.0
            rowDx[y] = 7.0 * sin(yy / 190.0 + t * 0.55)
            rowDy[y] = 4.0 * sin(yy / 260.0 + t * 0.31)
        }
        var diagDx = [Double](repeating: 0, count: w + h)
        for d in 0..<(w + h) {
            diagDx[d] = 5.0 * sin(Double(d) * 2.0 / 320.0 - t * 0.38)
        }
        var colDy = [Double](repeating: 0, count: w)
        for x in 0..<w {
            colDy[x] = 6.0 * cos(Double(x) * 2.0 / 230.0 - t * 0.47)
        }
        let s = 1.0 + 0.006 * sin(t * 0.9)
        let bright = 1.0 + 0.015 * sin(t * 2.1)
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let dx = (rowDx[y] + diagDx[x + y]) / 2.0
                let dy = (colDy[x] + rowDy[y]) / 2.0
                let xs = (Double(x) - Double(w) / 2.0) / s + Double(w) / 2.0 + dx
                let ys = (Double(y) - Double(h) / 2.0) / s + Double(h) / 2.0 + dy
                // Bilinear remap, clamped exactly as the script.
                let x0 = min(max(Int(floor(xs)), 0), w - 2)
                let y0 = min(max(Int(floor(ys)), 0), h - 2)
                let fx = Float(min(max(xs - Double(x0), 0), 1))
                let fy = Float(min(max(ys - Double(y0), 0), 1))
                let i00 = (y0 * w + x0) * 3
                let i10 = i00 + 3
                let i01 = i00 + w * 3
                let i11 = i01 + 3
                let di = (y * w + x) * 3
                let oi = (y * w + x) * 4
                for c in 0..<3 {
                    let top = field[i00 + c] * (1 - fx) + field[i10 + c] * fx
                    let bot = field[i01 + c] * (1 - fx) + field[i11 + c] * fx
                    let warped = top * (1 - fy) + bot * fy
                    let v = (warped + detail[di + c]) * Float(bright)
                    bytes[oi + c] = UInt8(min(255, max(0, v.rounded())))
                }
            }
        }
        guard let ctx = CGContext(
            data: &bytes, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ), let cg = ctx.makeImage() else { return nil }
        return UIImage(cgImage: cg)
    }

    nonisolated private static func gaussianBlurRGB(_ input: [Float], width w: Int, height h: Int, sigma: Double) -> [Float] {
        let radius = max(1, Int((sigma * 3.0).rounded(.up)))
        var kernel = [Float](repeating: 0, count: radius * 2 + 1)
        var sum: Float = 0
        for i in -radius...radius {
            let weight = Float(exp(-Double(i * i) / (2.0 * sigma * sigma)))
            kernel[i + radius] = weight
            sum += weight
        }
        for i in kernel.indices { kernel[i] /= sum }
        var temp = [Float](repeating: 0, count: input.count)
        var out = [Float](repeating: 0, count: input.count)
        for y in 0..<h {
            for x in 0..<w {
                var acc0: Float = 0, acc1: Float = 0, acc2: Float = 0
                for k in -radius...radius {
                    let sx = min(w - 1, max(0, x + k))
                    let idx = (y * w + sx) * 3
                    let weight = kernel[k + radius]
                    acc0 += input[idx] * weight
                    acc1 += input[idx + 1] * weight
                    acc2 += input[idx + 2] * weight
                }
                let o = (y * w + x) * 3
                temp[o] = acc0; temp[o + 1] = acc1; temp[o + 2] = acc2
            }
        }
        for y in 0..<h {
            for x in 0..<w {
                var acc0: Float = 0, acc1: Float = 0, acc2: Float = 0
                for k in -radius...radius {
                    let sy = min(h - 1, max(0, y + k))
                    let idx = (sy * w + x) * 3
                    let weight = kernel[k + radius]
                    acc0 += temp[idx] * weight
                    acc1 += temp[idx + 1] * weight
                    acc2 += temp[idx + 2] * weight
                }
                let o = (y * w + x) * 3
                out[o] = acc0; out[o + 1] = acc1; out[o + 2] = acc2
            }
        }
        return out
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
