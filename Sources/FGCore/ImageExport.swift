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
