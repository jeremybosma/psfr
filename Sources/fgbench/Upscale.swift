import CoreGraphics
import CoreVideo
import FGCore
import Foundation
import ImageIO
import Metal
import MetalFX
import MetalPerformanceShaders
import UniformTypeIdentifiers
import VideoToolbox

/// Halves a 1920x1080 picture, scales it back up with each method, and compares with the original (luma PSNR).
/// A stand-in for scaling the 1080p stream to a larger window, where no true picture exists to compare with.
func upscaleBench(image url: URL, evidence: URL?) async throws {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw InterpolatorError.configuration }
    let W = 1920, H = 1080, w = W / 2, h = H / 2
    func bitmap(_ width: Int, _ height: Int, quality: CGInterpolationQuality) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { p in
            let ctx = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            ctx.interpolationQuality = quality
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }
    let truth = bitmap(W, H, quality: .high), low = bitmap(w, h, quality: .high)
    func psnr(_ a: [UInt8]) -> Double {
        var sum = 0.0
        for i in stride(from: 0, to: a.count, by: 4) {
            let ya = 0.0722 * Double(a[i]) + 0.7152 * Double(a[i + 1]) + 0.2126 * Double(a[i + 2])
            let yb = 0.0722 * Double(truth[i]) + 0.7152 * Double(truth[i + 1]) + 0.2126 * Double(truth[i + 2])
            sum += (ya - yb) * (ya - yb)
        }
        return PixelUtil.psnr(mse: sum / Double(a.count / 4))
    }
    func save(_ bytes: [UInt8], _ name: String) {
        guard let evidence else { return }
        // A 480x270 crop from the centre, where differences are visible at full size.
        let cw = 480, ch = 270, x0 = W / 2 - cw / 2, y0 = H / 2 - ch / 2
        var crop = [UInt8](repeating: 0, count: cw * ch * 4)
        for y in 0..<ch { crop.replaceSubrange((y * cw * 4)..<((y + 1) * cw * 4), with: bytes[((y0 + y) * W + x0) * 4..<((y0 + y) * W + x0 + cw) * 4]) }
        let data = Data(crop) as CFData
        guard let provider = CGDataProvider(data: data),
              let im = CGImage(width: cw, height: ch, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: cw * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(evidence.appendingPathComponent("upscale_\(name).png") as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, im, nil); CGImageDestinationFinalize(dest)
    }
    let device = MTLCreateSystemDefaultDevice()!, queue = device.makeCommandQueue()!
    func texture(_ width: Int, _ height: Int, bytes: [UInt8]? = nil, usage: MTLTextureUsage = [.shaderRead, .shaderWrite, .renderTarget]) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = usage
        let t = device.makeTexture(descriptor: d)!
        if let bytes { bytes.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 4) } }
        return t
    }
    func read(_ t: MTLTexture) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: W * H * 4)
        out.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0) }
        return out
    }
    let src = texture(w, h, bytes: low)
    func gpu(_ name: String, _ encode: (MTLCommandBuffer, MTLTexture) -> Void) {
        let dst = texture(W, H)
        var times: [Double] = []
        for _ in 0..<40 {
            let cb = queue.makeCommandBuffer()!
            encode(cb, dst)
            cb.commit(); cb.waitUntilCompleted()
            times.append((cb.gpuEndTime - cb.gpuStartTime) * 1000)
        }
        let out = read(dst)
        save(out, name)
        print(String(format: "%-28@ %.2f dB   GPU %.2f ms median", name as NSString, psnr(out), times.sorted()[times.count / 2]))
    }
    save(truth, "truth")
    let bilinear = MPSImageBilinearScale(device: device), lanczos = MPSImageLanczosScale(device: device)
    gpu("bilinear") { cb, dst in bilinear.encode(commandBuffer: cb, sourceTexture: src, destinationTexture: dst) }
    gpu("lanczos") { cb, dst in lanczos.encode(commandBuffer: cb, sourceTexture: src, destinationTexture: dst) }
    let fx = MTLFXSpatialScalerDescriptor()
    fx.inputWidth = w; fx.inputHeight = h; fx.outputWidth = W; fx.outputHeight = H
    fx.colorTextureFormat = .bgra8Unorm; fx.outputTextureFormat = .bgra8Unorm; fx.colorProcessingMode = .perceptual
    if MTLFXSpatialScalerDescriptor.supportsDevice(device), let scaler = fx.makeSpatialScaler(device: device) {
        gpu("metalfx_spatial") { cb, dst in scaler.colorTexture = src; scaler.outputTexture = dst; scaler.encode(commandBuffer: cb) }
    } else { print("metalfx_spatial unsupported") }

    // VideoToolbox low-latency super resolution works on video pixel buffers, so the picture goes through 4:2:0 on the way in.
    print("VT super resolution supported: \(VTLowLatencySuperResolutionScalerConfiguration.isSupported); scale factors for 960x540: \(VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(frameWidth: w, frameHeight: h)); for 1920x1080: \(VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(frameWidth: W, frameHeight: H))")
    guard VTLowLatencySuperResolutionScalerConfiguration.isSupported,
          VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(frameWidth: w, frameHeight: h).contains(2) else { return }
    let cfg = VTLowLatencySuperResolutionScalerConfiguration(frameWidth: w, frameHeight: h, scaleFactor: 2)
    func buffer(_ attrs: [String: Any]) -> CVPixelBuffer {
        var a = attrs; a[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
        var pool: CVPixelBufferPool?; CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &pool)
        var pb: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool!, &pb); return pb!
    }
    func bgra(_ width: Int, _ height: Int) -> CVPixelBuffer { buffer([kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height, kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]) }
    let lowPB = bgra(w, h)
    CVPixelBufferLockBaseAddress(lowPB, [])
    let bpr = CVPixelBufferGetBytesPerRow(lowPB), base = CVPixelBufferGetBaseAddress(lowPB)!
    low.withUnsafeBytes { p in for y in 0..<h { memcpy(base + y * bpr, p.baseAddress! + y * w * 4, w * 4) } }
    CVPixelBufferUnlockBaseAddress(lowPB, [])
    var transfer: VTPixelTransferSession?
    VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
    let input = buffer(cfg.sourcePixelBufferAttributes)
    VTPixelTransferSessionTransferImage(transfer!, from: lowPB, to: input)
    let processor = VTFrameProcessor()
    try processor.startSession(configuration: cfg)
    var times: [Double] = []
    var output = buffer(cfg.destinationPixelBufferAttributes)
    for i in 0..<30 {
        output = buffer(cfg.destinationPixelBufferAttributes)
        guard let s = VTFrameProcessorFrame(buffer: input, presentationTimeStamp: CMTime(value: Int64(i), timescale: 60)),
              let d = VTFrameProcessorFrame(buffer: output, presentationTimeStamp: CMTime(value: Int64(i), timescale: 60)) else { throw InterpolatorError.configuration }
        let t0 = Clock.now()
        try await processor.process(parameters: VTLowLatencySuperResolutionScalerParameters(sourceFrame: s, destinationFrame: d))
        times.append((Clock.now() - t0) * 1000)
    }
    processor.endSession()
    let back = bgra(W, H)
    VTPixelTransferSessionTransferImage(transfer!, from: output, to: back)
    CVPixelBufferLockBaseAddress(back, .readOnly)
    var out = [UInt8](repeating: 0, count: W * H * 4)
    let bpr2 = CVPixelBufferGetBytesPerRow(back), base2 = CVPixelBufferGetBaseAddress(back)!
    out.withUnsafeMutableBytes { p in for y in 0..<H { memcpy(p.baseAddress! + y * W * 4, base2 + y * bpr2, W * 4) } }
    CVPixelBufferUnlockBaseAddress(back, .readOnly)
    save(out, "vt_super_resolution")
    print(String(format: "%-28@ %.2f dB   %.2f ms median wall time (through 4:2:0)", "vt_super_resolution" as NSString, psnr(out), times.sorted()[times.count / 2]))
}
