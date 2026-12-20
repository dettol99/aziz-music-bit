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
// The cover itself becomes the room: pre-blurred once into a small, calm
// colour field, then drawn as two oversized layers drifting against each
// other on long, incommensurate periods, so the colours breathe and a
// contrasting patch (a pink dress on sky) stays small and low instead of
// washing the whole screen. No material, no black veil — veils are what
// turned the sky grey-pink. The calm comes from the shrink and the blur;
// the only shading is a whisper of gradient at the very bottom so the
// transport stays legible.
struct OctaveBackdrop: View {
    let url: URL?
    /// The cover the player already loaded, so the wash is this song's colours
    /// from the first frame and never a grey floor.
    var fallbackImage: UIImage? = nil

    @State private var wash: UIImage?
    @State private var previousWash: UIImage?
    @State private var fade = 1.0

    private var shown: UIImage? { wash ?? fallbackImage }

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    // Floor: the artwork's own dominant tone, approximated by
                    // the wash itself stretched — never a fixed grey.
                    Color(red: 0.34, green: 0.42, blue: 0.47)
                    if let previousWash, fade < 1 {
                        layers(previousWash, size: proxy.size, t: t, seed: 0)
                    }
                    if let shown {
                        layers(shown, size: proxy.size, t: t, seed: 1).opacity(fade)
                    }
                    Color(red: 0.16, green: 0.32, blue: 0.38).opacity(0.22)
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0.72),
                                .init(color: .black.opacity(0.10), location: 1)],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: url) { await load() }
    }

    private func layers(_ image: UIImage, size: CGSize, t: Double, seed: Double) -> some View {
        // Oversized so blur falloff and drift never reveal an edge.
        let over = CGSize(width: size.width * 1.45, height: size.height * 1.45)
        let driftX = sin(t * 2 * .pi / 47 + seed) * size.width * 0.045
        let driftY = cos(t * 2 * .pi / 61 + seed * 2) * size.height * 0.04
        let counterX = cos(t * 2 * .pi / 53 + seed) * size.width * 0.035
        let counterY = sin(t * 2 * .pi / 71 + seed * 3) * size.height * 0.045
        let breathe = 1.06 + 0.05 * sin(t * 2 * .pi / 59 + seed)
        return ZStack {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: over.width, height: over.height)
                .scaleEffect(breathe)
                .offset(x: driftX, y: driftY)
                .blur(radius: 44)
                .saturation(1.02)
            // The same field turned over and sunk low: contrasting colour
            // gathers as a soft patch near the bottom centre, feathered by
            // the blur itself — no mask, no rectangle.
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: over.width * 0.50, height: over.height * 0.50)
                .scaleEffect(breathe * 1.12)
                .rotationEffect(.degrees(180))
                .offset(x: counterX, y: size.height * 0.36 + counterY)
                .blur(radius: 64)
                .saturation(1.05)
                .opacity(0.48)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func load() async {
        guard let url else { return }
        var small = url.absoluteString
        small = small.replacingOccurrences(of: "=w544-h544", with: "=w300-h300")
        small = small.replacingOccurrences(of: "=w1200-h1200", with: "=w300-h300")
        guard let fetchURL = URL(string: small),
              let (data, _) = try? await URLSession.shared.data(from: fetchURL),
              let raw = UIImage(data: data),
              let prepared = Self.prepare(raw) else { return }
        previousWash = wash
        wash = prepared
        fade = 0
        withAnimation(.easeInOut(duration: 1.1)) { fade = 1 }
    }

    /// Square-crop, shrink to 128px (the shrink itself is most of the blur),
    /// then one gaussian pass and a gentle colour settle. Done once per song,
    /// off the frame path.
    private static func prepare(_ raw: UIImage) -> UIImage? {
        let side: CGFloat = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let squared = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let scale = max(side / raw.size.width, side / raw.size.height)
            let w = raw.size.width * scale, h = raw.size.height * scale
            raw.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
        guard let ci = CIImage(image: squared) else { return squared }
        let blurred = ci
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 6)
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        let settled = blurred.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 1.05,
            kCIInputBrightnessKey: -0.03,
            kCIInputContrastKey: 0.97,
        ])
        guard let cg = CIContext().createCGImage(settled, from: settled.extent) else { return squared }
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
