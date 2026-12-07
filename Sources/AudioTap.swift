import AudioToolbox
import CoreAudio
import Foundation

/// Captures everything the Mac plays (Core Audio process tap, macOS 14.2+) and hands out mono Float32.
/// macOS asks once for "System Audio Recording" the first time it starts.
final class SystemAudioTap {
    enum TapError: LocalizedError {
        case status(String, OSStatus)
        var errorDescription: String? {
            switch self {
            case let .status(step, code): return "\(step): OSStatus \(code)"
            }
        }
    }

    /// mono samples, frame count, sample rate, host time (seconds) of the end of the buffer
    var onSamples: ((UnsafePointer<Float>, Int, Double) -> Void)?
    /// Called on the main queue when the default output device changes (tap is restarted by the owner).
    var onOutputChange: (() -> Void)?

    private(set) var running = false
    private(set) var sampleRate = 48000.0
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "thrum.audio", qos: .userInteractive)
    private var mono = [Float](repeating: 0, count: 4096)
    private var listening = false

    /// `mute`: silence the Mac's own output while the tap runs (the trackpad-speaker mode).
    func start(mute: Bool = false) throws {
        guard !running else { return }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.muteBehavior = mute ? .mutedWhenTapped : .unmuted
        description.isPrivate = true
        description.name = "Thrum"

        var tap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(description, &tap)
        guard err == noErr else { throw TapError.status("AudioHardwareCreateProcessTap", err) }
        tapID = tap

        do {
            let outputUID = try Self.deviceUID(Self.defaultOutputDevice())
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Thrum Tap",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                                   kAudioSubTapUIDKey: description.uuid.uuidString]],
            ]
            var aggregateDevice = AudioObjectID(kAudioObjectUnknown)
            err = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateDevice)
            guard err == noErr else { throw TapError.status("AudioHardwareCreateAggregateDevice", err) }
            aggregateID = aggregateDevice

            var format = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            if AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format) == noErr, format.mSampleRate > 0 {
                sampleRate = format.mSampleRate
            }

            err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, inputTime, _, _ in
                self?.consume(input, time: inputTime.pointee)
            }
            guard err == noErr, procID != nil else { throw TapError.status("AudioDeviceCreateIOProcIDWithBlock", err) }
            err = AudioDeviceStart(aggregateID, procID)
            guard err == noErr else { throw TapError.status("AudioDeviceStart", err) }
        } catch {
            stop()
            throw error
        }
        running = true
        listenForOutputChanges()
        Log.write("audio: tap running at \(Int(sampleRate)) Hz")
    }

    func stop() {
        if let proc = procID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, proc)
            AudioDeviceDestroyIOProcID(aggregateID, proc)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        if running { Log.write("audio: tap stopped") }
        running = false
    }

    private func consume(_ list: UnsafePointer<AudioBufferList>, time: AudioTimeStamp) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard buffers.count > 0, let firstData = buffers[0].mData else { return }
        let channels = max(1, Int(buffers[0].mNumberChannels))
        let interleaved = buffers.count == 1
        let frames = Int(buffers[0].mDataByteSize) / (MemoryLayout<Float>.size * (interleaved ? channels : 1))
        guard frames > 0 else { return }
        if mono.count < frames { mono = [Float](repeating: 0, count: frames) }
        mono.withUnsafeMutableBufferPointer { out in
            if interleaved {
                let p = firstData.assumingMemoryBound(to: Float.self)
                let scale = 1 / Float(channels)
                for i in 0..<frames {
                    var sum: Float = 0
                    for c in 0..<channels { sum += p[i * channels + c] }
                    out[i] = sum * scale
                }
            } else {
                for i in 0..<frames { out[i] = 0 }
                var used = 0
                for buffer in buffers {
                    guard let data = buffer.mData else { continue }
                    let p = data.assumingMemoryBound(to: Float.self)
                    for i in 0..<frames { out[i] += p[i] }
                    used += 1
                }
                let scale = 1 / Float(max(used, 1))
                for i in 0..<frames { out[i] *= scale }
            }
            onSamples?(out.baseAddress!, frames, sampleRate)
        }
    }

    private func listenForOutputChanges() {
        guard !listening else { return }
        listening = true
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main) { [weak self] _, _ in
            Log.write("audio: default output changed")
            self?.onOutputChange?()
        }
    }

    // MARK: device helpers

    static func defaultOutputDevice() throws -> AudioDeviceID {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let err = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard err == noErr, device != kAudioObjectUnknown else { throw TapError.status("default output device", err) }
        return device
    }

    static func deviceUID(_ device: AudioDeviceID) throws -> String {
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let err = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid)
        guard err == noErr, let value = uid?.takeRetainedValue() else { throw TapError.status("device UID", err) }
        return value as String
    }

    private static func uint32(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector,
                               scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> UInt32? {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// How long a sample takes from the mixer to the speaker/headphones on the current output, seconds.
    static func outputLatency() -> (seconds: Double, name: String) {
        guard let device = try? defaultOutputDevice() else { return (0.02, "?") }
        var rate = 48000.0
        var size = UInt32(MemoryLayout<Double>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate)
        var frames = Double(uint32(device, kAudioDevicePropertyLatency) ?? 0)
        frames += Double(uint32(device, kAudioDevicePropertySafetyOffset) ?? 0)
        frames += Double(uint32(device, kAudioDevicePropertyBufferFrameSize, scope: kAudioObjectPropertyScopeGlobal) ?? 0)
        var seconds = frames / max(rate, 1)
        let transport = uint32(device, kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal) ?? 0
        let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        if bluetooth { seconds = max(seconds, 0.16) }   // Bluetooth rarely reports its full delay
        var name: Unmanaged<CFString>?
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectGetPropertyData(device, &nameAddress, 0, nil, &nameSize, &name)
        return (min(seconds, 0.5), (name?.takeRetainedValue() as String?) ?? "?")
    }
}
