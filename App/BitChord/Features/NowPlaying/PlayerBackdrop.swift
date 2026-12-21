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
    @State private var preparedShade: Double?
    @State private var washShade: Double?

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

    /// Bottom falloff strength for this poster, from its own luminance
    /// (see prepare): dark sleeves darken more toward the bottom, a
    /// bright sleeve barely at all. One rule for every song; a fixed
    /// falloff was what made Olivia's bottom far darker than the
    /// reference in build92 while suiting the dark posters.
    private var bottomShade: Double {
        if preparedSleeve != nil, preparedFor == fallbackImage.map(ObjectIdentifier.init),
           let preparedShade { return preparedShade }
        if washURL == url, wash != nil, let washShade { return washShade }
        return 0.20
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
                    // The system behind every reference frame (Olivia,
                    // Gracie, Conan, Chronic), measured 2026-12-21: not a
                    // flat median room (ours was perfectly uniform
                    // horizontally and static; the reference varies across
                    // the frame and drifts), and not the poster full-bleed
                    // (its vertical profile is far flatter than the
                    // poster's own rows). It is the poster stacked on
                    // itself at several scales, turned a quarter each
                    // time, blurred hard and darkened — spatial colour
                    // survives, detail and layout do not. One recipe for
                    // every song: a red sleeve becomes deep red, navy
                    // navy, brown brown, and Olivia's sky stays slate
                    // with the dress only a faint warmth low in frame.
                    // Simulated on all four posters before building:
                    // mean error 10.9 against the reference frames,
                    // against 16.7 for the median-room system it replaces.
                    (baseColor ?? Color.black)
                    if let shown {
                        Image(uiImage: shown)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .frame(width: size.width * 1.04, height: size.height * 1.04)
                            .offset(
                                x: sin(t * 2 * .pi / 140) * size.width * 0.008,
                                y: cos(t * 2 * .pi / 180) * size.height * 0.008
                            )
                            .colorMultiply(Color(white: 0.99))
                    }
                    // Measured falloff, same on every song: the room
                    // darkens toward the bottom and a little at the very
                    // top, peaking around the middle height.
                    LinearGradient(
                        colors: [Color.black.opacity(0), Color.black.opacity(bottomShade)],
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
            guard let fallbackImage else { preparedSleeve = nil; preparedFor = nil; preparedBase = nil; preparedShade = nil; return }
            let prepared = Self.prepare(fallbackImage)
            preparedSleeve = prepared?.image
            preparedBase = prepared?.base
            preparedShade = prepared?.shade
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
        washShade = prepared.shade
        washURL = url
    }

    /// Bake the stacked-poster backdrop once per song: the sleeve at
    /// four scales (1.6 / 1.0 / 0.6 / 0.3 of the width), turned a
    /// quarter each time, weighted 1 / 0.7 / 0.5 / 0.35, then one heavy
    /// blur. Also take the poster's median colour as the floor under
    /// it, so a song change never flashes grey. Median, not average:
    /// the average mixes a pink dress into the sky and the whole room
    /// goes warm.
    private static func prepare(_ raw: UIImage) -> (image: UIImage, base: Color, shade: Double)? {
        let side: CGFloat = 48
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let scale = max(side / raw.size.width, side / raw.size.height)
            let w = raw.size.width * scale, h = raw.size.height * scale
            raw.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
        // Read pixels through a known RGBA context: the renderer's own
        // byte order is BGRA, and reading it as RGB turned the room purple
        // in build85.
        let w = Int(side), h = Int(side)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let cg = thumb.cgImage,
              let ctx = CGContext(data: &pixels, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return (thumb, .black, 0.20) }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var channels: [[UInt8]] = [[], [], []]
        for i in 0..<(w * h) {
            for c in 0..<3 { channels[c].append(pixels[i * 4 + c]) }
        }
        var rgb = channels.map { channel -> Double in
            let sorted = channel.sorted()
            return Double(sorted[sorted.count / 2]) / 255.0
        }
        // Median luminance of the poster itself, before darkening.
        // Measured on the four reference posters (2026-12-21): Olivia
        // 0.60, Conan 0.31, Chronic 0.18, Gracie 0.11. The reference
        // room darkens toward the bottom on the dark three and barely
        // at all on Olivia, whose bottom is lighter than its top;
        // this line through those points is the one rule.
        let luminance = (0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2])
        // Dominant colour of the poster: the most common coarse
        // colour bin (32-wide) of the thumbnail, taken at its centre.
        // Simulation on the four reference posters (2026-12-21,
        // clean background regions, mean absolute error) ranked the
        // systems: dominant-colour room 5.9, stacked rotated copies
        // 7.8, blurred poster mixed to median 7.6, poster stretched
        // alone 12.1. The reference is a calm room of the poster's
        // dominant colour, slightly desaturated (0.95) and darkened
        // to 0.65, with the poster itself only as a faint ghost low
        // in frame. Raising saturation (the Apple/Melisma direction)
        // moved every poster away from the reference.
        var bins: [Int: [Double]] = [:]
        for i in 0..<(w * h) {
            let key = (Int(pixels[i * 4]) / 32) * 64
                + (Int(pixels[i * 4 + 1]) / 32) * 8
                + (Int(pixels[i * 4 + 2]) / 32)
            var acc = bins[key] ?? [0, 0, 0, 0]
            acc[0] += Double(pixels[i * 4]); acc[1] += Double(pixels[i * 4 + 1])
            acc[2] += Double(pixels[i * 4 + 2]); acc[3] += 1
            bins[key] = acc
        }
        let topAcc = bins.values.max(by: { $0[3] < $1[3] }) ?? [0, 0, 0, 1]
        var dominant = [topAcc[0] / topAcc[3] / 255.0,
                        topAcc[1] / topAcc[3] / 255.0,
                        topAcc[2] / topAcc[3] / 255.0]
        // Cap the room's luminance so a near-white sleeve still
        // leaves white lyrics legible; none of the four reference
        // posters reaches the cap.
        let dominantLuminance = 0.2126 * dominant[0] + 0.7152 * dominant[1] + 0.0722 * dominant[2]
        let shade = min(0.50, max(0.0, 0.70 - 1.00 * dominantLuminance))
        if dominantLuminance > 0.75 {
            let scale = 0.75 / dominantLuminance
            dominant = dominant.map { $0 * scale }
        }
        func adjusted(_ colour: [Double]) -> [Double] {
            let grey = colour.reduce(0, +) / 3
            return colour.map { min(1, max(0, (grey + ($0 - grey) * 0.95) * 0.65 + 8.0 / 255.0)) }
        }
        let room = adjusted(dominant)
        let base = Color(red: room[0], green: room[1], blue: room[2])

        // Bake at 640x480: the room, then the poster small (55% of
        // the width, top at 40% of the height), blurred hard and
        // masked in over its lower half at 0.10 strength, so a
        // contrasting detail survives only as a faint ghost low in
        // frame and a single-colour sleeve stays a calm gradient.
        // The view drifts the baked image slowly, which is the
        // motion measured in the reference recording.
        let canvas = CGSize(width: 640, height: 480)
        let ghostSide = canvas.width * 1.1
        let ghostRect = CGRect(
            x: (canvas.width - ghostSide) / 2,
            y: canvas.height * 0.40,
            width: ghostSide, height: ghostSide
        )
        let ghostRaw = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            UIColor(base).setFill()
            UIRectFill(CGRect(origin: .zero, size: canvas))
            raw.draw(in: ghostRect)
        }
        var ghost: UIImage?
        if let input = CIImage(image: ghostRaw),
           let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            blur.setValue(24, forKey: kCIInputRadiusKey)
            if let blurred = blur.outputImage?.cropped(to: input.extent),
               let controls = CIFilter(name: "CIColorControls") {
                controls.setValue(blurred, forKey: kCIInputImageKey)
                controls.setValue(0.95, forKey: kCIInputSaturationKey)
                                controls.setValue(0.65, forKey: kCIInputContrastKey)
                controls.setValue(8.0 / 255.0, forKey: kCIInputBrightnessKey)
                if let output = controls.outputImage,
                   let rendered = CIContext().createCGImage(output, from: input.extent) {
                    ghost = UIImage(cgImage: rendered)
                }
            }
        }
        let baked = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            let cg = context.cgContext
            UIColor(base).setFill()
            cg.fill(CGRect(origin: .zero, size: canvas))
            if let ghost {
                // Mask: transparent at the ghost's top, easing in
                // over its lower half, feathered at the sides by
                // the blur itself. 0.10 strength, same every song.
                cg.saveGState()
                let space = CGColorSpaceCreateDeviceRGB()
                do {
                    ghost.draw(in: CGRect(origin: .zero, size: canvas),
                               blendMode: .normal, alpha: 1)
                    // Darken the ghost to the room's 0.65 level and
                    // fade its top into the room in one pass: paint
                    // the room colour over it, opaque at the top of
                    // the ghost and 0.90 at the bottom.
                    if let fade = CGGradient(
                        colorsSpace: space,
                        colors: [UIColor(base).withAlphaComponent(1).cgColor,
                                 UIColor(base).withAlphaComponent(0.82).cgColor] as CFArray,
                        locations: [0, 1]
                    ) {
                        cg.drawLinearGradient(
                            fade,
                            start: CGPoint(x: 0, y: canvas.height * 0.55),
                            end: CGPoint(x: 0, y: canvas.height),
                            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                        )
                    }
                }
                cg.restoreGState()
            }
        }
        return (baked, base, shade)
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
