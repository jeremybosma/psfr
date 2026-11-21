import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public enum InterpolatorError: Error { case unsupported, configuration, bufferAllocation, noOutput }

/// Generates the frame halfway between two decoded frames with Apple's low-latency
/// frame interpolation processor. Inference may run below the source resolution;
/// the generated frame is then scaled back up and that reduction is reported, never hidden.
public final class VTInterpolator {
    public let width: Int, height: Int
    public let inferenceWidth: Int, inferenceHeight: Int
    public static var isSupported: Bool { VTLowLatencyFrameInterpolationConfiguration.isSupported }
    public static var maximumPixelCount: Int { VTLowLatencyFrameInterpolationConfiguration.maximumPixelCount(forSpatialScaleFactor: 1) ?? 0 }
    public static var maximumDimension: Int { VTLowLatencyFrameInterpolationConfiguration.maximumDimension(forSpatialScaleFactor: 1) ?? 0 }

    private let processor = VTFrameProcessor()
    private let config: VTLowLatencyFrameInterpolationConfiguration
    private var sourcePool: CVPixelBufferPool?
    private var destinationPool: CVPixelBufferPool?
    private var outputPool: CVPixelBufferPool?
    private var transfer: VTPixelTransferSession?
    private var conformedCache: (source: CVPixelBuffer, conformed: CVPixelBuffer)?
    private var counter: Int64 = 0
    private let needsExtendedPixels: Bool
    /// Milliseconds the last call spent preparing inputs and inside the model.
    public private(set) var lastConformMs = 0.0, lastProcessMs = 0.0
    public var copiesInputs: Bool { needsExtendedPixels || inferenceWidth != width || inferenceHeight != height }

    /// - Parameter inferenceScale: 1 runs at source size; 0.5...1 reduces the size the model sees.
    public init(width: Int, height: Int, inferenceScale: Double = 1, frames: Int = 1) throws {
        guard Self.isSupported else { throw InterpolatorError.unsupported }
        self.width = width; self.height = height
        var iw = width, ih = height
        var scale = min(1, max(0.25, inferenceScale))
        let maxPixels = Self.maximumPixelCount, maxDim = Self.maximumDimension
        if maxPixels > 0, Double(width * height) * scale * scale > Double(maxPixels) { scale = (Double(maxPixels) / Double(width * height)).squareRoot() }
        if maxDim > 0, Double(max(width, height)) * scale > Double(maxDim) { scale = Double(maxDim) / Double(max(width, height)) }
        if scale < 0.999 {
            iw = max(64, Int((Double(width) * scale / 16).rounded()) * 16)
            ih = max(64, Int((Double(height) * scale / 2).rounded()) * 2)
        }
        inferenceWidth = iw; inferenceHeight = ih
        guard let cfg = VTLowLatencyFrameInterpolationConfiguration(frameWidth: iw, frameHeight: ih, numberOfInterpolatedFrames: frames) else { throw InterpolatorError.configuration }
        config = cfg
        let src = cfg.sourcePixelBufferAttributes
        needsExtendedPixels = ["ExtendedPixelsBottom", "ExtendedPixelsRight", "ExtendedPixelsTop", "ExtendedPixelsLeft"].contains { (src[$0] as? Int ?? 0) > 0 }
        sourcePool = Self.makePool(src)
        destinationPool = Self.makePool(cfg.destinationPixelBufferAttributes)
        if iw != width || ih != height {
            outputPool = Self.makePool([
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: PixelUtil.nv12,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ])
        }
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
        if let t = transfer { VTSessionSetProperty(t, key: kVTPixelTransferPropertyKey_RealTime, value: kCFBooleanTrue) }
        try processor.startSession(configuration: cfg)
    }

    deinit { processor.endSession() }

    private static func makePool(_ attrs: [String: Any]) -> CVPixelBufferPool? {
        var a = attrs
        a[kCVPixelBufferMetalCompatibilityKey as String] = true
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &pool)
        return pool
    }

    private func take(_ pool: CVPixelBufferPool?) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let out = pb else { throw InterpolatorError.bufferAllocation }
        return out
    }

    /// Returns a buffer the processor accepts: the source itself when it already matches, else a scaled or padded copy.
    private func conform(_ pb: CVPixelBuffer) throws -> CVPixelBuffer {
        let matches = CVPixelBufferGetWidth(pb) == inferenceWidth && CVPixelBufferGetHeight(pb) == inferenceHeight
            && CVPixelBufferGetPixelFormatType(pb) == PixelUtil.nv12 && !needsExtendedPixels
        if matches { return pb }
        if let c = conformedCache, c.source === pb { return c.conformed }
        let out = try take(sourcePool)
        guard let t = transfer, VTPixelTransferSessionTransferImage(t, from: pb, to: out) == noErr else { throw InterpolatorError.bufferAllocation }
        return out
    }

    public func resetHistory() { conformedCache = nil }

    public func interpolate(previous: CVPixelBuffer, current: CVPixelBuffer, phase: Float = 0.5) async throws -> CVPixelBuffer {
        try await interpolate(previous: previous, current: current, phases: [phase])[0]
    }

    /// One generated frame per phase, in order. The engine must have been created for that many frames.
    public func interpolate(previous: CVPixelBuffer, current: CVPixelBuffer, phases: [Float]) async throws -> [CVPixelBuffer] {
        let t0 = Clock.now()
        let prev = try conform(previous)
        let cur = try conform(current)
        conformedCache = (current, cur)
        let dsts = try phases.map { _ in try take(destinationPool) }
        let t1 = Clock.now()
        defer { lastConformMs = (t1 - t0) * 1000; lastProcessMs = (Clock.now() - t1) * 1000 }
        counter += 16
        let outs = zip(dsts, phases).compactMap { VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: CMTime(value: counter - 16 + Int64(($1 * 16).rounded()), timescale: 960)) }
        guard outs.count == phases.count,
              let src = VTFrameProcessorFrame(buffer: cur, presentationTimeStamp: CMTime(value: counter, timescale: 960)),
              let prv = VTFrameProcessorFrame(buffer: prev, presentationTimeStamp: CMTime(value: counter - 16, timescale: 960)),
              let params = VTLowLatencyFrameInterpolationParameters(sourceFrame: src, previousFrame: prv, interpolationPhase: phases, destinationFrames: outs)
        else { throw InterpolatorError.configuration }
        for try await _ in processor.process(parameters: params) {}
        guard inferenceWidth != width || inferenceHeight != height else {
            dsts.forEach(PixelUtil.tagBT709)
            return dsts
        }
        return try dsts.map { dst in
            let full = try take(outputPool)
            guard let t = transfer, VTPixelTransferSessionTransferImage(t, from: dst, to: full) == noErr else { throw InterpolatorError.noOutput }
            PixelUtil.tagBT709(full)
            return full
        }
    }
}
