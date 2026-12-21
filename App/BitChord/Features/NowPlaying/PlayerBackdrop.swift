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
    var fallbackImage: UIImage? = nil
    var isPlaying: Bool = true
    var reduceMotion: Bool = false

    private struct PreparedBackdrop: Equatable, Sendable {
        let id: UUID
        let cloudImage: UIImage
        let baseColor: Color
        let scrimAlpha: Double
        let bottomShade: Double

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @State private var current: PreparedBackdrop?
    @State private var previous: PreparedBackdrop?
    @State private var fadeOpacity: Double = 1
    @State private var preparedFor: ObjectIdentifier?
    @State private var loadedURL: URL?

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    var body: some View {
        GeometryReader { proxy in
            let demoTurned = Self.demoTurned && proxy.size.height > proxy.size.width
            let size = demoTurned
                ? CGSize(width: proxy.size.height, height: proxy.size.width)
                : proxy.size

            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isPlaying || reduceMotion)) { timeline in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Color(red: 0.07, green: 0.07, blue: 0.08)

                    if let previous {
                        backdropLayers(previous, size: size, time: t)
                    }
                    if let current {
                        backdropLayers(current, size: size, time: t)
                            .opacity(fadeOpacity)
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
    }

    @ViewBuilder
    private func backdropLayers(_ item: PreparedBackdrop, size: CGSize, time t: TimeInterval) -> some View {
        let longSide = max(size.width, size.height)
        ZStack {
            item.baseColor

            // Layer 1: Primary velvety artwork wash filling the whole canvas
            Image(uiImage: item.cloudImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: longSide * 1.45, height: longSide * 1.45)
                .rotationEffect(.degrees(t * 1.8))
                .offset(
                    x: sin(t * 0.07) * size.width * 0.06,
                    y: cos(t * 0.05) * size.height * 0.06
                )

            // Layer 2: Counter-rotating secondary cloud (normal blend -> zero false purple/green shifts)
            Image(uiImage: item.cloudImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: longSide * 1.75, height: longSide * 1.75)
                .rotationEffect(.degrees(125 - t * 1.25))
                .offset(
                    x: cos(t * 0.055 + 1.1) * size.width * 0.10,
                    y: sin(t * 0.065 + 0.7) * size.height * 0.09
                )
                .opacity(0.48)

            // Layer 3: Subtle asymmetric ambient bloom for spatial depth across left/right columns
            Image(uiImage: item.cloudImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: longSide * 1.35, height: longSide * 1.35)
                .rotationEffect(.degrees(240 + t * 0.9))
                .offset(
                    x: sin(t * 0.045 + 2.4) * size.width * 0.12,
                    y: cos(t * 0.04 + 1.8) * size.height * 0.10
                )
                .opacity(0.32)

            // Luminance-adaptive neutral veil (keeps bright skies calm & legible, preserves deep reds/browns)
            Color.black.opacity(item.scrimAlpha)

            // Soft vignette + gentle vertical depth
            RadialGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.24)],
                center: .center,
                startRadius: longSide * 0.15,
                endRadius: longSide * 0.75
            )
            LinearGradient(
                colors: [Color.black.opacity(0.04), Color.black.opacity(item.bottomShade)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .drawingGroup()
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
        withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.9)) {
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
        // Don't overwrite if fallbackImage for this exact song already prepared it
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

    /// Downsamples the artwork to 128×128, measures true RGBA luminance & saturation,
    /// applies gentle saturation tuning (never lifting blacks with contrast < 1),
    /// and pre-blurs heavily once into velvety color clouds.
    private static func prepare(_ raw: UIImage) -> PreparedBackdrop? {
        let side = 128
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        guard let cgSource = raw.cgImage else { return nil }

        // Render into known RGBA8 buffer (avoids BGRA channel swap)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .high
        // Aspect-fill crop into square
        let srcW = CGFloat(cgSource.width)
        let srcH = CGFloat(cgSource.height)
        let scale = max(CGFloat(side) / max(srcW, 1), CGFloat(side) / max(srcH, 1))
        let drawW = srcW * scale
        let drawH = srcH * scale
        ctx.draw(cgSource, in: CGRect(x: (CGFloat(side) - drawW) / 2, y: (CGFloat(side) - drawH) / 2, width: drawW, height: drawH))

        guard let squareCG = ctx.makeImage() else { return nil }

        // Compute average luminance, saturation, and RGB floor
        var sumR: Double = 0, sumG: Double = 0, sumB: Double = 0
        var sumLum: Double = 0, sumSat: Double = 0
        let total = Double(side * side)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            sumR += r; sumG += g; sumB += b
            sumLum += 0.2126 * r + 0.7152 * g + 0.0722 * b
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            sumSat += maxC > 0.001 ? (maxC - minC) / maxC : 0
        }
        let avgR = sumR / total
        let avgG = sumG / total
        let avgB = sumB / total
        let avgLum = sumLum / total
        let avgSat = sumSat / total

        // Adaptive grading parameters:
        // - Bright/pastel covers (Olivia ~0.58): calm muted slate, stronger scrim for crisp white lyrics
        // - Medium covers (Conan ~0.31): balanced depth
        // - Deep/saturated covers (Chronic ~0.18, Gracie ~0.11): preserve rich crimson/mahogany, light scrim
        let saturationBoost: Double
        if avgSat < 0.09 {
            saturationBoost = 1.0 // keep B&W neutral
        } else if avgLum > 0.52 {
            saturationBoost = 0.96
        } else {
            saturationBoost = 1.22
        }

        let scrimAlpha: Double = min(0.46, max(0.14, 0.12 + avgLum * 0.54))
        let bottomShade: Double = avgLum > 0.52 ? 0.12 : 0.22

        // Heavy GPU Gaussian blur on the 128×128 image (radius 20 on 128px ≈ ultra-creamy ambient clouds)
        let ciInput = CIImage(cgImage: squareCG)
        let blurred = ciInput
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 20.0])
            .cropped(to: rect)
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: saturationBoost,
                kCIInputContrastKey: 1.0,
                kCIInputBrightnessKey: 0.0
            ])

        guard let renderedCG = ciContext.createCGImage(blurred, from: rect) else { return nil }

        let floorScale = max(0.28, 0.55 - avgLum * 0.35)
        let baseColor = Color(
            red: min(1, avgR * floorScale),
            green: min(1, avgG * floorScale),
            blue: min(1, avgB * floorScale)
        )

        return PreparedBackdrop(
            id: UUID(),
            cloudImage: UIImage(cgImage: renderedCG),
            baseColor: baseColor,
            scrimAlpha: scrimAlpha,
            bottomShade: bottomShade
        )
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
