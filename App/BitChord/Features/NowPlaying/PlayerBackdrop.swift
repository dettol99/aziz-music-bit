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


// MARK: - Octave backdrop (MeloX appleMusicBackdrop recipe)

/// The Octave player backdrop: the artwork itself, shrunk under a heavy blur, drifting slowly.
/// Recipe (MeloX `appleMusicBackdrop`, GPL-3.0): 300x300 art pre-blurred radius 28 on a 480px
/// surface; a base layer at 1/1.45 scale rotating slowly, two 1/0.7 layers (offset
/// (-0.175, 0.105) on a 70 s cycle; orbital (0.49, 0.49) on 120+90 s cycles), feathered edges
/// (smoothstep 0 -> 0.24), black veil 0.35 light / 0.5 dark + white veil 0.1 + bottom gradient,
/// saturation 1.0. The calm comes from the veils and the shrink, not from desaturating.
struct OctaveBackdrop: View {
    let url: URL?
    /// The cover the player already loaded. Shown at once and kept if the backdrop's own
    /// fetch fails, so the background is always this song's artwork, never a grey floor.
    var fallbackImage: UIImage? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: UIImage?

    private var shown: UIImage? { image ?? fallbackImage }

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Color(red: 0.32, green: 0.38, blue: 0.42)
                    if let shown {
                        // Base: the artwork itself across the whole surface, heavily blurred.
                        // This is what makes the backdrop the song's colours edge to edge.
                        Image(uiImage: shown)
                            .resizable()
                            .interpolation(.medium)
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .blur(radius: 60)
                            .saturation(1.05)
                            .clipped()
                        // Shrunk drifting copies on top: colours move slowly, and a small
                        // contrasting patch (the pink dress) stays small and low.
                        layer(shown, size: proxy.size, scale: 1.0 / 1.45,
                              rotation: t * 360.0 / 240.0, offset: CGSize(width: 0, height: 0.20 * proxy.size.height), opacity: 0.35)
                        layer(shown, size: proxy.size, scale: 1.0 / 0.7,
                              rotation: -t * 360.0 / 70.0,
                              offset: CGSize(width: -0.175 * proxy.size.width, height: 0.105 * proxy.size.height),
                              opacity: 0.15)
                        layer(shown, size: proxy.size, scale: 1.0 / 0.7,
                              rotation: t * 360.0 / 120.0,
                              offset: CGSize(width: 0.49 * proxy.size.width * cos(t * 2 * .pi / 90.0) * 0.25,
                                             height: 0.49 * proxy.size.height * sin(t * 2 * .pi / 90.0) * 0.25),
                              opacity: 0.12)
                    }
                    // MeloX's full veil stack: this is what calms the artwork into Octave's
                    // quiet sky-blue / maroon wash instead of saturated patches. The shrink
                    // keeps a contrasting colour (the pink dress) a small low patch.
                    Rectangle().fill(.ultraThinMaterial).opacity(0.55)
                    Color.black.opacity(0.08)
                    Color.white.opacity(0.05)
                    LinearGradient(stops: [.init(color: .clear, location: 0),
                                           .init(color: .black.opacity(0.18), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: url) { await load() }
    }

    private func layer(_ image: UIImage, size: CGSize, scale: CGFloat, rotation: Double,
                       offset: CGSize, opacity: Double) -> some View {
        // 480px surface: the long side is drawn at 480pt before the shrink, so colours land as
        // small soft patches (the pink dress stays a small patch low in the frame).
        let side = max(size.width, size.height)
        return Image(uiImage: image)
            .resizable()
            .interpolation(.medium)
            .frame(width: 480 * scale * (side / 480) * 2.2, height: 480 * scale * (side / 480) * 2.2)
            .blur(radius: 28)
            .saturation(1.0)
            .rotationEffect(.degrees(rotation))
            .offset(offset)
            .opacity(opacity)
            .mask {
                RadialGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: 0.76),
                                       .init(color: .clear, location: 1)],
                               center: .center, startRadius: 0, endRadius: side * 0.75)
            }
    }

    private func load() async {
        guard let url else { image = nil; return }
        // Ask the artwork CDN for the 300x300 rendition the recipe pre-blurs.
        var small = url.absoluteString
        small = small.replacingOccurrences(of: "=w544-h544", with: "=w300-h300")
        small = small.replacingOccurrences(of: "=w1200-h1200", with: "=w300-h300")
        guard let fetchURL = URL(string: small),
              let (data, _) = try? await URLSession.shared.data(from: fetchURL),
              let raw = UIImage(data: data) else { return }
        // Pre-blur once at radius 28 on a 300x300 canvas, centre-cropped square so a 16:9
        // video thumbnail is not stretched.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300), format: format)
        let squared = renderer.image { _ in
            let scale = max(300 / raw.size.width, 300 / raw.size.height)
            let w = raw.size.width * scale, h = raw.size.height * scale
            raw.draw(in: CGRect(x: (300 - w) / 2, y: (300 - h) / 2, width: w, height: h))
        }
        if let ci = CIImage(image: squared),
           let filter = CIFilter(name: "CIGaussianBlur") {
            filter.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
            filter.setValue(28, forKey: kCIInputRadiusKey)
            if let out = filter.outputImage,
               let cg = CIContext().createCGImage(out, from: CGRect(x: 0, y: 0, width: 300, height: 300)) {
                image = UIImage(cgImage: cg)
                return
            }
        }
        image = squared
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
