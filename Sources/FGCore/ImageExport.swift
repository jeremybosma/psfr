import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageExport {
    private static let context = CIContext()

    public static func cgImage(_ pb: CVPixelBuffer) -> CGImage? {
        let image = CIImage(cvPixelBuffer: pb)
        return context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    @discardableResult
    public static func writePNG(_ pb: CVPixelBuffer, to url: URL) -> Bool {
        guard let cg = cgImage(pb) else { return false }
        return writePNG(cg, to: url)
    }

    /// A region of the frame point-sampled to a small RGB grid (3 bytes per sample, rows top to bottom), for scripts that steer from the picture.
    /// Reads the decoder's NV12 buffer directly, so polling it many times a second does not load the GPU.
    public static func rgbGrid(_ pb: CVPixelBuffer, rect: CGRect, width: Int, height: Int) -> Data? {
        let format = CVPixelBufferGetPixelFormatType(pb)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0)?.assumingMemoryBound(to: UInt8.self),
              let cBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0), cStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
        let full = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        var out = Data(capacity: width * height * 3)
        for j in 0..<height {
            let sy = min(h - 1, max(0, Int(rect.minY + (Double(j) + 0.5) * rect.height / Double(height))))
            for i in 0..<width {
                let sx = min(w - 1, max(0, Int(rect.minX + (Double(i) + 0.5) * rect.width / Double(width))))
                let luma = Double(yBase[sy * yStride + sx]), c = (sy / 2) * cStride + (sx / 2) * 2
                let cb = Double(cBase[c]) - 128, cr = Double(cBase[c + 1]) - 128
                let y = full ? luma : 1.164 * (luma - 16), k = full ? 1.0 : 1.138
                for v in [y + 1.5748 * k * cr, y - 0.1873 * k * cb - 0.4681 * k * cr, y + 1.8556 * k * cb] { out.append(UInt8(max(0, min(255, v)))) }
            }
        }
        return out
    }

    @discardableResult
    public static func writePNG(_ cg: CGImage, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, cg, nil)
        return CGImageDestinationFinalize(dest)
    }

    /// Places images side by side, optionally cropping each to the same region first.
    public static func sideBySide(_ buffers: [CVPixelBuffer], crop: CGRect? = nil) -> CGImage? {
        let images = buffers.compactMap { cgImage($0) }.compactMap { crop == nil ? $0 : $0.cropping(to: crop!) }
        guard let first = images.first else { return nil }
        let w = first.width, h = first.height, gap = 8
        guard let ctx = CGContext(data: nil, width: w * images.count + gap * (images.count - 1), height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (i, im) in images.enumerated() { ctx.draw(im, in: CGRect(x: i * (w + gap), y: 0, width: w, height: h)) }
        return ctx.makeImage()
    }
}
