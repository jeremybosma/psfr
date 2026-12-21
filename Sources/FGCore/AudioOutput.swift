import AVFoundation
import CoreAudio
import Foundation

typealias AudioRender = (_ frames: Int, _ buffers: UnsafeMutableAudioBufferListPointer) -> Void

/// One connection to the Mac's sound output. It is opened once and replaced when the output changes.
protocol AudioOutput: AnyObject {
    /// Called on any thread when the output may have stopped or another device became the Mac's output.
    var onChange: (() -> Void)? { get set }
    /// True while sound is playing on the device that is the Mac's output now.
    var isCurrent: Bool { get }
    /// Seconds between handing over a sample and hearing it, as the device reports it.
    var latency: Double { get }
    func start(sampleRate: Double, render: @escaping AudioRender) throws
    func stop()
}

struct NoAudioOutput: Error {}

final class EngineOutput: AudioOutput {
    var onChange: (() -> Void)?
    private let engine = AVAudioEngine()
    private var observers: [NSObjectProtocol] = []
    private static let defaultChanged = Notification.Name("PSFRDefaultOutputChanged")

    /// Registered once for the life of the app, because Swift cannot reliably remove a block listener again.
    private static let watchDefault: Void = {
        var address = property(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue(label: "audio.device")) { _, _ in
            NotificationCenter.default.post(name: defaultChanged, object: nil)
        }
    }()

    func start(sampleRate: Double, render: @escaping AudioRender) throws {
        _ = Self.watchDefault
        for (name, object) in [(Notification.Name.AVAudioEngineConfigurationChange, engine as AnyObject?), (Self.defaultChanged, nil)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in self?.onChange?() })
        }
        // Without an output device the engine has no valid format, and connecting to it would raise an exception.
        guard Self.defaultDevice != kAudioObjectUnknown, engine.outputNode.outputFormat(forBus: 0).sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { throw NoAudioOutput() }
        let node = AVAudioSourceNode(format: format) { _, _, count, list -> OSStatus in
            render(Int(count), UnsafeMutableAudioBufferListPointer(list))
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        try engine.start()
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        engine.stop()
    }

    var isCurrent: Bool { engine.isRunning && (device == nil || device == Self.defaultDevice) }

    var latency: Double {
        let id = device ?? Self.defaultDevice
        guard let rate: Float64 = Self.read(id, kAudioDevicePropertyNominalSampleRate, 0), rate > 0 else { return 0 }
        func frames(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Double { Double(Self.read(object, selector, UInt32(0)) ?? 0) }
        var total = frames(id, kAudioDevicePropertyLatency) + frames(id, kAudioDevicePropertySafetyOffset) + frames(id, kAudioDevicePropertyBufferFrameSize)
        if let stream: AudioStreamID = Self.read(id, kAudioDevicePropertyStreams, 0) { total += frames(stream, kAudioStreamPropertyLatency) }
        return total / rate
    }

    private var device: AudioDeviceID? {
        guard let unit = engine.outputNode.audioUnit else { return nil }
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size) == noErr, id != 0 else { return nil }
        return id
    }

    private static var defaultDevice: AudioDeviceID {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioDeviceID(0), scope: kAudioObjectPropertyScopeGlobal) ?? AudioDeviceID(kAudioObjectUnknown)
    }

    private static func property(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Reads one value, or the first one when the property is a list.
    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> T? {
        var address = property(selector, scope), value = initial, size = UInt32(MemoryLayout<T>.size)
        let error = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return error == noErr && size >= UInt32(MemoryLayout<T>.size) ? value : nil
    }
}
