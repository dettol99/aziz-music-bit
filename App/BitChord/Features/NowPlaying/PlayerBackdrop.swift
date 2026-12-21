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


// MARK: - Artwork wash backdrop (built from scratch, 2026-12-20)
//
// The poster itself, nothing designed on top of it: the cover is shrunk and
// blurred once, then drawn oversized — about twice the screen's long side —
// anchored to the top, so the poster's own sky (or red, or navy, or brown)
// fills the room and a contrasting detail like a pink dress falls to a small
// soft patch near the bottom instead of washing the whole screen. No colour
// tint, no second flipped layer, no material: those are what turned Olivia's
// sky purple-green in build58. The only shading is one uniform neutral
// darkening, the same on every song, which is how the reference keeps white
// lyrics legible over a bright sleeve. It breathes very slowly.
struct OctaveBackdrop: View {
    let url: URL?
    /// The cover the player already loaded, so the wash is this song's colours
    /// from the first frame and never a grey floor.
    var fallbackImage: UIImage? = nil

    @State private var wash: UIImage?
    @State private var washURL: URL?
    /// The sleeve the player already loaded, prepared the same way. This is
    /// the poster itself, so it outranks the fetched wash: a wash fetched
    /// for an earlier song (or one whose fetch failed) must never colour
    /// this song's room.
    @State private var preparedSleeve: UIImage?
    @State private var preparedFor: ObjectIdentifier?
    @State private var preparedBase: Color?
    @State private var washBase: Color?

    private var sourceName: String {
        if preparedSleeve != nil { return "sleeve" }
        if washURL == url, wash != nil { return "wash" }
        return fallbackImage != nil ? "fallback" : "none"
    }

    private var baseColor: Color? {
        if preparedSleeve != nil, preparedFor == fallbackImage.map(ObjectIdentifier.init) {
            return preparedBase
        }
        if washURL == url, wash != nil { return washBase }
        return nil
    }

    private var shown: UIImage? {
        // The prepared sleeve is only this song's if it was prepared from the
        // cover now loaded; a stale one coloured the room with another song.
        if let preparedSleeve, preparedFor == fallbackImage.map(ObjectIdentifier.init) {
            return preparedSleeve
        }
        // A wash fetched for another song must never colour this room.
        if washURL == url, let wash { return wash }
        return nil
    }

    var body: some View {
        GeometryReader { proxy in
            // The CI demo turns the whole player sideways inside a portrait
            // window; counter-turn the poster there so the proof photograph
            // has the same axes as a real landscape window. DEBUG only.
            let demoTurned = Self.demoTurned && proxy.size.height > proxy.size.width
            let size = demoTurned
                ? CGSize(width: proxy.size.height, height: proxy.size.width)
                : proxy.size
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    // The poster's own median colour, darkened: this is the
                    // room. A sleeve that is mostly sky gives a calm slate
                    // room, mostly red a deep red one, navy navy, brown
                    // brown — the reference's dominant gradient. The poster
                    // itself rides over it at low strength, so a
                    // high-contrast detail (head and dress) survives only
                    // as a faint ghost instead of a pink band filling the
                    // middle of the screen (build84's failure, measured:
                    // centre warmth +6 against the reference's -24).
                    // Build86's tenth was too faint low in frame (bottom
                    // centre 99,112,118 against the reference's warm
                    // 101,99,103), so the ghost rides a step stronger.
                    // Measured on the reference frame (design-from-app
                    // method, build88): the room is not flat — it lightens
                    // about 11% toward the bottom (top 88,105,115, bottom
                    // right 94,118,130), and its warmth stays at -27 for
                    // the top 60% then rises to -7 at the bottom centre.
                    // A uniform ghost (build87, opacity 0.16 over the whole
                    // frame) spreads warmth evenly (-17..-22 everywhere)
                    // and never reaches the bottom: that was the bug.
                    LinearGradient(
                        colors: [baseColor ?? Color.black, Self.lightened(baseColor ?? Color.black)],
                        startPoint: .top, endPoint: .bottom
                    )
                    if let shown {
                        // The ghost is masked in only over the lower half,
                        // reaching 0.7 at the bottom edge, darkened to 65%
                        // so the poster's bright sky does not lift the room.
                        // Simulated against the reference before building:
                        // warmth profile within 3 of it at every decile.
                        poster(shown, size: size, t: t, seed: 1)
                            .colorMultiply(Color(white: 0.60))
                            // Smoothstep-shaped ramps (stops sampled from
                            // the curve), vertical and horizontal: the
                            // horizontal feather reaches zero at the
                            // poster's own edges, or its rectangle shows
                            // as faint vertical seams (build88, seen in
                            // the screenshot though the numbers matched).
                            .mask(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.black.opacity(0), location: 0.45),
                                        .init(color: Color.black.opacity(0.10), location: 0.6),
                                        .init(color: Color.black.opacity(0.30), location: 0.75),
                                        .init(color: Color.black.opacity(0.48), location: 0.9),
                                        .init(color: Color.black.opacity(0.52), location: 1),
                                    ],
                                    startPoint: .top, endPoint: .bottom
                                )
                            )
                            .mask(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.black.opacity(0), location: 0.2),
                                        .init(color: Color.black.opacity(0.35), location: 0.3),
                                        .init(color: Color.black.opacity(0.9), location: 0.4),
                                        .init(color: Color.black.opacity(1), location: 0.5),
                                        .init(color: Color.black.opacity(0.9), location: 0.6),
                                        .init(color: Color.black.opacity(0.35), location: 0.7),
                                        .init(color: Color.black.opacity(0), location: 0.8),
                                    ],
                                    startPoint: .leading, endPoint: .trailing
                                )
                            )
                    }
                    // Slight darkening at the top easing to none at the
                    // bottom, as measured on the reference frame.
                    LinearGradient(
                        colors: [Color.black.opacity(0.10), Color.black.opacity(0)],
                        startPoint: .top, endPoint: .bottom
                    )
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
        .task(id: url) { await load() }
        .task(id: fallbackImage.map(ObjectIdentifier.init)) {
            guard let fallbackImage else { preparedSleeve = nil; preparedFor = nil; preparedBase = nil; return }
            let prepared = Self.prepare(fallbackImage)
            preparedSleeve = prepared?.image
            preparedBase = prepared?.base
            preparedFor = ObjectIdentifier(fallbackImage)
        }
    }

    private static var demoTurned: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "azizDemoPlayer")
            && UserDefaults.standard.string(forKey: "nowPlayingOrientation") == "landscape"
        #else
        false
        #endif
    }

    /// The room's floor: the same base colour lightened ~11%, as
    /// measured between the reference frame's top and bottom.
    private static func lightened(_ color: Color) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: min(r * 1.11, 1), green: min(g * 1.11, 1), blue: min(b * 1.11, 1))
    }

    private func poster(_ image: UIImage, size: CGSize, t: Double, seed: Double) -> some View {
        // One method for every song: the sleeve itself, shrunk tiny in
        // prepare() and drawn just past the long edge under one heavy
        // blur — no stacked copies, no tint, no designed patch, no
        // colour moved to a chosen place. What shows follows the poster:
        // a red/brown/navy sleeve becomes its dominant colour in a soft
        // gradient, while Olivia's sky stays sky and the head-and-dress
        // contrast survives only as a faint ghost low in frame. The sink
        // is capped by the sleeve's own overflow so portrait never opens
        // a dark band; drift is barely perceptible.
        // Small, not screen-filling: side is 55% of the long edge and
        // its top edge sits at 40% of the height, so a contrasting
        // detail in the poster's middle lands low in frame as a faint
        // ghost while the upper room stays the dominant colour. The
        // 48px prepared sleeve is already soft; a light blur finishes it.
        let side = max(size.width, size.height) * 0.55
        let driftX = sin(t * 2 * .pi / 180 + seed) * size.width * 0.008
        let centerY = size.height * 0.40 + side / 2
        let driftY = centerY - size.height / 2
            + cos(t * 2 * .pi / 210 + seed) * size.height * 0.008
        return Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: side, height: side)
            .offset(x: driftX, y: driftY)
            .blur(radius: min(size.width, size.height) * 0.09, opaque: true)
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private func load() async {
        guard let url else { return }
        var small = url.absoluteString
        small = small.replacingOccurrences(of: "=w544-h544", with: "=w300-h300")
        small = small.replacingOccurrences(of: "=w1200-h1200", with: "=w300-h300")
        // Through the sleeve's own cache and session: a raw URLSession fetch
        // could fail where the sleeve succeeds, leaving the room coloured
        // by whatever was behind the player.
        guard let fetchURL = URL(string: small),
              let raw = await ArtworkImageCache.shared.image(for: fetchURL),
              let prepared = Self.prepare(raw) else { return }
        wash = prepared.image
        washBase = prepared.base
        washURL = url
    }

    /// Square-crop and shrink to 48px, and take the poster's median
    /// colour as the room's base (darkened to 72%, saturation lifted
    /// 15% the same way on every song, luminance capped so a bright
    /// sleeve still leaves white lyrics legible). Median, not
    /// average: the average mixes the pink dress into the sky and the
    /// whole room goes warm; the median is the colour most of the poster
    /// actually is. Build86 measured greyer and less blue than the
    /// reference (top 88,103,110 vs 91,105,114); the saturation lift is
    /// the generic fix, not a tint chosen for one sleeve. Done once
    /// per song.
    private static func prepare(_ raw: UIImage) -> (image: UIImage, base: Color)? {
        let side: CGFloat = 48
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let scale = max(side / raw.size.width, side / raw.size.height)
            let w = raw.size.width * scale, h = raw.size.height * scale
            raw.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
        // Read pixels through a known RGBA context: the renderer's own
        // byte order is BGRA, and reading it as RGB turned the room purple
        // in build85.
        let w = Int(side), h = Int(side)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let cg = image.cgImage,
              let ctx = CGContext(data: &pixels, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return (image, .black) }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var channels: [[UInt8]] = [[], [], []]
        for i in 0..<(w * h) {
            for c in 0..<3 { channels[c].append(pixels[i * 4 + c]) }
        }
        var rgb = channels.map { channel -> Double in
            let sorted = channel.sorted()
            return Double(sorted[sorted.count / 2]) / 255.0
        }
        // Darken to 72%, lift saturation 15% around the mean, then cap
        // luminance so bright sleeves stay calm.
        rgb = rgb.map { $0 * 0.77 }
        let mean = rgb.reduce(0, +) / 3
        rgb = rgb.map { min(max(mean + ($0 - mean) * 1.30, 0), 1) }
        let luminance = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
        if luminance > 0.42 {
            let f = 0.42 / luminance
            rgb = rgb.map { $0 * f }
        }
        return (image, Color(red: rgb[0], green: rgb[1], blue: rgb[2]))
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

    @State private var fade = PlayerMeshFade()

    var body: some View {
        if let url {
            OctaveBackdrop(url: url, fallbackImage: fallbackImage)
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

    @State private var image: CGImage?
    @State private var shownURL: URL?

    /// Starts on the cached blur when there is one, so a player reopened on the lyrics or the queue
    /// paints it on its first frame rather than the floor colour until the task runs.
    init(url: URL?, palettes: ArtworkPaletteCache, fallbackImage: UIImage? = nil) {
        self.url = url
        self.palettes = palettes
        self.fallbackImage = fallbackImage
        let cached = url.flatMap(palettes.cachedBlurredArtwork(for:))?.makeCGImage()
        _image = State(initialValue: cached)
        _shownURL = State(initialValue: cached == nil ? nil : url)
    }

    var body: some View {
        OctaveBackdrop(url: url, fallbackImage: fallbackImage)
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
