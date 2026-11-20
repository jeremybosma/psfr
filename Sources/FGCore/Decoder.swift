import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public struct FrameContext {
    /// Position of the frame in the stream, counting frames lost on the network, so index / streamFPS is its media time.
    public var index: Int
    public var streamFPS: Double
    /// Host time at which the encoded frame was handed to the decoder.
    public var arrival: Double
    public var encodedBytes: Int
    public init(index: Int, streamFPS: Double, arrival: Double, encodedBytes: Int) {
        self.index = index; self.streamFPS = streamFPS; self.arrival = arrival; self.encodedBytes = encodedBytes
    }
}

public enum VideoCodec: String, Codable { case h264, hevc }

/// Splits an Annex-B byte stream into NAL units (without start codes).
public func splitNALUnits(_ bytes: UnsafeBufferPointer<UInt8>) -> [Range<Int>] {
    var out: [Range<Int>] = []
    let n = bytes.count
    var i = 0, start = -1
    while i + 2 < n {
        if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
            if start >= 0 {
                var end = i
                while end > start, bytes[end - 1] == 0 { end -= 1 }
                if end > start { out.append(start..<end) }
            }
            start = i + 3
            i += 3
        } else { i += 1 }
    }
    if start >= 0, start < n { out.append(start..<n) }
    return out
}

/// Hardware H.264/HEVC decoder producing IOSurface-backed NV12 frames that Metal and the interpolator share without copies.
public final class VideoDecoder {
    public let codec: VideoCodec
    public var onFrame: ((CVPixelBuffer, FrameContext, _ decodeMs: Double) -> Void)?
    public var onError: ((OSStatus) -> Void)?
    public private(set) var isHardwareAccelerated = false
    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    private var parameterSets: [Data] = []

    public init(codec: VideoCodec) { self.codec = codec }

    deinit { invalidate() }

    public func invalidate() {
        if let s = session { VTDecompressionSessionInvalidate(s) }
        session = nil; format = nil; parameterSets = []
    }

    private func nalType(_ b: UInt8) -> Int { codec == .h264 ? Int(b & 0x1f) : Int((b >> 1) & 0x3f) }

    /// Decodes one access unit. Returns false when the frame could not be submitted, so the caller can request a keyframe.
    @discardableResult
    public func decode(_ bytes: UnsafeBufferPointer<UInt8>, context: FrameContext) -> Bool {
        var params: [Int: Data] = [:]
        var payload = Data(capacity: bytes.count + 16)
        var hasPicture = false
        for r in splitNALUnits(bytes) {
            let t = nalType(bytes[r.lowerBound])
            let isParam = codec == .h264 ? (t == 7 || t == 8) : (t == 32 || t == 33 || t == 34)
            let isDelimiter = codec == .h264 ? t == 9 : t == 35
            if isParam { params[t] = Data(UnsafeBufferPointer(rebasing: bytes[r])); continue }
            if isDelimiter { continue }
            if codec == .h264 ? (t == 1 || t == 5) : t < 32 { hasPicture = true }
            var len = UInt32(r.count).bigEndian
            withUnsafeBytes(of: &len) { payload.append(contentsOf: $0) }
            payload.append(UnsafeBufferPointer(rebasing: bytes[r]))
        }
        let wanted = codec == .h264 ? [7, 8] : [32, 33, 34]
        if wanted.allSatisfy({ params[$0] != nil }) {
            let sets = wanted.map { params[$0]! }
            if sets != parameterSets { guard configure(sets) else { return false } }
        }
        guard hasPicture else { return true }
        guard let session, let format else { return false }
        var block: CMBlockBuffer?
        let size = payload.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: 0, blockBufferOut: &block) == noErr, let block else { return false }
        _ = payload.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }
        var sample: CMSampleBuffer?
        var sampleSize = size
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &sample) == noErr, let sample else { return false }
        let t0 = Clock.now()
        var ok = true
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { [weak self] status, _, image, _, _ in
            guard status == noErr, let image else { ok = false; self?.onError?(status); return }
            self?.onFrame?(image, context, (Clock.now() - t0) * 1000)
        }
        if status != noErr { onError?(status); return false }
        return ok
    }

    private func configure(_ sets: [Data]) -> Bool {
        invalidate()
        var fmt: CMVideoFormatDescription?
        let status: OSStatus = withPointers(sets) { pointers, sizes in
            codec == .h264
                ? CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &fmt)
                : CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &fmt)
        }
        guard status == noErr, let fmt else { onError?(status); return false }
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: PixelUtil.nv12,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        let spec: [String: Any] = [kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder as String: true]
        var s: VTDecompressionSession?
        let created = VTDecompressionSessionCreate(allocator: nil, formatDescription: fmt, decoderSpecification: spec as CFDictionary, imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &s)
        guard created == noErr, let s else { onError?(created); return false }
        VTSessionSetProperty(s, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        var hw: CFTypeRef?
        if VTSessionCopyProperty(s, key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, allocator: nil, valueOut: &hw) == noErr {
            isHardwareAccelerated = (hw as? Bool) ?? false
        }
        session = s; format = fmt; parameterSets = sets
        return true
    }

    private func withPointers<T>(_ sets: [Data], _ body: (UnsafePointer<UnsafePointer<UInt8>>, UnsafePointer<Int>) -> T) -> T {
        let copies = sets.map { d -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: d.count)
            d.copyBytes(to: p, count: d.count)
            return p
        }
        defer { copies.forEach { $0.deallocate() } }
        let pointers = copies.map { UnsafePointer($0) }
        let sizes = sets.map { $0.count }
        return pointers.withUnsafeBufferPointer { pp in sizes.withUnsafeBufferPointer { sp in body(pp.baseAddress!, sp.baseAddress!) } }
    }
}
