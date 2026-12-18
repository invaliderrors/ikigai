import AudioToolbox
import CoreAudio
import Foundation
import OSLog
import Synchronization

/// Listens to whatever the Mac is playing and keeps its loudness in three bands, for scenes that move with music.
///
/// It taps the system's mixed output with a Core Audio process tap. macOS asks once for permission to record
/// system audio; until it's given the tap hears silence. Only levels are kept, never audio. The tap runs only
/// while something needs it: each user calls `begin()` and `end()`, and the last `end()` stops it.
@MainActor public final class MusicListener {
    public static let shared = MusicListener()

    /// The latest levels; silent while nothing is listening.
    public nonisolated var levels: MusicLevels { box.levels.withLock { $0 } }

    private let box = LevelBox()
    private var users = 0
    private var tap: SystemTap?

    public func begin() {
        users += 1
        if users == 1 { tap = SystemTap(box: box) }
    }

    public func end() {
        guard users > 0 else { return }
        users -= 1
        if users == 0 {
            tap = nil
            box.levels.withLock { $0 = .silent }
        }
    }
}

/// Shared between the main thread, which reads levels, and the tap's queue, which writes them.
final class LevelBox: Sendable {
    let levels = Mutex(MusicLevels.silent)
}

/// A private process tap on everything the Mac plays, read through a private aggregate device.
/// Created and destroyed on the main actor; its IO block runs on its own serial queue.
private final class SystemTap {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "com.invaliderrors.ikigai.music", qos: .userInitiated)
    private static let log = Logger(subsystem: "com.invaliderrors.ikigai", category: "music")

    /// Nil when the tap can't be made (no output device, or Core Audio refused); scenes then stay still.
    init?(box: LevelBox) {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted  // listen alongside the speakers, never instead of them
        guard Self.check(AudioHardwareCreateProcessTap(description, &tapID), "create the tap"),
              let format = Self.format(of: tapID), let output = Self.defaultOutputUID() else { destroy(); return nil }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Ikigai Music",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        guard Self.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &deviceID), "create the device") else { destroy(); return nil }

        let analyzer = MusicAnalyzer(sampleRate: format.mSampleRate)
        let channels = Int(max(format.mChannelsPerFrame, 1))
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, queue) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let mono = Self.mono(buffers, channels: channels, interleaved: interleaved),
                  let levels = analyzer.feed(mono) else { return }
            box.levels.withLock { $0 = levels }
        }
        guard Self.check(status, "add the reader"), Self.check(AudioDeviceStart(deviceID, procID), "start") else { destroy(); return nil }
    }

    deinit { destroy() }

    private func destroy() {
        if deviceID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(deviceID, procID)
                AudioDeviceDestroyIOProcID(deviceID, procID)
            }
            AudioHardwareDestroyAggregateDevice(deviceID)
            deviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    /// The channels mixed down to one, as floats; nil for an empty or unexpected buffer.
    private static func mono(_ buffers: UnsafeMutableAudioBufferListPointer, channels: Int, interleaved: Bool) -> [Float]? {
        guard let first = buffers.first, let data = first.mData else { return nil }
        if interleaved {
            let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / channels
            let samples = data.assumingMemoryBound(to: Float.self)
            return (0..<frames).map { frame in
                (0..<channels).reduce(Float(0)) { $0 + samples[frame * channels + $1] } / Float(channels)
            }
        }
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        var mixed = [Float](repeating: 0, count: frames)
        for buffer in buffers {
            guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for frame in 0..<min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) { mixed[frame] += samples[frame] }
        }
        return mixed.map { $0 / Float(max(buffers.count, 1)) }
    }

    private static func format(of tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        return check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format), "read the format") ? format : nil
    }

    private static func defaultOutputUID() -> String? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device), "find the output")
        else { return nil }
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        guard check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid), "read the output's name") else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    private static func check(_ status: OSStatus, _ step: String) -> Bool {
        if status != noErr { log.error("Music tap couldn't \(step): \(status)") }
        return status == noErr
    }
}
