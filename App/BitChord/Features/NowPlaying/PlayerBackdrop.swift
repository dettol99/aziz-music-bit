import BitChordCore
import Canvas
import CoreImage
import Foundation
import Metal
import MetalKit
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

    // Octave ambient backdrop (v13, Apple Music-style 4-sprite blurred-cover Metal compositor):
    // - Downscales cover to 128x128, reflect-pads by 64px to 256x256, and applies a 3-pass
    //   separable box blur (r=17) in sRGB so regional color pools stay distinct and silky
    //   (no k-means dot collapsing and no cloudy fBM domain warp).
    // - Grades each blurred pixel with chroma-adaptive linear-light vibrancy (neutral grays
    //   stay pure while rich hues stay lush), velvet contrast, soft highlight knee, and
    //   dark floor for crisp white lyric contrast.
    // - Composites 4 slowly counter-rotating feathered sprites directly on the GPU via
    //   MTKView with C2-continuous quintic texture filtering, 0.95s crossfade, and invisible
    //   sub-LSB triangular dithering.
    // - Zero project.pbxproj or external SPM dependency changes.
    private static let sourceSide = 128
    private static let padSide = 64
    private static let tileSide = sourceSide + padSide * 2
    private static let blurRadius = 17

    fileprivate struct PreparedTile: Equatable, Sendable {
        let id: UUID
        let rgbaBytes: [UInt8]
        let fallbackTop: Color
        let fallbackBottom: Color
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @State private var current: PreparedTile?
    @State private var previous: PreparedTile?
    @State private var transitionStart: Double = 0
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
                LinearGradient(
                    colors: [
                        current?.fallbackTop ?? Color(red: 0.04, green: 0.04, blue: 0.05),
                        current?.fallbackBottom ?? Color(red: 0.02, green: 0.02, blue: 0.024),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                MetalSilkBackdropView(
                    currentTile: current,
                    previousTile: previous,
                    transitionStart: transitionStart,
                    isAnimating: isPlaying && !reduceMotion && isVisible,
                    reduceMotion: reduceMotion
                )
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
            let extracted = await Task.detached(priority: .userInitiated) {
                Self.prepareTile(fallbackImage)
            }.value
            guard !Task.isCancelled, let extracted else { return }
            preparedFor = id
            loadedURL = url
            applyTile(extracted)
        }
        .task(id: url) {
            await loadFromURL()
        }
        .onAppear {
            isVisible = true
        }
        .onDisappear {
            isVisible = false
        }
    }

    private func applyTile(_ next: PreparedTile) {
        if current == nil || reduceMotion {
            previous = next
            current = next
            transitionStart = 0
            return
        }
        previous = current
        current = next
        transitionStart = CACurrentMediaTime()
    }

    private func loadFromURL() async {
        guard let url, loadedURL != url else { return }
        var small = url.absoluteString
        small = small.replacingOccurrences(of: "=w544-h544", with: "=w300-h300")
        small = small.replacingOccurrences(of: "=w1200-h1200", with: "=w300-h300")
        guard let fetchURL = URL(string: small),
              let raw = await ArtworkImageCache.shared.image(for: fetchURL) else { return }
        if loadedURL == url, preparedFor != nil { return }
        let extracted = await Task.detached(priority: .userInitiated) {
            Self.prepareTile(raw)
        }.value
        guard !Task.isCancelled, let extracted else { return }
        loadedURL = url
        applyTile(extracted)
    }

    private static var demoTurned: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "azizDemoPlayer")
            && UserDefaults.standard.string(forKey: "nowPlayingOrientation") == "landscape"
        #else
        false
        #endif
    }

    // MARK: - Reflect-padded blurred cover tile & chroma-adaptive grade (off main thread)

    nonisolated private static func prepareTile(_ raw: UIImage) -> PreparedTile? {
        guard let cgSource = raw.cgImage, cgSource.width > 0, cgSource.height > 0 else { return nil }
        let srcSide = sourceSide
        let pad = padSide
        let side = tileSide
        let radius = blurRadius
        guard let srcRGB = aspectFillRGB(cgSource, width: srcSide, height: srcSide) else { return nil }

        // 1. Reflect-pad 128x128 cover by 64px on all four edges -> 256x256x3.
        var padded = [Float](repeating: 0, count: side * side * 3)
        var reflectLUT = [Int](repeating: 0, count: side)
        for k in 0..<side {
            let rawIdx = k - pad
            let idx: Int
            if rawIdx < 0 {
                idx = -rawIdx
            } else if rawIdx >= srcSide {
                idx = 2 * (srcSide - 1) - rawIdx
            } else {
                idx = rawIdx
            }
            reflectLUT[k] = min(srcSide - 1, max(0, idx))
        }
        for y in 0..<side {
            let sy = reflectLUT[y] * srcSide
            let dy = y * side
            for x in 0..<side {
                let sOff = (sy + reflectLUT[x]) * 3
                let dOff = (dy + x) * 3
                padded[dOff] = srcRGB[sOff]
                padded[dOff + 1] = srcRGB[sOff + 1]
                padded[dOff + 2] = srcRGB[sOff + 2]
            }
        }

        // 2. Three-pass separable box blur (r=17, window=35) in sRGB with clamped borders.
        var scratch = [Float](repeating: 0, count: side * side * 3)
        let window = Double(radius * 2 + 1)
        let invWindow = 1.0 / window

        for _ in 0..<3 {
            // Horizontal pass: padded -> scratch
            for y in 0..<side {
                let rowBase = y * side
                var sumR = Double(padded[rowBase * 3]) * Double(radius + 1)
                var sumG = Double(padded[rowBase * 3 + 1]) * Double(radius + 1)
                var sumB = Double(padded[rowBase * 3 + 2]) * Double(radius + 1)
                for k in 1...radius {
                    let cOff = (rowBase + min(side - 1, k)) * 3
                    sumR += Double(padded[cOff])
                    sumG += Double(padded[cOff + 1])
                    sumB += Double(padded[cOff + 2])
                }
                for x in 0..<side {
                    let dOff = (rowBase + x) * 3
                    scratch[dOff] = Float(sumR * invWindow)
                    scratch[dOff + 1] = Float(sumG * invWindow)
                    scratch[dOff + 2] = Float(sumB * invWindow)
                    let addX = min(side - 1, x + radius + 1)
                    let subX = max(0, x - radius)
                    let addOff = (rowBase + addX) * 3
                    let subOff = (rowBase + subX) * 3
                    sumR += Double(padded[addOff]) - Double(padded[subOff])
                    sumG += Double(padded[addOff + 1]) - Double(padded[subOff + 1])
                    sumB += Double(padded[addOff + 2]) - Double(padded[subOff + 2])
                }
            }

            // Vertical pass: scratch -> padded
            for x in 0..<side {
                var sumR = Double(scratch[x * 3]) * Double(radius + 1)
                var sumG = Double(scratch[x * 3 + 1]) * Double(radius + 1)
                var sumB = Double(scratch[x * 3 + 2]) * Double(radius + 1)
                for k in 1...radius {
                    let cOff = (min(side - 1, k) * side + x) * 3
                    sumR += Double(scratch[cOff])
                    sumG += Double(scratch[cOff + 1])
                    sumB += Double(scratch[cOff + 2])
                }
                for y in 0..<side {
                    let dOff = (y * side + x) * 3
                    padded[dOff] = Float(sumR * invWindow)
                    padded[dOff + 1] = Float(sumG * invWindow)
                    padded[dOff + 2] = Float(sumB * invWindow)
                    let addY = min(side - 1, y + radius + 1)
                    let subY = max(0, y - radius)
                    let addOff = (addY * side + x) * 3
                    let subOff = (subY * side + x) * 3
                    sumR += Double(scratch[addOff]) - Double(scratch[subOff])
                    sumG += Double(scratch[addOff + 1]) - Double(scratch[subOff + 1])
                    sumB += Double(scratch[addOff + 2]) - Double(scratch[subOff + 2])
                }
            }
        }

        // 3. Chroma-adaptive linear-light grade + velvet contrast + soft highlight knee.
        let satLow = 1.06
        let satHigh = 1.28
        let scV = 0.46
        let dark = 0.620
        let toe = 0.028
        let knee = 0.520
        let cap = 0.580
        let floorMin = 0.020
        let pixelCount = side * side
        var rgba = [UInt8](repeating: 255, count: pixelCount * 4)

        for i in 0..<pixelCount {
            let sOff = i * 3
            let dOff = i * 4
            let br = Double(padded[sOff])
            let bg = Double(padded[sOff + 1])
            let bb = Double(padded[sOff + 2])

            let mxB = max(br, max(bg, bb))
            let mnB = min(br, min(bg, bb))
            let rawSat = mxB > 1e-5 ? (mxB - mnB) / mxB : 0.0
            let ts = min(1.0, max(0.0, (rawSat - 0.08) / 0.30))
            let sat = satLow + (satHigh - satLow) * (ts * ts * (3.0 - 2.0 * ts))

            var rl = srgbToLinear(br)
            var gl = srgbToLinear(bg)
            var bl = srgbToLinear(bb)
            let y = 0.2126 * rl + 0.7152 * gl + 0.0722 * bl
            rl = min(1.0, max(0.0, y + sat * (rl - y)))
            gl = min(1.0, max(0.0, y + sat * (gl - y)))
            bl = min(1.0, max(0.0, y + sat * (bl - y)))

            let sr = linearToSRGB(rl)
            let sg = linearToSRGB(gl)
            let sb = linearToSRGB(bl)
            let mx = max(sr, max(sg, sb))
            let vSc = min(1.0, max(0.0, mx + scV * mx * (1.0 - mx) * (2.0 * mx - 1.0)))
            let v0 = vSc * dark + toe * (1.0 - exp(-mx * 10.0))
            let v1 = v0 <= knee ? v0 : knee + (cap - knee) * tanh((v0 - knee) / (cap - knee))
            let sc = mx > 1e-6 ? v1 / mx : 0.0

            let fr = min(1.0, max(floorMin, sr * sc))
            let fg = min(1.0, max(floorMin, sg * sc))
            let fb = min(1.0, max(floorMin, sb * sc))

            rgba[dOff] = UInt8(min(255, max(0, Int((fr * 255.0).rounded()))))
            rgba[dOff + 1] = UInt8(min(255, max(0, Int((fg * 255.0).rounded()))))
            rgba[dOff + 2] = UInt8(min(255, max(0, Int((fb * 255.0).rounded()))))
            rgba[dOff + 3] = 255
        }

        let topIdx = (64 * side + 64) * 4
        let botIdx = (191 * side + 191) * 4
        let fallbackTop = Color(
            red: Double(rgba[topIdx]) / 255.0,
            green: Double(rgba[topIdx + 1]) / 255.0,
            blue: Double(rgba[topIdx + 2]) / 255.0
        )
        let fallbackBottom = Color(
            red: Double(rgba[botIdx]) / 255.0,
            green: Double(rgba[botIdx + 1]) / 255.0,
            blue: Double(rgba[botIdx + 2]) / 255.0
        )

        return PreparedTile(
            id: UUID(),
            rgbaBytes: rgba,
            fallbackTop: fallbackTop,
            fallbackBottom: fallbackBottom
        )
    }

    nonisolated private static func srgbToLinear(_ c: Double) -> Double {
        let clamped = min(1.0, max(0.0, c))
        return clamped <= 0.04045 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
    }

    nonisolated private static func linearToSRGB(_ c: Double) -> Double {
        let clamped = min(1.0, max(0.0, c))
        return clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
    }

    nonisolated private static func aspectFillRGB(_ cgSource: CGImage, width w: Int, height h: Int) -> [Float]? {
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
        let scale = max(CGFloat(w) / srcW, CGFloat(h) / srcH)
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
}

// MARK: - Runtime Metal 4-Sprite Quintic Silk Backdrop View

private struct MetalSilkBackdropView: UIViewRepresentable {
    let currentTile: OctaveBackdrop.PreparedTile?
    let previousTile: OctaveBackdrop.PreparedTile?
    let transitionStart: Double
    let isAnimating: Bool
    let reduceMotion: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.isOpaque = true
        view.backgroundColor = UIColor(red: 0.02, green: 0.02, blue: 0.024, alpha: 1.0)
        view.clearColor = MTLClearColor(red: 0.02, green: 0.02, blue: 0.024, alpha: 1.0)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 30
        view.enableSetNeedsDisplay = false
        view.isUserInteractionEnabled = false
        if let device = MTLCreateSystemDefaultDevice() {
            view.device = device
            context.coordinator.configure(device: device, pixelFormat: view.colorPixelFormat)
        }
        context.coordinator.update(
            currentTile: currentTile,
            previousTile: previousTile,
            transitionStart: transitionStart,
            isAnimating: isAnimating,
            reduceMotion: reduceMotion
        )
        view.delegate = context.coordinator
        let inTransition = !reduceMotion && transitionStart > 0 && (CACurrentMediaTime() - transitionStart) < 1.05
        view.isPaused = !(isAnimating || inTransition)
        if view.isPaused {
            view.draw()
        }
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let needsStaticRedraw = context.coordinator.update(
            currentTile: currentTile,
            previousTile: previousTile,
            transitionStart: transitionStart,
            isAnimating: isAnimating,
            reduceMotion: reduceMotion
        )
        let inTransition = !reduceMotion && transitionStart > 0 && (CACurrentMediaTime() - transitionStart) < 1.05
        let paused = !(isAnimating || inTransition)
        if view.isPaused != paused {
            view.isPaused = paused
        }
        if paused || needsStaticRedraw {
            view.draw()
        }
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        struct Uniforms {
            var resolution: SIMD2<Float>
            var time: Float
            var blend: Float
        }

        private var device: MTLDevice?
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private var fallbackTexture: MTLTexture?
        private var currentTexture: MTLTexture?
        private var currentTileID: UUID?
        private var previousTexture: MTLTexture?
        private var previousTileID: UUID?
        private var transitionStart: Double = 0
        private var isAnimating: Bool = false
        private var reduceMotion: Bool = false
        private var elapsedTime: Double = 0
        private var lastFrameTimestamp: Double?

        func configure(device: MTLDevice, pixelFormat: MTLPixelFormat) {
            self.device = device
            commandQueue = device.makeCommandQueue()
            fallbackTexture = Self.makeFallbackTexture(device: device)
            guard let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
                  let vert = library.makeFunction(name: "fluidVertex"),
                  let frag = library.makeFunction(name: "fluidFragment") else {
                return
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vert
            desc.fragmentFunction = frag
            desc.colorAttachments[0].pixelFormat = pixelFormat
            pipelineState = try? device.makeRenderPipelineState(descriptor: desc)
        }

        @discardableResult
        func update(
            currentTile: OctaveBackdrop.PreparedTile?,
            previousTile: OctaveBackdrop.PreparedTile?,
            transitionStart: Double,
            isAnimating: Bool,
            reduceMotion: Bool
        ) -> Bool {
            let changed = currentTileID != currentTile?.id
                || previousTileID != previousTile?.id
                || self.transitionStart != transitionStart

            let oldCurID = currentTileID
            let oldCurTex = currentTexture
            let oldPrevID = previousTileID
            let oldPrevTex = previousTexture

            let resolvedCur = resolveTexture(
                for: currentTile,
                oldCurID: oldCurID,
                oldCurTex: oldCurTex,
                oldPrevID: oldPrevID,
                oldPrevTex: oldPrevTex
            )
            let resolvedPrev = resolveTexture(
                for: previousTile,
                oldCurID: oldCurID,
                oldCurTex: oldCurTex,
                oldPrevID: oldPrevID,
                oldPrevTex: oldPrevTex
            )

            currentTileID = resolvedCur.id
            currentTexture = resolvedCur.texture
            previousTileID = resolvedPrev.id
            previousTexture = resolvedPrev.texture
            self.transitionStart = transitionStart
            self.isAnimating = isAnimating
            self.reduceMotion = reduceMotion
            if !isAnimating {
                lastFrameTimestamp = nil
            }
            return changed
        }

        private func resolveTexture(
            for tile: OctaveBackdrop.PreparedTile?,
            oldCurID: UUID?,
            oldCurTex: MTLTexture?,
            oldPrevID: UUID?,
            oldPrevTex: MTLTexture?
        ) -> (id: UUID?, texture: MTLTexture?) {
            guard let tile else { return (nil, nil) }
            if tile.id == oldCurID, let oldCurTex {
                return (tile.id, oldCurTex)
            }
            if tile.id == oldPrevID, let oldPrevTex {
                return (tile.id, oldPrevTex)
            }
            guard let device, let uploaded = Self.makeTileTexture(device: device, bytes: tile.rgbaBytes, side: 256) else {
                return (nil, nil)
            }
            return (tile.id, uploaded)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            if !isAnimating {
                view.draw()
            }
        }

        func draw(in view: MTKView) {
            guard let pipelineState,
                  let commandQueue,
                  let fallbackTexture,
                  let descriptor = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmd = commandQueue.makeCommandBuffer(),
                  let encoder = cmd.makeRenderCommandEncoder(descriptor: descriptor) else {
                return
            }

            let now = CACurrentMediaTime()
            if isAnimating {
                if let last = lastFrameTimestamp {
                    elapsedTime += min(0.1, max(0.0, now - last))
                }
                lastFrameTimestamp = now
            } else if reduceMotion {
                elapsedTime = 0
            }

            let blend: Float
            if reduceMotion || transitionStart <= 0 {
                blend = 1.0
            } else {
                let raw = Float((now - transitionStart) / 0.95)
                let t = min(1.0, max(0.0, raw))
                blend = t * t * (3.0 - 2.0 * t)
            }

            let w = max(Float(view.drawableSize.width), 1.0)
            let h = max(Float(view.drawableSize.height), 1.0)
            var uniforms = Uniforms(
                resolution: SIMD2<Float>(w, h),
                time: Float(elapsedTime),
                blend: blend
            )

            let curTex = currentTexture ?? fallbackTexture
            let prevTex = previousTexture ?? curTex

            encoder.setRenderPipelineState(pipelineState)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(curTex, index: 0)
            encoder.setFragmentTexture(prevTex, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            cmd.present(drawable)
            cmd.commit()

            if blend >= 1.0 && !isAnimating && !view.isPaused {
                view.isPaused = true
            }
        }

        private static func makeFallbackTexture(device: MTLDevice) -> MTLTexture? {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: 4,
                height: 4,
                mipmapped: false
            )
            desc.usage = .shaderRead
            desc.storageMode = .shared
            guard let tex = device.makeTexture(descriptor: desc) else { return nil }
            var pixels = [UInt8](repeating: 0, count: 4 * 4 * 4)
            for i in 0..<16 {
                let o = i * 4
                pixels[o] = 13
                pixels[o + 1] = 13
                pixels[o + 2] = 15
                pixels[o + 3] = 255
            }
            pixels.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                tex.replace(
                    region: MTLRegionMake2D(0, 0, 4, 4),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: 16
                )
            }
            return tex
        }

        private static func makeTileTexture(device: MTLDevice, bytes: [UInt8], side: Int) -> MTLTexture? {
            guard bytes.count == side * side * 4 else { return nil }
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: side,
                height: side,
                mipmapped: false
            )
            desc.usage = .shaderRead
            desc.storageMode = .shared
            guard let tex = device.makeTexture(descriptor: desc) else { return nil }
            bytes.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                tex.replace(
                    region: MTLRegionMake2D(0, 0, side, side),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: side * 4
                )
            }
            return tex
        }

        private static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct VertexOut {
            float4 position [[position]];
            float2 uv;
        };

        struct FluidUniforms {
            float2 resolution;
            float time;
            float blend;
        };

        vertex VertexOut fluidVertex(uint vid [[vertex_id]]) {
            float2 positions[3] = {
                float2(-1.0, -1.0),
                float2( 3.0, -1.0),
                float2(-1.0,  3.0)
            };
            VertexOut out;
            out.position = float4(positions[vid], 0.0, 1.0);
            out.uv = positions[vid] * 0.5 + 0.5;
            return out;
        }

        static inline float3 sampleQuintic(texture2d<float> tex, sampler smp, float2 uv) {
            const float texSize = 256.0;
            float2 clamped = clamp(uv, 0.0, 1.0);
            float2 p = clamped * (texSize - 1.0);
            float2 i = floor(p);
            float2 f = p - i;
            f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
            float2 smoothUV = (i + f + 0.5) / texSize;
            return tex.sample(smp, smoothUV).rgb;
        }

        static inline float3 evalSprite(
            texture2d<float> tex,
            sampler smp,
            float2 px,
            float2 res,
            float t,
            float side,
            float cxf,
            float cyf,
            float orbr,
            float orbw,
            float orbp,
            float uvZoom,
            float ang0,
            float rot,
            thread float2& outD
        ) {
            float2 c = float2(
                (cxf + orbr * cos(t * orbw + orbp)) * res.x,
                (cyf + orbr * sin(t * orbw * 0.87 + orbp)) * res.y
            );
            float2 d = (px - c) / side;
            outD = d;
            float rad = (ang0 + t * rot) * 0.01745329252;
            float ca = cos(rad);
            float sa = sin(rad);
            float2 tuv = float2(d.x * ca + d.y * sa, -d.x * sa + d.y * ca) * uvZoom + 0.5;
            return sampleQuintic(tex, smp, tuv);
        }

        static inline float radialFeather(float2 d, float amax) {
            float r = length(d) * 2.0;
            float tm = clamp(1.0 - r, 0.0, 1.0);
            float feather = tm * tm * tm * (tm * (tm * 6.0 - 15.0) + 10.0);
            return amax * feather;
        }

        static inline float3 evalSprites(texture2d<float> tex, sampler smp, float2 px, float2 res, float t) {
            float diag = length(res);
            float minDim = min(res.x, res.y);
            float side0 = max(diag * 1.34, minDim * 2.38);

            float2 d;
            float3 acc = evalSprite(tex, smp, px, res, t, side0 * 1.00, 0.50, 0.50, 0.035,  0.07, 0.0, 0.94, 160.0,  1.9, d);

            float3 s1 = evalSprite(tex, smp, px, res, t, side0 * 1.02, 0.28, 0.30, 0.075,  0.09, 1.1, 0.92, -35.0, -2.8, d);
            acc = mix(acc, s1, radialFeather(d, 0.68));

            float3 s2 = evalSprite(tex, smp, px, res, t, side0 * 0.98, 0.76, 0.30, 0.075, -0.08, 2.5, 0.94,  75.0,  3.2, d);
            acc = mix(acc, s2, radialFeather(d, 0.62));

            float3 s3 = evalSprite(tex, smp, px, res, t, side0 * 1.00, 0.44, 0.78, 0.080,  0.07, 4.0, 0.94, 205.0, -2.3, d);
            acc = mix(acc, s3, radialFeather(d, 0.58));

            return acc;
        }

        fragment float4 fluidFragment(
            VertexOut in [[stage_in]],
            constant FluidUniforms& u [[buffer(0)]],
            texture2d<float> curTex [[texture(0)]],
            texture2d<float> prevTex [[texture(1)]]
        ) {
            constexpr sampler linSmp(coord::normalized, address::clamp_to_edge, filter::linear);
            float2 px = float2(in.uv.x * u.resolution.x, (1.0 - in.uv.y) * u.resolution.y);
            float3 curCol = evalSprites(curTex, linSmp, px, u.resolution, u.time);
            float3 rgb = (u.blend >= 0.999)
                ? curCol
                : mix(evalSprites(prevTex, linSmp, px, u.resolution, u.time), curCol, u.blend);

            float h1 = fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453);
            float h2 = fract(sin(dot(in.position.xy + float2(1.7, 3.1), float2(39.346, 11.135))) * 24634.6345);
            float dither = (h1 + h2 - 1.0) * (0.45 / 255.0);
            return float4(clamp(rgb + dither, 0.0, 1.0), 1.0);
        }
        """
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
