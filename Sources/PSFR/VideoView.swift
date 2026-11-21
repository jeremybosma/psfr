import AppKit
import CoreVideo
import FGCore
import Metal
import MetalPerformanceShaders
import QuartzCore
import SwiftUI

/// Draws the pipeline's frames with Metal. Each display refresh it asks the pipeline which frame is due,
/// and it records when the display actually showed each frame, which is the only timing reported as "presented".
final class TimeBox: @unchecked Sendable { var value = 0.0 }

/// Presentation timing, adjustable while running so each setting can be measured on the same stream.
enum PresentTuning {
    /// How many refreshes after the display link's target the frame is aimed at.
    nonisolated(unsafe) static var ahead = 2.0
    /// How long before the aimed refresh the drawable is handed over, in refreshes. 0 presents immediately.
    nonisolated(unsafe) static var handover = 1.3
    /// How long after the display link fires the frame is chosen and committed, in refreshes. Later is fresher but risks missing the compositor's deadline.
    /// Measured here: the compositor needs a frame about 19 ms before the refresh it is shown on, and the display link fires 25 ms
    /// before it, so choosing half a refresh later shows a fresher frame with nothing else changed. Past 0.6 frames start to miss.
    nonisolated(unsafe) static var chooseAfter = 0.5
    /// Misses seen since the last adjustment; a few of them move the choice earlier for the rest of the session.
    nonisolated(unsafe) static var misses = 0, presented = 0
    /// Lanczos resampling when the picture is drawn larger than the stream, instead of the sampler's bilinear filter.
    nonisolated(unsafe) static var sharpScaling = true
}

final class VideoView: NSView {
    private let pipeline: FramePipeline
    private let device: MTLDevice
    private let commands: MTLCommandQueue
    private var state: MTLRenderPipelineState!
    private var copyState: MTLRenderPipelineState!
    private lazy var lanczos = MPSImageLanczosScale(device: device)
    private var rgbTexture: MTLTexture?, scaledTexture: MTLTexture?

    private func scratch(_ existing: MTLTexture?, _ width: Int, _ height: Int, _ usage: MTLTextureUsage) -> MTLTexture? {
        if let e = existing, e.width == width, e.height == height { return e }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = usage; d.storageMode = .private
        return device.makeTexture(descriptor: d)
    }
    private var cache: CVMetalTextureCache?
    private let metalLayer = CAMetalLayer()
    private var link: CADisplayLink?
    var active = false { didSet { link?.isPaused = !active } }
    private var renderThread: Thread?
    private var lastBuffer: CVPixelBuffer?
    private var needsRedraw = false
    private var lastTarget = 0.0
    private var refreshInterval = 1.0 / 60

    init(pipeline: FramePipeline) {
        self.pipeline = pipeline
        device = MTLCreateSystemDefaultDevice()!
        commands = device.makeCommandQueue()!
        super.init(frame: .zero)
        wantsLayer = true
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.itur_709)
        metalLayer.backgroundColor = NSColor.black.cgColor
        metalLayer.maximumDrawableCount = 3
        metalLayer.displaySyncEnabled = true
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        let library = try! device.makeLibrary(source: Self.shader, options: nil)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "vertexMain")
        d.fragmentFunction = library.makeFunction(name: "fragmentMain")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        state = try! device.makeRenderPipelineState(descriptor: d)
        d.fragmentFunction = library.makeFunction(name: "fragmentCopy")
        copyState = try! device.makeRenderPipelineState(descriptor: d)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { metalLayer }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        renderThread?.cancel()
        guard window != nil else { return }
        resizeDrawable()
        // The display link runs on its own thread so interface work on the main thread can never delay a frame.
        // (CAMetalDisplayLink was measured here at a fixed 41.6 ms lead before display, so drawables are requested directly instead.)
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        let hz = Float(window?.screen?.maximumFramesPerSecond ?? 60)
        l.preferredFrameRateRange = CAFrameRateRange(minimum: hz, maximum: hz, preferred: hz)
        l.isPaused = !active
        link = l
        let t = Thread {
            l.add(to: .current, forMode: .default)
            while !Thread.current.isCancelled { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        t.name = "video.present"
        t.qualityOfService = .userInteractive
        renderThread = t
        t.start()
    }

    override func layout() { super.layout(); resizeDrawable() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resizeDrawable() }

    private func resizeDrawable() {
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size; needsRedraw = true }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let delta = link.targetTimestamp - lastTarget
        lastTarget = link.targetTimestamp
        // Measured on this Mac: a drawable timed for the refresh after the link's target is shown one refresh after that, on every frame.
        // Aiming two refreshes out gives exact 16.7 ms spacing; aiming closer made frames land one refresh late at random.
        let target = link.targetTimestamp + PresentTuning.ahead * refreshInterval
        if delta > 1.0 / 400, delta < 1.0 / 20 {
            // Callbacks can skip a refresh; the shortest recent spacing is the display's real interval.
            refreshInterval = delta < refreshInterval * 1.2 ? delta : refreshInterval * 0.999 + delta * 0.001
        }
        let interval = refreshInterval
        pipeline.stats.update { $0.displayRefreshHz = 1 / interval; $0.presentChooseAfter = PresentTuning.chooseAfter; $0.scaling = PresentTuning.sharpScaling ? "lanczos" : "standard" }
        pipeline.stats.sample("tick", ms: delta * 1000)
        if PresentTuning.chooseAfter > 0 {
            let wait = link.targetTimestamp - (1 - PresentTuning.chooseAfter) * interval - Clock.now()
            if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
        }
        pipeline.setPresentLead(target - Clock.now())
        let frame = pipeline.dequeue(vsync: target, refreshInterval: interval)
        if let frame { lastBuffer = frame.buffer }
        guard frame != nil || needsRedraw, let buffer = lastBuffer else { return }
        needsRedraw = false
        guard let drawable = metalLayer.nextDrawable() else { return }
        draw(buffer, frame: frame, drawable: drawable, target: target)
    }

    private func texture(_ pb: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        guard let cache else { return nil }
        var out: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, format, CVPixelBufferGetWidthOfPlane(pb, plane), CVPixelBufferGetHeightOfPlane(pb, plane), plane, &out)
        return out
    }

    private func draw(_ pb: CVPixelBuffer, frame: ScheduledFrame?, drawable: CAMetalDrawable, target: Double) {
        guard let luma = texture(pb, plane: 0, format: .r8Unorm), let chroma = texture(pb, plane: 1, format: .rg8Unorm),
              let lt = CVMetalTextureGetTexture(luma), let ct = CVMetalTextureGetTexture(chroma),
              let cb = commands.makeCommandBuffer() else { return }
        let dw = Double(drawable.texture.width), dh = Double(drawable.texture.height)
        let sw = Double(CVPixelBufferGetWidth(pb)), sh = Double(CVPixelBufferGetHeight(pb))
        let fit = min(dw / sw, dh / sh)
        var scale = SIMD2<Float>(Float(sw * fit / dw), Float(sh * fit / dh))
        // Drawn larger than the stream: convert to RGB at stream size, resample with Lanczos to the exact size on screen, then copy.
        var resampled: MTLTexture?
        if PresentTuning.sharpScaling, fit > 1.02 {
            rgbTexture = scratch(rgbTexture, Int(sw), Int(sh), [.renderTarget, .shaderRead])
            scaledTexture = scratch(scaledTexture, Int((sw * fit).rounded()), Int((sh * fit).rounded()), [.shaderWrite, .shaderRead])
            if let rgb = rgbTexture, let out = scaledTexture {
                let first = MTLRenderPassDescriptor()
                first.colorAttachments[0].texture = rgb
                first.colorAttachments[0].loadAction = .dontCare
                first.colorAttachments[0].storeAction = .store
                if let enc = cb.makeRenderCommandEncoder(descriptor: first) {
                    var one = SIMD2<Float>(1, 1)
                    enc.setRenderPipelineState(state)
                    enc.setVertexBytes(&one, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
                    enc.setFragmentTexture(lt, index: 0)
                    enc.setFragmentTexture(ct, index: 1)
                    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                    enc.endEncoding()
                    lanczos.encode(commandBuffer: cb, sourceTexture: rgb, destinationTexture: out)
                    resampled = out
                }
            }
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        // Fit the picture inside the drawable, keeping its aspect ratio.
        enc.setRenderPipelineState(resampled == nil ? state : copyState)
        enc.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
        enc.setFragmentTexture(resampled ?? lt, index: 0)
        enc.setFragmentTexture(ct, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        let committed = TimeBox()
        if let frame {
            let stats = pipeline.stats, probe = pipeline.probe
            drawable.addPresentedHandler { d in
                guard d.presentedTime > 0 else { return }
                probe.shown(arrival: frame.arrival, at: d.presentedTime)
                stats.presented(at: d.presentedTime, generated: frame.generated, arrival: frame.arrival)
                stats.sample("commitToGlass", ms: (d.presentedTime - committed.value) * 1000)
                let error = d.presentedTime - target
                PresentTuning.presented += 1
                if error > 0.004 { PresentTuning.misses += 1 }
                if PresentTuning.presented >= 600 {
                    // More than 1% shown a refresh late means the deadline is tighter than assumed (load, another display).
                    if PresentTuning.misses > 6, PresentTuning.chooseAfter > 0 { PresentTuning.chooseAfter = max(0, PresentTuning.chooseAfter - 0.1) }
                    PresentTuning.misses = 0; PresentTuning.presented = 0
                }
                stats.sample("presentError", ms: error * 1000)

            }
            stats.submitted(at: Clock.now(), generated: frame.generated)
        }
        let stats = pipeline.stats
        cb.addCompletedHandler { done in
            _ = (luma, chroma, pb)
            stats.sample("gpuRender", ms: (done.gpuEndTime - done.gpuStartTime) * 1000)
            stats.sample("commitToGpuDone", ms: (done.gpuEndTime - committed.value) * 1000)
        }
        committed.value = Clock.now()
        if PresentTuning.handover > 0 { cb.present(drawable, atTime: target - PresentTuning.handover * refreshInterval) } else { cb.present(drawable) }
        cb.commit()
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct VOut { float4 position [[position]]; float2 uv; };
    vertex VOut vertexMain(uint vid [[vertex_id]], constant float2 &scale [[buffer(0)]]) {
        float2 p = float2(vid & 1 ? 1.0 : -1.0, vid & 2 ? -1.0 : 1.0);
        VOut o;
        o.position = float4(p * scale, 0, 1);
        o.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
        return o;
    }
    // BT.709 video-range YCbCr to RGB.
    fragment float4 fragmentMain(VOut in [[stage_in]], texture2d<float> luma [[texture(0)]], texture2d<float> chroma [[texture(1)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float y = (luma.sample(s, in.uv).r - 16.0 / 255.0) * (255.0 / 219.0);
        float2 c = (chroma.sample(s, in.uv).rg - 128.0 / 255.0) * (255.0 / 224.0);
        float3 rgb = float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
        return float4(saturate(rgb), 1);
    }
    fragment float4 fragmentCopy(VOut in [[stage_in]], texture2d<float> image [[texture(0)]]) {
        constexpr sampler s(filter::nearest, address::clamp_to_edge);
        return float4(image.sample(s, in.uv).rgb, 1);
    }
    """
}

struct VideoSurface: NSViewRepresentable {
    let pipeline: FramePipeline
    /// False while nothing is streaming, so the display link does not wake the process on every refresh.
    let active: Bool
    func makeNSView(context: Context) -> VideoView { let v = VideoView(pipeline: pipeline); v.active = active; return v }
    func updateNSView(_ nsView: VideoView, context: Context) { nsView.active = active }
}
