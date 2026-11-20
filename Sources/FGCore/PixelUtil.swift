import CoreVideo
import Foundation
import QuartzCore

public enum Clock {
    /// Host time in seconds; the same base as CADisplayLink and MTLDrawable.presentedTime.
    public static func now() -> Double { CACurrentMediaTime() }
}

public enum PixelUtil {
    public static let nv12: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    public static func makeNV12(width: Int, height: Int, extra: [String: Any] = [:]) -> CVPixelBuffer {
        var attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        for (k, v) in extra { attrs[k] = v }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, nv12, attrs as CFDictionary, &pb)
        let out = pb!
        tagBT709(out)
        return out
    }

    public static func tagBT709(_ pb: CVPixelBuffer) {
        CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
    }

    /// Mean squared error of the luma plane between two same-sized NV12 buffers.
    public static func lumaMSE(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidthOfPlane(a, 0), h = CVPixelBufferGetHeightOfPlane(a, 0)
        let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0)!.assumingMemoryBound(to: UInt8.self)
        let pb = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
        let ra = CVPixelBufferGetBytesPerRowOfPlane(a, 0), rb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        var sum: UInt64 = 0
        for y in 0..<h {
            let la = pa + y * ra, lb = pb + y * rb
            var row: UInt64 = 0
            for x in 0..<w { let d = Int(la[x]) - Int(lb[x]); row &+= UInt64(d * d) }
            sum &+= row
        }
        return Double(sum) / Double(w * h)
    }

    public static func psnr(mse: Double) -> Double { mse <= 0 ? 99 : 10 * log10(255.0 * 255.0 / mse) }

    /// Writes the 50/50 blend of a and b into a new buffer (the naive baseline for interpolation).
    public static func blend(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> CVPixelBuffer {
        let w = CVPixelBufferGetWidth(a), h = CVPixelBufferGetHeight(a)
        let out = makeNV12(width: w, height: h)
        for buf in [a, b] { CVPixelBufferLockBaseAddress(buf, .readOnly) }
        CVPixelBufferLockBaseAddress(out, [])
        for plane in 0..<2 {
            let ph = CVPixelBufferGetHeightOfPlane(a, plane), pw = CVPixelBufferGetWidthOfPlane(a, plane) * (plane == 0 ? 1 : 2)
            let pa = CVPixelBufferGetBaseAddressOfPlane(a, plane)!.assumingMemoryBound(to: UInt8.self)
            let pb = CVPixelBufferGetBaseAddressOfPlane(b, plane)!.assumingMemoryBound(to: UInt8.self)
            let po = CVPixelBufferGetBaseAddressOfPlane(out, plane)!.assumingMemoryBound(to: UInt8.self)
            let ra = CVPixelBufferGetBytesPerRowOfPlane(a, plane), rb = CVPixelBufferGetBytesPerRowOfPlane(b, plane), ro = CVPixelBufferGetBytesPerRowOfPlane(out, plane)
            for y in 0..<ph { for x in 0..<pw { po[y * ro + x] = UInt8((Int(pa[y * ra + x]) + Int(pb[y * rb + x]) + 1) >> 1) } }
        }
        CVPixelBufferUnlockBaseAddress(out, [])
        for buf in [a, b] { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        return out
    }
}
