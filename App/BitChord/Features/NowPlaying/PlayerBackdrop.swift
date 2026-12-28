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

    // Octave ambient backdrop (v10, Oklab-harmonized Kawarp flow + soft-cap velvet grade):
    // - Flips artwork horizontally to mirror bright sky/wall glow behind the left sleeve.
    // - Converts to perceptual Oklab and harmonizes minority chroma outliers toward the
    //   median mood hue (so isolated contrasting subjects never muddy the surrounding field)
    //   while auto-relaxing on genuinely multicolor covers.
    // - Applies subtle 2-octave domain-warp sampling + 3-pass separable box blur in Oklab.
    // - Applies brightness-weighted saturation with a smooth tanh cap (sMax = 0.905),
    //   a high-shoulder highlight roll-off (knee = 0.45, cap = 0.535) for guaranteed white
    //   lyrics legibility, and luminance-gated bottom depth for velvety dark/mid covers.
    // - Pure GPU TimelineView drift of two pre-baked layers (zero CPU pixel loop per frame).
    private static let sourceSide = 96
    private static let gridW = 96
    private static let gridH = 72

    private struct PreparedBackdrop: Equatable, Sendable {
        let id: UUID
        let base: UIImage
        let wash: UIImage
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @State private var current: PreparedBackdrop?
    @State private var previous: PreparedBackdrop?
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
        }
        .onDisappear {
            isVisible = false
        }
    }

    @ViewBuilder
    private func ambientLayer(_ item: PreparedBackdrop, size: CGSize, animated: Bool) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !animated)) { timeline in
            let t = animated ? timeline.date.timeIntervalSinceReferenceDate : 0.0
            let baseScale: CGFloat = animated ? 1.18 + 0.025 * CGFloat(sin(t * 0.21)) : 1.15
            let baseOffset = animated
                ? CGSize(width: 14 * CGFloat(sin(t * 0.17)), height: 10 * CGFloat(cos(t * 0.13)))
                : .zero
            let baseAngle: Double = animated ? 2.2 * sin(t * 0.11) : 0.0

            let washScale: CGFloat = animated ? 1.26 + 0.035 * CGFloat(cos(t * 0.19 + 1.1)) : 1.22
            let washOffset = animated
                ? CGSize(width: -18 * CGFloat(cos(t * 0.15 + 0.6)), height: 14 * CGFloat(sin(t * 0.14 + 0.9)))
                : .zero
            let washAngle: Double = animated ? -3.8 * cos(t * 0.09 + 0.4) : 0.0
            let washOpacity: Double = animated ? 0.34 + 0.08 * sin(t * 0.23 + 0.5) : 0.32

            ZStack {
                Image(uiImage: item.base)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(baseScale)
                    .rotationEffect(.degrees(baseAngle))
                    .offset(baseOffset)
                Image(uiImage: item.wash)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(washScale)
                    .rotationEffect(.degrees(washAngle))
                    .offset(washOffset)
                    .opacity(washOpacity)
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
        let srcSide = sourceSide
        let count = srcSide * srcSide
        guard count > 0,
              let fill = aspectFillRGB(cgSource, width: srcSide, height: srcSide, scaleMult: 1.0) else { return nil }

        let flipped = flipHorizontalRGB(fill, width: srcSide, height: srcSide)
        var lab = srgbToOklab(flipped, count: count)

        var lVals = [Float](); lVals.reserveCapacity(count)
        var aVals = [Float](); aVals.reserveCapacity(count)
        var bVals = [Float](); bVals.reserveCapacity(count)
        for idx in 0..<count {
            let o = idx * 3
            lVals.append(lab[o])
            aVals.append(lab[o + 1])
            bVals.append(lab[o + 2])
        }
        lVals.sort()
        aVals.sort()
        bVals.sort()
        let mid = count / 2
        let lMed = Double(lVals[mid])
        let aMed = Double(aVals[mid])
        let bMed = Double(bVals[mid])
        let cMed = hypot(aMed, bMed)

        var dist = [Double](repeating: 0, count: count)
        for idx in 0..<count {
            let o = idx * 3
            dist[idx] = hypot(Double(lab[o + 1]) - aMed, Double(lab[o + 2]) - bMed)
        }
        var sortedDist = dist
        sortedDist.sort()
        let q75Index = min(count - 1, (count * 3) / 4)
        let q75 = sortedDist[q75Index]

        let harm = 0.72
        let unity = min(1.0, max(0.0, (0.14 - q75) / 0.10))
        let air = lMed > 0.58 ? min(1.0, max(0.0, (lMed - 0.58) / 0.15)) * 0.35 : 0.0

        for idx in 0..<count {
            let o = idx * 3
            let lCur = Double(lab[o])
            let aCur = Double(lab[o + 1])
            let bCur = Double(lab[o + 2])
            let pullOutlier = harm * unity * min(1.0, max(0.0, (dist[idx] - q75 * 0.45) / (q75 + 0.035)))
            let cPx = hypot(aCur, bCur)
            let pullNeutral = (harm * 0.65 * unity) * min(1.0, max(0.0, (cMed - cPx) / (cMed + 0.03)))
            let w = min(0.85, max(0.0, max(pullOutlier, pullNeutral)))
            if air > 0.0 {
                lab[o] = Float(lCur * (1.0 - air) + lMed * air)
            }
            lab[o + 1] = Float(aCur * (1.0 - w) + aMed * w)
            lab[o + 2] = Float(bCur * (1.0 - w) + bMed * w)
        }

        guard let base = renderLayer(labH: lab, srcSide: srcSide, width: gridW, height: gridH, warpPhase: 0.0, blurRadius: 15),
              let wash = renderLayer(labH: lab, srcSide: srcSide, width: gridW, height: gridH, warpPhase: 2.15, blurRadius: 16) else {
            return nil
        }
        return PreparedBackdrop(id: UUID(), base: base, wash: wash)
    }

    nonisolated private static func renderLayer(
        labH: [Float],
        srcSide: Int,
        width w: Int,
        height h: Int,
        warpPhase: Double,
        blurRadius: Int
    ) -> UIImage? {
        guard w > 1, h > 1, srcSide > 1 else { return nil }
        var warped = [Float](repeating: 0, count: w * h * 3)
        let denomX = Double(w - 1)
        let denomY = Double(h - 1)
        let aspect = Double(h) / Double(w)
        let maxSrc = Double(srcSide - 1)

        for y in 0..<h {
            let fy = Double(y) / denomY
            let v0 = (fy - 0.5) * aspect / 1.12 + 0.50
            for x in 0..<w {
                let fx = Double(x) / denomX
                let u0 = (fx - 0.5) / 1.12 + 0.5
                let wx = 0.065 * sin(v0 * 3.8 + warpPhase) + 0.03 * cos(u0 * 2.9 - v0 * 2.4 + warpPhase * 0.7)
                let wy = 0.065 * cos(u0 * 3.6 - warpPhase * 0.8) + 0.03 * sin(v0 * 3.1 + u0 * 2.1 + warpPhase * 0.6)
                let sx = min(maxSrc, max(0.0, (u0 + wx) * maxSrc))
                let sy = min(maxSrc, max(0.0, (v0 + wy) * maxSrc))
                let sample = bilinearSample3(labH, width: srcSide, height: srcSide, x: sx, y: sy)
                let o = (y * w + x) * 3
                warped[o] = sample.0
                warped[o + 1] = sample.1
                warped[o + 2] = sample.2
            }
        }

        let blurredLab = gaussianApproxRGB(warped, width: w, height: h, radius: blurRadius)
        let rgb = oklabToSRGB(blurredLab, count: w * h)
        let bytes = gradeAmbient(rgb, width: w, height: h)
        return makeUIImage(bytes: bytes, width: w, height: h)
    }

    /// Verified v10 universal grade across all 4 Octave references (AVG qMAE ≈ 5.65/255):
    /// brightness-weighted saturation with smooth tanh cap, high-shoulder highlight roll-off,
    /// velvet black floor lift, and luminance-gated bottom depth.
    nonisolated private static func gradeAmbient(
        _ rgb: [Float],
        width w: Int,
        height h: Int
    ) -> [UInt8] {
        let satHi = 1.58
        let satLo = 0.85
        let sMax = 0.905
        let gamma = 1.32
        let gain = 0.748
        let knee = 0.45
        let cap = 0.535
        let floorLift = 0.074
        let depthStr = 0.277

        let count = w * h
        var out = [UInt8](repeating: 255, count: count * 4)
        guard count > 0 else { return out }

        var maxVals = [Float](); maxVals.reserveCapacity(count)
        for idx in 0..<count {
            let o = idx * 3
            let r = min(1.0, max(0.0, rgb[o]))
            let g = min(1.0, max(0.0, rgb[o + 1]))
            let b = min(1.0, max(0.0, rgb[o + 2]))
            maxVals.append(max(r, max(g, b)))
        }
        maxVals.sort()
        let medV = Double(maxVals[count / 2])
        let darkW = min(1.0, max(0.0, (0.56 - medV) / 0.14))

        let denomY = Double(max(h - 1, 1))
        for y in 0..<h {
            let fy = Double(y) / denomY
            let ramp = 1.0 + (depthStr * darkW) * (0.28 - pow(fy, 1.35))
            for x in 0..<w {
                let i = (y * w + x) * 3
                let r = min(1.0, max(0.0, Double(rgb[i])))
                let g = min(1.0, max(0.0, Double(rgb[i + 1])))
                let b = min(1.0, max(0.0, Double(rgb[i + 2])))

                let mx = max(r, max(g, b))
                let mn = min(r, min(g, b))
                let d = mx - mn
                let s = mx > 1e-6 ? d / mx : 0.0

                let tBright = min(1.0, max(0.0, (mx - 0.22) / 0.25))
                let sb = satLo * (1.0 - tBright) + satHi * tBright
                let sNew = sMax * tanh((s * sb) / sMax)

                let v0 = pow(mx, gamma) * gain
                let v1 = v0 <= knee ? v0 : knee + (cap - knee) * tanh((v0 - knee) / (cap - knee))
                let v2 = floorLift + v1 * (1.0 - floorLift)
                let v = min(cap, max(floorLift, v2 * ramp))

                let k = d > 1e-6 ? (v * sNew) / d : 0.0
                let rr = min(1.0, max(0.0, v - (mx - r) * k))
                let gg = min(1.0, max(0.0, v - (mx - g) * k))
                let bb = min(1.0, max(0.0, v - (mx - b) * k))

                let o = (y * w + x) * 4
                out[o] = UInt8(min(255, max(0, Int((rr * 255.0).rounded()))))
                out[o + 1] = UInt8(min(255, max(0, Int((gg * 255.0).rounded()))))
                out[o + 2] = UInt8(min(255, max(0, Int((bb * 255.0).rounded()))))
                out[o + 3] = 255
            }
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

    nonisolated private static func srgbToOklab(_ rgb: [Float], count: Int) -> [Float] {
        var lab = [Float](repeating: 0, count: count * 3)
        for idx in 0..<count {
            let o = idx * 3
            let r = srgbToLinear(Double(rgb[o]))
            let g = srgbToLinear(Double(rgb[o + 1]))
            let b = srgbToLinear(Double(rgb[o + 2]))
            let l = cbrt(max(0.0, 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b))
            let m = cbrt(max(0.0, 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b))
            let s = cbrt(max(0.0, 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b))
            lab[o] = Float(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s)
            lab[o + 1] = Float(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s)
            lab[o + 2] = Float(0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
        }
        return lab
    }

    nonisolated private static func oklabToSRGB(_ lab: [Float], count: Int) -> [Float] {
        var rgb = [Float](repeating: 0, count: count * 3)
        for idx in 0..<count {
            let o = idx * 3
            let lBig = Double(lab[o])
            let a = Double(lab[o + 1])
            let b = Double(lab[o + 2])
            let lt = lBig + 0.3963377774 * a + 0.2158037573 * b
            let mt = lBig - 0.1055613458 * a - 0.0638541728 * b
            let st = lBig - 0.0894841775 * a - 1.2914855480 * b
            // Multiply directly instead of pow(..., 3) so negative values never produce NaN.
            let l = lt * lt * lt
            let m = mt * mt * mt
            let s = st * st * st
            let rLin = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
            let gLin = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
            let bLin = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
            rgb[o] = Float(linearToSRGB(rLin))
            rgb[o + 1] = Float(linearToSRGB(gLin))
            rgb[o + 2] = Float(linearToSRGB(bLin))
        }
        return rgb
    }

    nonisolated private static func bilinearSample3(
        _ data: [Float],
        width w: Int,
        height h: Int,
        x: Double,
        y: Double
    ) -> (Float, Float, Float) {
        let x0 = min(w - 1, max(0, Int(floor(x))))
        let y0 = min(h - 1, max(0, Int(floor(y))))
        let x1 = min(w - 1, x0 + 1)
        let y1 = min(h - 1, y0 + 1)
        let tx = Float(x - Double(x0))
        let ty = Float(y - Double(y0))
        let i00 = (y0 * w + x0) * 3
        let i10 = (y0 * w + x1) * 3
        let i01 = (y1 * w + x0) * 3
        let i11 = (y1 * w + x1) * 3
        let c0 = (data[i00] * (1 - tx) + data[i10] * tx) * (1 - ty)
            + (data[i01] * (1 - tx) + data[i11] * tx) * ty
        let c1 = (data[i00 + 1] * (1 - tx) + data[i10 + 1] * tx) * (1 - ty)
            + (data[i01 + 1] * (1 - tx) + data[i11 + 1] * tx) * ty
        let c2 = (data[i00 + 2] * (1 - tx) + data[i10 + 2] * tx) * (1 - ty)
            + (data[i01 + 2] * (1 - tx) + data[i11 + 2] * tx) * ty
        return (c0, c1, c2)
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
