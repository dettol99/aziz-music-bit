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

    // Literal port of make_luxury_deep_concept_v6.py (Aziz approved v6;
    // algorithm identical to v2, script saved in full):
    //   screen = designed background layer (composeField output, the
    //            app equivalent of luxury-deep-*-after.jpg background;
    //            real UI is drawn above, so no UI is baked in)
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
    private static let canvasW = 256
    private static let canvasH = 192

    private struct PreparedBackdrop: Equatable, Sendable {
        let id: UUID
        let orig: [Float]
        let field: [Float]
        let detail: [Float]
        let mask: [Float]
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @State private var current: PreparedBackdrop?
    @State private var previous: PreparedBackdrop?
    @State private var fadeStart: TimeInterval = 0
    // Warp frames are precomputed off the main thread (build146):
    // render() inside the view body saturated the simulator even at
    // 256x192@5fps. Field, colours and warp math are unchanged.
    @State private var currentImage: UIImage?
    @State private var previousImage: UIImage?
    @State private var fadeOpacity: Double = 1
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
                Color(red: 0.06, green: 0.06, blue: 0.07)
                if let previousImage {
                    frameImage(previousImage, size: size)
                }
                if let currentImage {
                    frameImage(currentImage, size: size)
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
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled else { return }
            previous = nil
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .task(id: FrameKey(id: current?.id, playing: isPlaying, reduceMotion: reduceMotion, visible: isVisible)) {
            await produceFrames()
        }
    }

    private static func smoothstep(_ x: Double) -> Double {
        let a = min(1.0, max(0.0, x))
        return a * a * (3 - 2 * a)
    }

    private struct FrameKey: Equatable {
        let id: UUID?
        let playing: Bool
        let reduceMotion: Bool
        let visible: Bool
    }

    /// Background frame producer: identical warp math, computed in a
    /// detached task at 5fps and published to state, so the main
    /// thread only composites finished images.
    private func produceFrames() async {
        // Only the on-screen backdrop produces frames; off-screen
        // instances in the hierarchy must not saturate the CPU.
        guard isVisible else { return }
        guard let cur = current else {
            currentImage = nil
            previousImage = nil
            fadeOpacity = 1
            return
        }
        let prev = previous
        let start = fadeStart
        while !Task.isCancelled {
            let t = reduceMotion ? 0 : Date.timeIntervalSinceReferenceDate
            let fading = prev != nil && (t - start) < 0.7
            let frames = await Task.detached(priority: .userInitiated) {
                (Self.render(cur, time: t), fading ? prev.flatMap { Self.render($0, time: t) } : nil)
            }.value
            guard !Task.isCancelled else { return }
            currentImage = frames.0
            previousImage = frames.1
            fadeOpacity = prev == nil ? 1.0 : Self.smoothstep((t - start) / 0.6)
            if !isPlaying || reduceMotion { return }
            try? await Task.sleep(for: .seconds(0.2))
        }
    }

    private func frameImage(_ img: UIImage, size: CGSize) -> some View {
        Image(uiImage: img)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: size.width, height: size.height)
            .clipped()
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

    nonisolated private static func fieldTexture(_ raw: UIImage) -> (bytes: [UInt8], vignette: Double)? {
        guard let cgSource = raw.cgImage else { return nil }
        // build153: poster downscaled FIRST to a 64 grid before field
        // generation (Aziz 2026-12-25), params recalibrated on the
        // small grid (best153-64.json, diagnosis-153.md).
        // build140-145 used 48 while composeField read 128, so
        // prepare() indexed out of bounds and crashed the app.
        let side = 64
        let count = side * side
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
        let srcW = CGFloat(cgSource.width)
        let srcH = CGFloat(cgSource.height)
        let scale = max(CGFloat(side) / max(srcW, 1), CGFloat(side) / max(srcH, 1))
        let drawW = srcW * scale
        let drawH = srcH * scale
        ctx.draw(
            cgSource,
            in: CGRect(x: (CGFloat(side) - drawW) / 2, y: (CGFloat(side) - drawH) / 2, width: drawW, height: drawH)
        )

        var Ls = [Double](repeating: 0, count: count)
        var As = [Double](repeating: 0, count: count)
        var Bs = [Double](repeating: 0, count: count)
        for idx in 0..<count {
            let off = idx * 4
            let r = srgbToLinear(Double(pixels[off]) / 255.0)
            let g = srgbToLinear(Double(pixels[off + 1]) / 255.0)
            let b = srgbToLinear(Double(pixels[off + 2]) / 255.0)
            let lab = linearSRGBToOklab(r: r, g: g, b: b)
            Ls[idx] = lab.L
            As[idx] = lab.a
            Bs[idx] = lab.b
        }

        let lMed = median(Ls)
        let aMed = median(As)
        let bMed = median(Bs)
        let medChroma = hypot(aMed, bMed)

        // Candidate B: direct poster field, calibrated Oklab grading.
        let lBase = min(0.57, max(0.18, 0.0443 + 0.6450 * lMed))
        let globalChromaScale = 0.8978
        let baseA = aMed * globalChromaScale
        let baseB = bMed * globalChromaScale
        var sLarr = [Double](repeating: 0, count: count)
        var sAarr = [Double](repeating: 0, count: count)
        var sBarr = [Double](repeating: 0, count: count)
        var bL = [Double](repeating: 0, count: count)
        var bA = [Double](repeating: 0, count: count)
        var bB = [Double](repeating: 0, count: count)
        for idx in 0..<count {
            // Slight centre warp: sample position pulled toward centre so a
            // central subject spreads instead of stacking.
            let x = Double(idx % side) / Double(side - 1)
            let y = Double(idx / side) / Double(side - 1)
            let wx = 0.5 + (x - 0.5) * 0.9156
            let wy = 0.5 + (y - 0.5) * 0.9156
            let sx = min(side - 1, max(0, Int((wx * Double(side - 1)).rounded())))
            let sy = min(side - 1, max(0, Int((wy * Double(side - 1)).rounded())))
            let sIdx = sy * side + sx
            sLarr[idx] = Ls[sIdx]; sAarr[idx] = As[sIdx]; sBarr[idx] = Bs[sIdx]
            let dL = Ls[sIdx] - lMed
            let compressedDL: Double
            if dL >= 0 {
                compressedDL = 0.1138 * 0.22 * tanh(dL / 0.22)
            } else {
                compressedDL = 0.6771 * 0.25 * tanh(dL / 0.25)
            }
            bL[idx] = min(0.60, max(0.14, lBase + compressedDL))
            let pxChroma = hypot(As[sIdx], Bs[sIdx])
            let brightOutlier = min(1.0, max(0.0, (dL - 0.08) / 0.25))
            let achromaticFactor = 1.0 - min(1.0, max(0.0, pxChroma / 0.08))
            let localWeight = 0.4218 * (1.0 - 0.3923 * brightOutlier * achromaticFactor)
            bA[idx] = baseA + (As[sIdx] - aMed) * localWeight * globalChromaScale
            bB[idx] = baseB + (Bs[sIdx] - bMed) * localWeight * globalChromaScale
        }
        let blurBL = gaussianBlur2D(bL, size: side, sigma: 3.9218)
        let blurBA = gaussianBlur2D(bA, size: side, sigma: 3.9218)
        let blurBB = gaussianBlur2D(bB, size: side, sigma: 3.9218)

        // Candidate A: extracted-colour field (ColorfulX-style, x0.85).
        let clusters = extractClusters(Ls: Ls, As: As, Bs: Bs, side: side, k: 8)
        var aL = [Double](repeating: 0, count: count)
        var aA = [Double](repeating: 0, count: count)
        var aB = [Double](repeating: 0, count: count)
        for idx in 0..<count {
            let x = Double(idx % side) / Double(side - 1)
            let y = Double(idx / side) / Double(side - 1)
            var wSum = 0.0, lSum = 0.0, aSum = 0.0, bSum = 0.0
            for c in clusters {
                let dx = x - c.x, dy = y - c.y
                let d2 = dx * dx + dy * dy
                let w = c.weight / pow(d2 + 0.01, 2.0)
                wSum += w
                lSum += w * c.L; aSum += w * c.a; bSum += w * c.b
            }
            aL[idx] = lSum / wSum; aA[idx] = aSum / wSum; aB[idx] = bSum / wSum
        }
        // Flatten A toward its median; add spatial chroma residuals.
        let aLMed = median(aL), aAMed = median(aA), aBMed = median(aB)
        let resA = gaussianBlur2D((0..<count).map { As[$0] - aMed }, size: side, sigma: 3.9218)
        let resB = gaussianBlur2D((0..<count).map { Bs[$0] - bMed }, size: side, sigma: 3.9218)
        for idx in 0..<count {
            aL[idx] = aLMed + (aL[idx] - aLMed) * 0.5412
            aA[idx] = aAMed + (aA[idx] - aAMed) * 0.3694 + resA[idx] * 0.3256
            aB[idx] = aBMed + (aB[idx] - aBMed) * 0.3694 + resB[idx] * 0.3256
        }

        // Composition: blend ratio from poster median lightness/chroma,
        // then one final grading pass. Device correction (build108 on
        // Aziz's iPad): light covers collapsed to dark neutral grey --
        // the blend dragged the sky field toward the dark field and
        // extendedLinear mesh blending desaturated it further. The
        // lighter the poster, the more the coloured poster field (B)
        // must dominate instead of being mixed away.
        let lightFactor = min(1.0, max(0.0, (lMed - 0.45) / 0.20))
        let wB = min(0.92, max(0.25, 0.3835 + (lMed - 0.35) * 1.1 + medChroma * 0.4 + lightFactor * 0.2198))
        var outL = [Double](repeating: 0, count: count)
        var outA = [Double](repeating: 0, count: count)
        var outB = [Double](repeating: 0, count: count)
        for idx in 0..<count {
            outL[idx] = aL[idx] * (1 - wB) + blurBL[idx] * wB
            outA[idx] = aA[idx] * (1 - wB) + blurBA[idx] * wB
            outB[idx] = aB[idx] * (1 - wB) + blurBB[idx] * wB
        }
        let oLMed = median(outL), oAMed = median(outA), oBMed = median(outB)
        // Corrected general rule, calibrated against device measurements:
        // light covers keep median lightness 0.52-0.55 with chroma eased
        // 19% (not collapsed) plus a faint warm spatial residual low in
        // the frame so the subject ghost survives without a patch; dark
        // covers get only +0.01 lightness so Apple/Gracie/Caramel/Chronic
        // stay as they were.
        let lightTargetL = min(0.58, max(0.5444, 0.5444 + (lMed - 0.65) * 0.15))
        let lightnessShift = lightFactor * (lightTargetL - oLMed) + (1.0 - lightFactor) * (0.0315 - 0.1310 * medChroma)
        let chromaEase = (1.0 - 0.0434 * lightFactor) * 1.0847 / (1.0 + 0.5961 * medChroma) * (0.7473 + 0.2527 * lightFactor)
        for idx in 0..<count {
            let x = Double(idx % side) / Double(side - 1)
            let y = Double(idx / side) / Double(side - 1)
            // Lower-field falloff: the concept cloud never reaches
            // the bottom edge at full strength or full warmth.
            let lower = pow(min(1.0, max(0.0, (y - 0.45) / 0.55)), 1.5)
            outL[idx] = oLMed + lightnessShift + 0.0007 + (outL[idx] - oLMed) * 0.95 - 0.0046 * (0.35 + 0.65 * lightFactor) * lower
            // Midtone richness: chroma is lifted only in the middle
            // lightness band (bell around L 0.42), so lights stay airy
            // and darks stay deep -- richness without neon.
            let midBell = exp(-pow((outL[idx] - 0.42) / 0.20, 2.0))
            let rich = 1.0 + 0.0930 * midBell
            // Warm deviations from the poster median are compressed
            // harder than cool ones: a warm subject on a cool cover
            // stays a muted cloud, it does not flood the room.
            var devA = (outA[idx] - oAMed) * 1.0700
            if devA > 0 { devA *= 0.4443 }
            outA[idx] = (oAMed * 1.1818 + devA) * chromaEase * rich + -0.0052
            outB[idx] = (oBMed * 1.1818 + (outB[idx] - oBMed) * 1.0700) * chromaEase * rich + -0.0095
            outA[idx] -= 0.0378 * lightFactor * lower
            outB[idx] -= 0.0265 * lightFactor * lower
            if lightFactor > 0 {
                let dx = (x - 0.50) / 0.2800
                let dy = (y - 0.6123) / 0.2200
                let ghost = exp(-(dx * dx + dy * dy)) * lightFactor
                outA[idx] += 0.0220 * ghost
                outB[idx] += 0.0017 * ghost
            }
        }
        // Poster structure residual (PV-0004): build122 passed the
        // colour gate yet read as a smeared pink blob because the
        // heavily blurred field erased the poster's own shape. Add
        // back the mid-frequency deviation of the sampled poster
        // field from its heavily blurred self -- zero-mean, so mean
        // colour stays while subject edges/shape survive as a
        // blurred image, for every poster by the same rule.
        let detL = zip(gaussianBlur2D(sLarr, size: side, sigma: 1.9645),
                       gaussianBlur2D(sLarr, size: side, sigma: 3.9218)).map { $0 - $1 }
        let detA = zip(gaussianBlur2D(sAarr, size: side, sigma: 1.9645),
                       gaussianBlur2D(sAarr, size: side, sigma: 3.9218)).map { $0 - $1 }
        let detB = zip(gaussianBlur2D(sBarr, size: side, sigma: 1.9645),
                       gaussianBlur2D(sBarr, size: side, sigma: 3.9218)).map { $0 - $1 }
        for idx in 0..<count {
            outL[idx] += detL[idx] * 0.1780
            outA[idx] += detA[idx] * 0.2393
            outB[idx] += detB[idx] * 0.2393
        }
        let oAMedFinal = median(outA), oBMedFinal = median(outB)

        var outBytes = [UInt8](repeating: 255, count: count * 4)
        for idx in 0..<count {
            let rgb = oklabToGamutSafeSRGB(L: outL[idx], a: outA[idx], b: outB[idx])
            let off = idx * 4
            outBytes[off] = UInt8(min(255, max(0, Int((rgb.r * 255.0).rounded()))))
            outBytes[off + 1] = UInt8(min(255, max(0, Int((rgb.g * 255.0).rounded()))))
            outBytes[off + 2] = UInt8(min(255, max(0, Int((rgb.b * 255.0).rounded()))))
            outBytes[off + 3] = 255
        }
        let edgeVignette = lMed > 0.62 ? 0.0000 : 0.1006
        return (outBytes, edgeVignette)
    }

    private struct Cluster {
        var L: Double; var a: Double; var b: Double
        var x: Double; var y: Double; var weight: Double
    }


    /// Composition from make_luxury_deep_field.py render(): two
    /// aspect-fill layers of the field texture (second soft-light),
    /// saturation/contrast, render blur, velvet vignette, top
    /// light, linear + bottom + side shades, grain. Rendered once
    /// per poster at canvas resolution; motion is step 2.
    nonisolated private static func composeField(tex: [UInt8], vignette: Double) -> [Float] {
        let W = canvasW, H = canvasH, side = 64
        func layer(scale: Double, ox: Double, oy: Double) -> [Float] {
            let dw = Double(W) * scale, dh = Double(H) * scale
            let big = max(dw, dh)
            let cropX = (big - dw) / 2, cropY = (big - dh) / 2
            let cx = (Double(W) - dw) / 2 + ox, cy = (Double(H) - dh) / 2 + oy
            var out = [Float](repeating: 0, count: W * H * 3)
            for y in 0..<H {
                for x in 0..<W {
                    // build156 (Aziz 2026-12-25, Octave secret): the
                    // background is a cropped part of the poster
                    // stretched to fill, not the whole image shifted
                    // down (build155, rejected). Remap sample coords
                    // into a crop window of the field (u 0.08-0.92,
                    // v 0.20-0.70, sim156.py vs measured Octave bg
                    // points) so only that part fills the screen.
                    // One change in composeField only, from build154;
                    // fieldTexture, 64 grid, grade, warp untouched.
                    let u = (0.08 + (((Double(x) - cx) + cropX) / big) * 0.84) * Double(side - 1)
                    let v = (0.20 + (((Double(y) - cy) + cropY) / big) * 0.50) * Double(side - 1)
                    let x0 = min(max(Int(floor(u)), 0), side - 2)
                    let y0 = min(max(Int(floor(v)), 0), side - 2)
                    let fx = Float(min(max(u - Double(x0), 0), 1))
                    let fy = Float(min(max(v - Double(y0), 0), 1))
                    let i00 = (y0 * side + x0) * 4, i10 = i00 + 4
                    let i01 = i00 + side * 4, i11 = i01 + 4
                    let oi = (y * W + x) * 3
                    for c in 0..<3 {
                        let top = Float(tex[i00 + c]) * (1 - fx) + Float(tex[i10 + c]) * fx
                        let bot = Float(tex[i01 + c]) * (1 - fx) + Float(tex[i11 + c]) * fx
                        out[oi + c] = top * (1 - fy) + bot * fy
                    }
                }
            }
            return out
        }
        let ls = 1.1616
        let l1 = layer(scale: ls, ox: 0.0382 * Double(W),
                       oy: 0.0008 * Double(H) + Double(H) * 0.045)
        let l2 = layer(scale: ls * 1.092,
                       ox: 0.0382 * Double(W) + cos(1.7) * Double(W) * 0.060,
                       oy: 0.0008 * Double(H) + sin(0.6) * Double(H) * 0.050)
        var out = [Float](repeating: 0, count: W * H * 3)
        for i in out.indices {
            let base = l1[i] / 255, blend = l2[i] / 255
            let soft = blend <= 0.5 ? base - (1 - 2 * blend) * base * (1 - base)
                                    : base + (2 * blend - 1) * (sqrt(max(base, 0)) - base)
            out[i] = (base * (1 - 0.0990) + soft * 0.0990) * 255
        }
        for p in 0..<(W * H) {
            let i = p * 3
            let gray = 0.2126 * out[i] + 0.7152 * out[i + 1] + 0.0722 * out[i + 2]
            for c in 0..<3 {
                var v = gray + (out[i + c] - gray) * 0.9592
                v = (v - 127.5) * 0.9549 + 127.5
                out[i + c] = min(255, max(0, v))
            }
        }
        out = gaussianBlurRGB(out, width: W, height: H, sigma: 16.0 * Double(W) / 800.0)
        let longSide = Double(max(W, H))
        for y in 0..<H {
            let fy = Double(y) / Double(H - 1)
            var shade = 0.0
            if fy < 0.22 { shade = 0.04 * (1 - fy / 0.22) }
            else if fy > 0.78 { shade = 0.05 * (fy - 0.78) / 0.22 }
            let bs = 0.0891 * pow(min(1.0, max(0.0, (fy - 0.5) / 0.5)), 1.5)
            for x in 0..<W {
                let fx = Double(x) / Double(W - 1)
                let ss = 0.0000 * pow(min(1.0, max(0.0, (abs(fx - 0.5) - 0.32) / 0.18)), 1.5)
                let r = hypot(Double(x) - Double(W) / 2, Double(y) - Double(H) / 2)
                let alpha = min(1.0, max(0.0, (r - longSide * 0.20) / (longSide * 0.60))) * vignette
                let r2 = hypot(Double(x) - Double(W) / 2, Double(y) + 0.15 * Double(H))
                let a2 = min(1.0, max(0.0, 1 - r2 / (longSide * 0.75))) * (0.055 + 0.0641)
                let i = (y * W + x) * 3
                for c in 0..<3 {
                    var v = Double(out[i + c]) * (1 - alpha)
                    let base = v / 255
                    let soft = base + (sqrt(max(base, 0)) - base)
                    v = (base * (1 - a2) + soft * a2) * 255
                    v *= (1 - shade) * (1 - bs) * 0.90  // build156 uniform darken (sim156)
                    if ss >= 0 { v *= (1 - ss) } else { v += (255 - v) * (-ss) }
                    out[i + c] = Float(min(255, max(0, v)))
                }
            }
        }
        return out
    }

    /// prepare() from make_luxury_deep_concept_v6.py, verbatim:
    ///   field  = GaussianBlur(screen, 16)
    ///   detail = screen - field
    ///   mask   = artwork card rect [70:470, 45:575] blurred by 10
    /// Canvas is 256x192 vs script 1280x720, so blur sigmas and the
    /// mask rect scale by canvas/script ratio per axis.
    nonisolated private static func prepare(_ raw: UIImage) -> PreparedBackdrop? {
        guard let (tex, vignette) = fieldTexture(raw) else { return nil }
        let orig = composeField(tex: tex, vignette: vignette)
        let field = gaussianBlurRGB(orig, width: canvasW, height: canvasH,
                                    sigma: 16.0 * Double(canvasW) / 1280.0)
        var detail = [Float](repeating: 0, count: orig.count)
        for i in orig.indices { detail[i] = orig[i] - field[i] }
        var mask = [Float](repeating: 0, count: canvasW * canvasH * 3)
        let mx0 = Int(45.0 * Double(canvasW) / 1280.0)
        let mx1 = Int(575.0 * Double(canvasW) / 1280.0)
        let my0 = Int(70.0 * Double(canvasH) / 720.0)
        let my1 = Int(470.0 * Double(canvasH) / 720.0)
        for y in my0..<my1 {
            for x in mx0..<mx1 {
                let i = (y * canvasW + x) * 3
                mask[i] = 255; mask[i + 1] = 255; mask[i + 2] = 255
            }
        }
        mask = gaussianBlurRGB(mask, width: canvasW, height: canvasH,
                               sigma: 10.0 * Double(canvasW) / 1280.0)
        for i in mask.indices { mask[i] /= 255.0 }
        return PreparedBackdrop(id: UUID(), orig: orig, field: field, detail: detail, mask: mask)
    }
    /// render() from the script, verbatim constants. Coordinates are
    /// evaluated in script space (1280x720) and halved for the canvas.
    nonisolated private static func render(_ item: PreparedBackdrop, time t: TimeInterval) -> UIImage? {
        let w = canvasW, h = canvasH
        let field = item.field
                // Precompute the separable sine terms (identical math).
        var rowDx = [Double](repeating: 0, count: h)
        var rowDy = [Double](repeating: 0, count: h)
        for y in 0..<h {
            let yy = Double(y) * (720.0 / 192.0)
            rowDx[y] = 7.0 * sin(yy / 190.0 + t * 0.55)
            rowDy[y] = 4.0 * sin(yy / 260.0 + t * 0.31)
        }
        var diagDx = [Double](repeating: 0, count: w + h)
        for d in 0..<(w + h) {
            diagDx[d] = 5.0 * sin(Double(d) * (1280.0 / 256.0) / 320.0 - t * 0.38)
        }
        var colDy = [Double](repeating: 0, count: w)
        for x in 0..<w {
            colDy[x] = 6.0 * cos(Double(x) * (1280.0 / 256.0) / 230.0 - t * 0.47)
        }
        let s = 1.0 + 0.006 * sin(t * 0.9)
        let bright = 1.0 + 0.015 * sin(t * 2.1)
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let dx = (rowDx[y] + diagDx[x + y]) * (256.0 / 1280.0)
                let dy = (colDy[x] + rowDy[y]) * (192.0 / 720.0)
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
                    // frame = warped + detail; artwork mask keeps orig;
                    // then audio breathing, exactly as v6 render().
                    var v = warped + item.detail[di + c]
                    let m = item.mask[di + c]
                    v = v * (1 - m) + item.orig[di + c] * m
                    v *= Float(bright)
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

    /// Deterministic k-means in Oklab; cluster colours are lightness-graded
    /// (dark covers stay deep, bright covers stay airy) with saturation x0.85.
    nonisolated private static func extractClusters(Ls: [Double], As: [Double], Bs: [Double], side: Int, k: Int) -> [Cluster] {
        let count = Ls.count
        var centers: [(L: Double, a: Double, b: Double)] = (0..<k).map { i in
            let idx = (i * count / k + count / (2 * k)) % count
            return (Ls[idx], As[idx], Bs[idx])
        }
        var assign = [Int](repeating: 0, count: count)
        for _ in 0..<12 {
            for idx in 0..<count {
                var best = 0, bestD = Double.greatestFiniteMagnitude
                for c in 0..<k {
                    let dL = Ls[idx] - centers[c].L
                    let da = As[idx] - centers[c].a
                    let db = Bs[idx] - centers[c].b
                    let d = dL * dL + da * da + db * db
                    if d < bestD { bestD = d; best = c }
                }
                assign[idx] = best
            }
            for c in 0..<k {
                var sL = 0.0, sA = 0.0, sB = 0.0, n = 0.0
                for idx in 0..<count where assign[idx] == c {
                    sL += Ls[idx]; sA += As[idx]; sB += Bs[idx]; n += 1
                }
                if n > 0 { centers[c] = (sL / n, sA / n, sB / n) }
            }
        }
        let lMed = median(Ls)
        return (0..<k).map { c in
            var sX = 0.0, sY = 0.0, n = 0.0
            for idx in 0..<count where assign[idx] == c {
                sX += Double(idx % side) / Double(side - 1)
                sY += Double(idx / side) / Double(side - 1)
                n += 1
            }
            let share = max(n, 1) / Double(count)
            // Grade: continuous lightness curve, chroma x0.85.
            let gradedL = min(0.57, max(0.16, 0.05 + 0.70 * centers[c].L))
            _ = lMed
            return Cluster(
                L: gradedL,
                a: centers[c].a * 0.8896,
                b: centers[c].b * 0.8896,
                x: n > 0 ? sX / n : 0.5,
                y: n > 0 ? sY / n : 0.5,
                weight: 0.35 + share
            )
        }
    }

    // MARK: - Oklab math & separable blur

    nonisolated private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    nonisolated private static func srgbToLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    nonisolated private static func linearToSRGB(_ c: Double) -> Double {
        let clamped = min(1.0, max(0.0, c))
        return clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
    }

    nonisolated private static func linearSRGBToOklab(r: Double, g: Double, b: Double) -> (L: Double, a: Double, b: Double) {
        let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
        let l_ = cbrt(max(l, 0))
        let m_ = cbrt(max(m, 0))
        let s_ = cbrt(max(s, 0))
        return (
            L: 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
            a: 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
            b: 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        )
    }

    nonisolated private static func oklabToLinearSRGB(L: Double, a: Double, b: Double) -> (r: Double, g: Double, b: Double) {
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_
        let m = m_ * m_ * m_
        let s = s_ * s_ * s_
        return (
            r:  4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            g: -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            b: -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }

    nonisolated private static func oklabToGamutSafeSRGB(L: Double, a: Double, b: Double) -> (r: Double, g: Double, b: Double) {
        let lin = oklabToLinearSRGB(L: L, a: a, b: b)
        if lin.r >= 0, lin.r <= 1, lin.g >= 0, lin.g <= 1, lin.b >= 0, lin.b <= 1 {
            return (linearToSRGB(lin.r), linearToSRGB(lin.g), linearToSRGB(lin.b))
        }
        var lo = 0.0, hi = 1.0
        var best = oklabToLinearSRGB(L: L, a: 0, b: 0)
        for _ in 0..<8 {
            let mid = (lo + hi) * 0.5
            let candidate = oklabToLinearSRGB(L: L, a: a * mid, b: b * mid)
            if candidate.r >= 0, candidate.r <= 1, candidate.g >= 0, candidate.g <= 1, candidate.b >= 0, candidate.b <= 1 {
                best = candidate
                lo = mid
            } else {
                hi = mid
            }
        }
        return (linearToSRGB(best.r), linearToSRGB(best.g), linearToSRGB(best.b))
    }

    nonisolated private static func gaussianBlur2D(_ input: [Double], size: Int, sigma: Double) -> [Double] {
        let radius = max(1, Int((sigma * 2.5).rounded(.up)))
        var kernel = [Double](repeating: 0, count: radius * 2 + 1)
        var sum = 0.0
        for i in -radius...radius {
            let w = exp(-Double(i * i) / (2.0 * sigma * sigma))
            kernel[i + radius] = w
            sum += w
        }
        for i in kernel.indices { kernel[i] /= sum }

        var temp = [Double](repeating: 0, count: size * size)
        var out = [Double](repeating: 0, count: size * size)
        for y in 0..<size {
            let row = y * size
            for x in 0..<size {
                var acc = 0.0
                for k in -radius...radius {
                    let sx = min(size - 1, max(0, x + k))
                    acc += input[row + sx] * kernel[k + radius]
                }
                temp[row + x] = acc
            }
        }
        for y in 0..<size {
            for x in 0..<size {
                var acc = 0.0
                for k in -radius...radius {
                    let sy = min(size - 1, max(0, y + k))
                    acc += temp[sy * size + x] * kernel[k + radius]
                }
                out[y * size + x] = acc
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
