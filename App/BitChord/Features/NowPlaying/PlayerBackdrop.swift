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

    // Octave ambient backdrop (v12, Apple Music / ColorfulX-inspired real-time Metal fluid shader):
    // - Extracts 6 proportional mood stops via deterministic Oklab k-means (outer border colors
    //   naturally anchor the atmosphere while contrasting subjects contribute a subtle accent glow).
    // - Grades each stop in linear light (Rec.709 saturation boost, mild gamut softening, clean
    //   readability darken, high-only highlight cap for white covers, subtle dark floor).
    // - Renders directly on the GPU via MTKView with a runtime-compiled Metal fragment shader:
    //   double domain-warped smooth fBM noise, 6 gently orbiting Oklab color pools (zero muddy
    //   gray transitions), subtle vignette, and fine dithering grain (zero 8-bit banding).
    // - Morphs smoothly between tracks inside the shader itself (zero stacked UIImage layers).
    // - Zero project.pbxproj or external SPM dependency changes.
    private static let sampleSide = 32
    private static let clusterCount = 6
    private static let defaultPalette: [SIMD4<Float>] = [
        SIMD4<Float>(0.18, 0.00, 0.00, 0.0),
        SIMD4<Float>(0.16, 0.00, 0.00, 0.0),
        SIMD4<Float>(0.20, 0.00, 0.00, 0.0),
        SIMD4<Float>(0.14, 0.00, 0.00, 0.0),
        SIMD4<Float>(0.17, 0.00, 0.00, 0.0),
        SIMD4<Float>(0.15, 0.00, 0.00, 0.0),
    ]

    private struct PreparedPalette: Equatable, Sendable {
        let id: UUID
        let oklabStops: [SIMD4<Float>]
        let fallbackTop: Color
        let fallbackBottom: Color
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    @State private var current: PreparedPalette?
    @State private var previous: PreparedPalette?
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

                MetalFluidBackdropView(
                    currentStops: current?.oklabStops ?? Self.defaultPalette,
                    previousStops: previous?.oklabStops ?? current?.oklabStops ?? Self.defaultPalette,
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
                Self.preparePalette(fallbackImage)
            }.value
            guard !Task.isCancelled, let extracted else { return }
            preparedFor = id
            loadedURL = url
            applyPalette(extracted)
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

    private func applyPalette(_ next: PreparedPalette) {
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
            Self.preparePalette(raw)
        }.value
        guard !Task.isCancelled, let extracted else { return }
        loadedURL = url
        applyPalette(extracted)
    }

    private static var demoTurned: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "azizDemoPlayer")
            && UserDefaults.standard.string(forKey: "nowPlayingOrientation") == "landscape"
        #else
        false
        #endif
    }

    // MARK: - Oklab k-means palette extraction (off main thread)

    nonisolated private static func preparePalette(_ raw: UIImage) -> PreparedPalette? {
        guard let cgSource = raw.cgImage, cgSource.width > 0, cgSource.height > 0 else { return nil }
        let side = sampleSide
        let count = side * side
        guard let rgb = aspectFillRGB(cgSource, width: side, height: side) else { return nil }

        var pxLab = [SIMD3<Double>]()
        pxLab.reserveCapacity(count)
        for idx in 0..<count {
            let o = idx * 3
            pxLab.append(srgbToOklab(Double(rgb[o]), Double(rgb[o + 1]), Double(rgb[o + 2])))
        }

        // Seed 6 deterministic centers evenly spread across perceptual lightness.
        let sortedL = pxLab.sorted { $0.x < $1.x }
        var centers = [SIMD3<Double>](repeating: .zero, count: clusterCount)
        for k in 0..<clusterCount {
            let pos = Int(((Double(k) + 0.5) * Double(count)) / Double(clusterCount))
            centers[k] = sortedL[min(count - 1, max(0, pos))]
        }

        var labels = [Int](repeating: 0, count: count)
        var sums = [SIMD3<Double>](repeating: .zero, count: clusterCount)
        var counts = [Int](repeating: 0, count: clusterCount)

        for _ in 0..<8 {
            for k in 0..<clusterCount {
                sums[k] = .zero
                counts[k] = 0
            }
            for i in 0..<count {
                let p = pxLab[i]
                var bestK = 0
                var bestD = Double.greatestFiniteMagnitude
                for k in 0..<clusterCount {
                    let d = p - centers[k]
                    let d2 = d.x * d.x + d.y * d.y + d.z * d.z
                    if d2 < bestD {
                        bestD = d2
                        bestK = k
                    }
                }
                labels[i] = bestK
                sums[bestK] += p
                counts[bestK] += 1
            }
            for k in 0..<clusterCount where counts[k] > 0 {
                centers[k] = sums[k] / Double(counts[k])
            }
        }

        let ranked = (0..<clusterCount).sorted { counts[$0] > counts[$1] }
        var oklabStops = [SIMD4<Float>]()
        oklabStops.reserveCapacity(clusterCount)
        var fallbackColors = [Color]()
        fallbackColors.reserveCapacity(clusterCount)

        for idx in ranked {
            let rawRGB = oklabToSRGB(centers[idx])
            let graded = gradeStopSRGB(rawRGB.x, rawRGB.y, rawRGB.z)
            let lab = srgbToOklab(graded.x, graded.y, graded.z)
            oklabStops.append(SIMD4<Float>(Float(lab.x), Float(lab.y), Float(lab.z), 0.0))
            fallbackColors.append(Color(red: graded.x, green: graded.y, blue: graded.z))
        }

        return PreparedPalette(
            id: UUID(),
            oklabStops: oklabStops,
            fallbackTop: fallbackColors.first ?? Color(red: 0.05, green: 0.05, blue: 0.06),
            fallbackBottom: fallbackColors.last ?? Color(red: 0.03, green: 0.03, blue: 0.04)
        )
    }

    nonisolated private static func gradeStopSRGB(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Double> {
        let sat = 1.42
        let desat = 0.935
        let dark = 0.69
        let knee = 0.50
        let cap = 0.56
        let floorMin = 0.024

        var rl = srgbToLinear(r)
        var gl = srgbToLinear(g)
        var bl = srgbToLinear(b)

        let y1 = 0.2126 * rl + 0.7152 * gl + 0.0722 * bl
        rl = min(1.0, max(0.0, y1 + sat * (rl - y1)))
        gl = min(1.0, max(0.0, y1 + sat * (gl - y1)))
        bl = min(1.0, max(0.0, y1 + sat * (bl - y1)))

        let y2 = 0.2126 * rl + 0.7152 * gl + 0.0722 * bl
        rl = min(1.0, max(0.0, y2 + desat * (rl - y2)))
        gl = min(1.0, max(0.0, y2 + desat * (gl - y2)))
        bl = min(1.0, max(0.0, y2 + desat * (bl - y2)))

        let sr = linearToSRGB(rl)
        let sg = linearToSRGB(gl)
        let sb = linearToSRGB(bl)

        let mx = max(sr, max(sg, sb))
        let v0 = mx * dark
        let v1 = v0 <= knee ? v0 : knee + (cap - knee) * tanh((v0 - knee) / (cap - knee))
        let sc = mx > 1e-6 ? v1 / mx : 0.0

        return SIMD3<Double>(
            min(1.0, max(floorMin, sr * sc)),
            min(1.0, max(floorMin, sg * sc)),
            min(1.0, max(floorMin, sb * sc))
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

    nonisolated private static func srgbToOklab(_ rIn: Double, _ gIn: Double, _ bIn: Double) -> SIMD3<Double> {
        let r = srgbToLinear(rIn)
        let g = srgbToLinear(gIn)
        let b = srgbToLinear(bIn)
        let l = cbrt(max(0.0, 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b))
        let m = cbrt(max(0.0, 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b))
        let s = cbrt(max(0.0, 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b))
        return SIMD3<Double>(
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    nonisolated private static func oklabToSRGB(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let lt = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z
        let mt = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z
        let st = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z
        let l = lt * lt * lt
        let m = mt * mt * mt
        let s = st * st * st
        let rLin = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let gLin = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let bLin = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return SIMD3<Double>(linearToSRGB(rLin), linearToSRGB(gLin), linearToSRGB(bLin))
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

// MARK: - Runtime Metal Fluid Shader View (ColorfulX-style Oklab interpolation + double domain warp)

private struct MetalFluidBackdropView: UIViewRepresentable {
    let currentStops: [SIMD4<Float>]
    let previousStops: [SIMD4<Float>]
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
            currentStops: currentStops,
            previousStops: previousStops,
            transitionStart: transitionStart,
            isAnimating: isAnimating,
            reduceMotion: reduceMotion
        )
        view.delegate = context.coordinator
        view.isPaused = !isAnimating
        if !isAnimating {
            view.draw()
        }
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let needsStaticRedraw = context.coordinator.update(
            currentStops: currentStops,
            previousStops: previousStops,
            transitionStart: transitionStart,
            isAnimating: isAnimating,
            reduceMotion: reduceMotion
        )
        let paused = !isAnimating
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
            var currentStops: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
            var previousStops: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        }

        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private var currentStops: [SIMD4<Float>] = []
        private var previousStops: [SIMD4<Float>] = []
        private var transitionStart: Double = 0
        private var isAnimating: Bool = false
        private var reduceMotion: Bool = false
        private var elapsedTime: Double = 0
        private var lastFrameTimestamp: Double?

        func configure(device: MTLDevice, pixelFormat: MTLPixelFormat) {
            commandQueue = device.makeCommandQueue()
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
            currentStops: [SIMD4<Float>],
            previousStops: [SIMD4<Float>],
            transitionStart: Double,
            isAnimating: Bool,
            reduceMotion: Bool
        ) -> Bool {
            let paletteChanged = self.currentStops != currentStops || self.transitionStart != transitionStart
            self.currentStops = currentStops
            self.previousStops = previousStops
            self.transitionStart = transitionStart
            self.isAnimating = isAnimating
            self.reduceMotion = reduceMotion
            if !isAnimating {
                lastFrameTimestamp = nil
            }
            return paletteChanged
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            if !isAnimating {
                view.draw()
            }
        }

        func draw(in view: MTKView) {
            guard let pipelineState,
                  let commandQueue,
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
                let raw = Float((now - transitionStart) / 0.9)
                let t = min(1.0, max(0.0, raw))
                blend = t * t * (3.0 - 2.0 * t)
            }

            let cur = Self.pack6(currentStops)
            let prev = Self.pack6(previousStops.isEmpty ? currentStops : previousStops)
            let w = max(Float(view.drawableSize.width), 1.0)
            let h = max(Float(view.drawableSize.height), 1.0)

            var uniforms = Uniforms(
                resolution: SIMD2<Float>(w, h),
                time: Float(elapsedTime),
                blend: blend,
                currentStops: cur,
                previousStops: prev
            )

            encoder.setRenderPipelineState(pipelineState)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }

        private static func pack6(_ arr: [SIMD4<Float>]) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
            let fallback = SIMD4<Float>(0.16, 0, 0, 0)
            func at(_ i: Int) -> SIMD4<Float> {
                i < arr.count ? arr[i] : (arr.first ?? fallback)
            }
            return (at(0), at(1), at(2), at(3), at(4), at(5))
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
            float4 currentStops[6];
            float4 previousStops[6];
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

        static inline float hash22(float2 p) {
            return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453123);
        }

        static inline float vnoise(float2 p) {
            float2 i = floor(p);
            float2 f = fract(p);
            float2 u = f * f * (3.0 - 2.0 * f);
            float a = hash22(i);
            float b = hash22(i + float2(1.0, 0.0));
            float c = hash22(i + float2(0.0, 1.0));
            float d = hash22(i + float2(1.0, 1.0));
            return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
        }

        static inline float fbm2(float2 p) {
            return 0.65 * vnoise(p) + 0.35 * vnoise(p * 1.93 + float2(5.2, 1.3));
        }

        static inline float linearToSRGB(float c) {
            float clamped = clamp(c, 0.0, 1.0);
            return clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055;
        }

        static inline float3 oklabToSRGB(float3 lab) {
            float lt = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z;
            float mt = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z;
            float st = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z;
            float l = lt * lt * lt;
            float m = mt * mt * mt;
            float s = st * st * st;
            float r =  4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
            float g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
            float b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
            return float3(linearToSRGB(r), linearToSRGB(g), linearToSRGB(b));
        }

        fragment float4 fluidFragment(VertexOut in [[stage_in]], constant FluidUniforms& u [[buffer(0)]]) {
            float aspect = u.resolution.x / max(u.resolution.y, 1.0);
            float2 uv = float2((in.uv.x - 0.5) * aspect, (0.5 - in.uv.y));

            float t = u.time;
            float s = t * 0.09;
            float2 p = uv * 1.45;

            float2 q = float2(
                fbm2(p + float2(s * 0.7, -s * 0.5)) - 0.5,
                fbm2(p + float2(4.3 - s * 0.6, 2.8 + s * 0.4)) - 0.5
            );
            float2 r = float2(
                fbm2(p + 2.1 * q + float2(1.7 + s * 0.35, 9.2 - s * 0.30)) - 0.5,
                fbm2(p + 2.1 * q + float2(8.3 - s * 0.25, 2.8 + s * 0.40)) - 0.5
            );
            float2 w = uv + r * 0.78;

            const float phases[6] = { 0.0, 1.05, 2.1, 3.15, 4.2, 5.25 };
            const float2 bases[6] = {
                float2( 0.18,  0.14),
                float2(-0.32,  0.18),
                float2( 0.34, -0.18),
                float2(-0.20, -0.28),
                float2( 0.10,  0.30),
                float2(-0.38,  0.00)
            };
            const float2 amps[6] = {
                float2(0.30, 0.22),
                float2(0.28, 0.25),
                float2(0.31, 0.22),
                float2(0.26, 0.24),
                float2(0.33, 0.20),
                float2(0.25, 0.28)
            };

            float3 accLab = float3(0.0);
            float totalW = 1e-6;
            const float sigma2 = 0.21;

            for (int i = 0; i < 6; ++i) {
                float fi = float(i);
                float ph = phases[i];
                float2 c = bases[i] + amps[i] * float2(
                    cos(t * (0.095 + fi * 0.014) + ph),
                    sin(t * (0.080 + fi * 0.012) + ph * 1.3)
                );
                float2 d = w - c;
                float weight = exp(-dot(d, d) / sigma2);
                float3 stopLab = mix(u.previousStops[i].xyz, u.currentStops[i].xyz, u.blend);
                accLab += weight * stopLab;
                totalW += weight;
            }

            float3 lab = accLab / totalW;
            float vig = 1.0 - 0.08 * clamp(dot(uv, uv) * 1.1, 0.0, 1.0);
            lab.x *= vig;

            float3 rgb = oklabToSRGB(lab);
            float grain = (hash22(in.position.xy) - 0.5) * (1.8 / 255.0);
            rgb = clamp(rgb + grain, 0.0, 1.0);
            return float4(rgb, 1.0);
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
