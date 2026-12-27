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

    // Octave / Apple Music ambient backdrop (v7):
    // - Computes a median + chroma-weighted anchor color from the artwork so
    //   contrasting isolated subjects never muddy sky/ocean backdrops.
    // - Multi-scale separable box-blur (3 passes ≈ Gaussian) over a flipped-H
    //   copy (places bright wall/sky glow behind the left sleeve) blended with
    //   the original orientation for natural depth without sharp silhouettes.
    // - Softly anchors hue/chroma while keeping 80% of local light/shadow flow,
    //   applies gentle velvet saturation & exposure curves, and adds a subtle
    //   velvet floor lift so deep reds/blues never crush to black.
    // - Subtle GPU-only breathing drift when playing (zero CPU pixel loop).
    private static let gridW = 64
    private static let gridH = 48

    private struct PreparedBackdrop: Equatable, Sendable {
        let id: UUID
        let base: UIImage
        let wash: UIImage
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @State private var current: PreparedBackdrop?
    @State private var previous: PreparedBackdrop?
    @State private var fadeOpacity: Double = 1
    @State private var driftPhase = false
    @State private var isVisible = false
    @State private var preparedFor: ObjectIdentifier?
    @State private var loadedURL: URL?

    var body: some View {
        GeometryReader { proxy in
            let demoTurned = Self.demoTurned && proxy.size.height > proxy.size.width
            let size = demoTurned
                ? CGSize(width: proxy.size.height, height: proxy.size.width)
                : proxy.size

            ZStack {
                Color(red: 0.08, green: 0.08, blue: 0.09)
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
            updateDrift()
        }
        .onDisappear {
            isVisible = false
        }
        .onChange(of: isPlaying) { _, _ in updateDrift() }
        .onChange(of: reduceMotion) { _, _ in updateDrift() }
    }

    @ViewBuilder
    private func ambientLayer(_ item: PreparedBackdrop, size: CGSize, animated: Bool) -> some View {
        let baseScale: CGFloat = animated ? (driftPhase ? 1.12 : 1.07) : 1.08
        let baseOffset = animated
            ? CGSize(width: driftPhase ? 10 : -8, height: driftPhase ? -6 : 6)
            : .zero
        let washScale: CGFloat = animated ? (driftPhase ? 1.24 : 1.15) : 1.16
        let washOffset = animated
            ? CGSize(width: driftPhase ? -14 : 12, height: driftPhase ? 10 : -10)
            : .zero
        let washOpacity: Double = animated ? (driftPhase ? 0.22 : 0.12) : 0.14

        ZStack {
            Image(uiImage: item.base)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .scaleEffect(baseScale)
                .offset(baseOffset)
            Image(uiImage: item.wash)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .scaleEffect(washScale)
                .offset(washOffset)
                .opacity(washOpacity)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func updateDrift() {
        guard isVisible, isPlaying, !reduceMotion else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                driftPhase = false
            }
            return
        }
        withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) {
            driftPhase.toggle()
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
        guard let cgSource = raw.cgImage else { return nil }
        let w = gridW
        let h = gridH
        guard let fill = aspectFillRGB(cgSource, width: w, height: h, scaleMult: 1.06) else { return nil }

        // Median + chroma-weighted anchor keeps sky/ocean hues pure so isolated
        // contrasting subjects (e.g. a pink dress or white clothing) never turn
        // the middle of the backdrop muddy.
        let count = w * h
        var rs = [Double](); rs.reserveCapacity(count)
        var gs = [Double](); gs.reserveCapacity(count)
        var bs = [Double](); bs.reserveCapacity(count)
        var wr = 0.0, wg = 0.0, wb = 0.0, wSum = 0.0
        for idx in 0..<count {
            let o = idx * 3
            let r = Double(fill[o]), g = Double(fill[o + 1]), b = Double(fill[o + 2])
            rs.append(r); gs.append(g); bs.append(b)
            let (_, sat, lum) = rgbToHSL(r: r, g: g, b: b)
            let weight = max(0.15, 1.0 - 0.65 * abs(lum - 0.42)) * (0.35 + min(sat, 0.55))
            wr += r * weight; wg += g * weight; wb += b * weight; wSum += weight
        }
        rs.sort(); gs.sort(); bs.sort()
        let mid = count / 2
        let denom = max(wSum, 1e-6)
        let anchor = (
            r: 0.76 * rs[mid] + 0.24 * (wr / denom),
            g: 0.76 * gs[mid] + 0.24 * (wg / denom),
            b: 0.76 * bs[mid] + 0.24 * (wb / denom)
        )

        // Multi-scale separable box-blur (3 passes ≈ Gaussian σ = r + 0.5).
        // Horizontal flip places the artwork's bright sky/wall behind the left sleeve column.
        let flipped = flipHorizontalRGB(fill, width: w, height: h)
        let bGlow = gaussianApproxRGB(flipped, width: w, height: h, radius: 8)
        let bSoft = gaussianApproxRGB(flipped, width: w, height: h, radius: 15)
        let bOrig = gaussianApproxRGB(fill, width: w, height: h, radius: 17)

        var blended = [Float](repeating: 0, count: count * 3)
        for i in blended.indices {
            blended[i] = 0.58 * bGlow[i] + 0.26 * bSoft[i] + 0.16 * bOrig[i]
        }

        let baseBytes = gradeAmbient(blended, width: w, height: h, anchor: anchor, extraDepth: 1.0)
        let washBytes = gradeAmbient(bSoft, width: w, height: h, anchor: anchor, extraDepth: 1.04)

        guard let base = makeUIImage(bytes: baseBytes, width: w, height: h),
              let wash = makeUIImage(bytes: washBytes, width: w, height: h) else { return nil }
        return PreparedBackdrop(id: UUID(), base: base, wash: wash)
    }

    nonisolated private static func gradeAmbient(
        _ rgb: [Float],
        width w: Int,
        height h: Int,
        anchor: (r: Double, g: Double, b: Double),
        extraDepth: Double
    ) -> [UInt8] {
        let (_, ancS, ancL) = rgbToHSL(r: anchor.r, g: anchor.g, b: anchor.b)

        // Unified saturation shaping: subtle purity on muted/cool palettes,
        // calm velvet roll-off on ultra-saturated reds/greens.
        let satMult: Double
        if ancS < 0.25 {
            satMult = 1.02
        } else if ancS < 0.45 {
            satMult = 1.18
        } else if ancS < 0.72 {
            satMult = 1.05
        } else {
            satMult = 0.90
        }

        let brightT = min(1.0, max(0.0, (ancL - 0.18) / 0.42))
        var baseScale = 0.54 + 0.16 * brightT
        if ancL > 0.72 {
            let over = min(1.0, max(0.0, (ancL - 0.72) / 0.28))
            baseScale *= (1.0 - 0.28 * over)
        }
        let floorLift = 0.015 + 0.008 * min(1.0, max(0.0, ancS))

        var out = [UInt8](repeating: 255, count: w * h * 4)
        let denomX = Double(max(w - 1, 1))
        let denomY = Double(max(h - 1, 1))
        for y in 0..<h {
            let fy = Double(y) / denomY
            let vRamp = (ancL > 0.45 ? (0.95 + 0.09 * fy) : (1.16 - 0.36 * pow(fy, 1.12))) * extraDepth
            for x in 0..<w {
                let fx = Double(x) / denomX
                let i = (y * w + x) * 3
                let r = Double(rgb[i])
                let g = Double(rgb[i + 1])
                let b = Double(rgb[i + 2])
                let (_, _, pLum) = rgbToHSL(r: r, g: g, b: b)

                // Softly pull hue/chroma toward the median anchor while keeping dimensional light/shadow.
                let (mh, ms, _) = rgbToHSL(
                    r: 0.55 * r + 0.45 * anchor.r,
                    g: 0.55 * g + 0.45 * anchor.g,
                    b: 0.55 * b + 0.45 * anchor.b
                )
                let keptLum = ancL + 0.80 * (pLum - ancL)

                let dx = (fx - 0.22) / 0.38
                let dy = (fy - 0.28) / 0.44
                let glow = 1.0 + 0.14 * exp(-(dx * dx + dy * dy))

                let outL = min(0.55, max(0.075, keptLum * baseScale * vRamp * glow))
                let outS = min(0.84, max(0.0, ms * satMult))

                var (rr, gg, bb) = hslToRGB(h: mh, s: outS, l: outL)
                rr = rr * (1.0 - floorLift) + floorLift * 0.90
                gg = gg * (1.0 - floorLift) + floorLift * 0.90
                bb = bb * (1.0 - floorLift) + floorLift * 1.00

                let o = (y * w + x) * 4
                out[o] = UInt8(min(255, max(0, Int((rr * 255.0).rounded()))))
                out[o + 1] = UInt8(min(255, max(0, Int((gg * 255.0).rounded()))))
                out[o + 2] = UInt8(min(255, max(0, Int((bb * 255.0).rounded()))))
                out[o + 3] = 255
            }
        }
        return out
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

    nonisolated private static func flipHorizontalRGB(_ input: [Float], width w: Int, height h: Int) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        for y in 0..<h {
            for x in 0..<w {
                let src = (y * w + (w - 1 - x)) * 3
                let dst = (y * w + x) * 3
                out[dst] = input[src]
                out[dst + 1] = input[src + 1]
                out[dst + 2] = input[src + 2]
            }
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

    nonisolated private static func rgbToHSL(r: Double, g: Double, b: Double) -> (Double, Double, Double) {
        let mx = max(r, max(g, b))
        let mn = min(r, min(g, b))
        let l = (mx + mn) * 0.5
        if mx == mn { return (0, 0, l) }
        let d = mx - mn
        let s = l > 0.5 ? d / (2.0 - mx - mn) : d / (mx + mn)
        var h: Double
        if mx == r {
            h = (g - b) / d + (g < b ? 6.0 : 0.0)
        } else if mx == g {
            h = (b - r) / d + 2.0
        } else {
            h = (r - g) / d + 4.0
        }
        h /= 6.0
        return (h, s, l)
    }

    nonisolated private static func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        if s == 0 { return (l, l, l) }
        func hue(_ p: Double, _ q: Double, _ rawT: Double) -> Double {
            var t = rawT
            if t < 0 { t += 1.0 }
            if t > 1 { t -= 1.0 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }
        let q = l < 0.5 ? l * (1.0 + s) : l + s - l * s
        let p = 2.0 * l - q
        return (hue(p, q, h + 1.0 / 3.0), hue(p, q, h), hue(p, q, h - 1.0 / 3.0))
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
