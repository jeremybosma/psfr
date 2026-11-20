import Foundation
import VideoToolbox
import CoreVideo

func fourcc(_ v: UInt32) -> String {
    let b = [UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]
    return b.allSatisfy { $0 >= 32 && $0 < 127 } ? String(bytes: b, encoding: .ascii)! : String(v)
}
print("LLFI supported:", VTLowLatencyFrameInterpolationConfiguration.isSupported)
print("LLSR supported:", VTLowLatencySuperResolutionScalerConfiguration.isSupported)
print("FRC supported:", VTFrameRateConversionConfiguration.isSupported)
if #available(macOS 27.0, *) {
    for s in [1, 2] {
        print("scale", s, "maxDim", VTLowLatencyFrameInterpolationConfiguration.maximumDimension(forSpatialScaleFactor: s), "maxPixels", VTLowLatencyFrameInterpolationConfiguration.maximumPixelCount(forSpatialScaleFactor: s))
    }
}
func makeBuffer(_ w: Int, _ h: Int, _ fmt: OSType, _ attrs: [String: Any], shift: Int) -> CVPixelBuffer {
    var a = attrs
    a[kCVPixelBufferWidthKey as String] = w
    a[kCVPixelBufferHeightKey as String] = h
    a[kCVPixelBufferPixelFormatTypeKey as String] = fmt
    a[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, fmt, a as CFDictionary, &pb)
    let p = pb!
    CVPixelBufferLockBaseAddress(p, [])
    for plane in 0..<max(1, CVPixelBufferGetPlaneCount(p)) {
        let base = CVPixelBufferGetPlaneCount(p) > 0 ? CVPixelBufferGetBaseAddressOfPlane(p, plane)! : CVPixelBufferGetBaseAddress(p)!
        let bpr = CVPixelBufferGetPlaneCount(p) > 0 ? CVPixelBufferGetBytesPerRowOfPlane(p, plane) : CVPixelBufferGetBytesPerRow(p)
        let ph = CVPixelBufferGetPlaneCount(p) > 0 ? CVPixelBufferGetHeightOfPlane(p, plane) : h
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<ph { for x in 0..<bpr { ptr[y * bpr + x] = plane == 0 ? UInt8(truncatingIfNeeded: ((x + shift) / 16 + y / 16) % 2 == 0 ? 200 : 40) : 128 } }
    }
    CVPixelBufferUnlockBaseAddress(p, [])
    return p
}
let sizes: [(Int, Int)] = [(1920, 1080), (1280, 720), (960, 540), (2560, 1440), (3840, 2160)]
for (w, h) in sizes {
    for n in [1, 3] {
        guard let cfg = VTLowLatencyFrameInterpolationConfiguration(frameWidth: w, frameHeight: h, numberOfInterpolatedFrames: n) else { print(w, h, "n=\(n)", "config nil"); continue }
        let fmts = cfg.supportedPixelFormats
        if n == 1 { print(w, h, "formats:", fmts.map { fourcc($0) }, "\n  src attrs:", cfg.sourcePixelBufferAttributes, "\n  dst attrs:", cfg.destinationPixelBufferAttributes) }
        let proc = VTFrameProcessor()
        let t0 = CFAbsoluteTimeGetCurrent()
        do { try proc.startSession(configuration: cfg) } catch { print(w, h, "n=\(n)", "start failed:", error); continue }
        let tStart = CFAbsoluteTimeGetCurrent() - t0
        let fmt = fmts.contains(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : fmts[0]
        var times: [Double] = []
        var prev = makeBuffer(w, h, fmt, cfg.sourcePixelBufferAttributes, shift: 0)
        var failed = false
        for i in 1...40 {
            let cur = makeBuffer(w, h, fmt, cfg.sourcePixelBufferAttributes, shift: i * 6)
            let phases: [Float] = n == 1 ? [0.5] : [0.25, 0.5, 0.75]
            let dsts = phases.map { _ in VTFrameProcessorFrame(buffer: makeBuffer(w, h, fmt, cfg.destinationPixelBufferAttributes, shift: 0), presentationTimeStamp: CMTime(value: CMTimeValue(i * 2 - 1), timescale: 60))! }
            let src = VTFrameProcessorFrame(buffer: cur, presentationTimeStamp: CMTime(value: CMTimeValue(i * 2), timescale: 60))!
            let prv = VTFrameProcessorFrame(buffer: prev, presentationTimeStamp: CMTime(value: CMTimeValue(i * 2 - 2), timescale: 60))!
            guard let params = VTLowLatencyFrameInterpolationParameters(sourceFrame: src, previousFrame: prv, interpolationPhase: phases, destinationFrames: dsts) else { print("params nil"); failed = true; break }
            let t = CFAbsoluteTimeGetCurrent()
            do { for try await _ in proc.process(parameters: params) {} } catch { print(w, h, "n=\(n)", "process failed:", error); failed = true; break }
            times.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
            prev = cur
        }
        proc.endSession()
        if failed || times.isEmpty { continue }
        let s = times.dropFirst(5).sorted()
        print(String(format: "%dx%d n=%d fmt=%@ start=%.0fms process median=%.2fms p95=%.2fms max=%.2fms", w, h, n, fourcc(fmt), tStart * 1000, s[s.count / 2], s[Int(Double(s.count) * 0.95)], s.last!))
    }
}
