import CoreAudio
import Foundation
import os

/// Follows whatever the Mac is playing.
@MainActor
public protocol MusicListener: AnyObject {
    func start()
    func stop()
    /// How bright the music makes the light right now, as perceived brightness in 0...1.
    var level: Double { get }
    /// False until sound arrives, either because nothing has played yet or because macOS is
    /// withholding it. Without permission, macOS delivers silence instead of an error.
    var hasHeardSound: Bool { get }
}

/// Listens to the Mac's own audio output, from any app, without using the microphone.
/// Each moment of sound is measured as it arrives and then dropped. Nothing is stored.
@MainActor
public final class SystemMusicListener: MusicListener {
    private let tap = SystemAudioTap()

    public init() {}

    public func start() { tap.start() }
    public func stop() { tap.stop() }
    public var level: Double { tap.heard.level }
    public var hasHeardSound: Bool { tap.heard.sound }
}

/// Core Audio only lets a tap be read through a device, so this wraps one in a private device
/// that exists while listening and that no other app can see.
private final class SystemAudioTap: @unchecked Sendable {
    struct Heard {
        var level = MusicFollower.dimmest
        var sound = false
    }

    var heard: Heard { latest.withLock { $0 } }

    private let latest = OSAllocatedUnfairLock(initialState: Heard())
    /// Everything below is used only on this queue. Starting can wait on the permission prompt,
    /// so it must not run on the main thread.
    private let queue = DispatchQueue(label: "KeyGlow.music", qos: .userInteractive)
    private var isWanted = false
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var reader: AudioDeviceIOProcID?
    private var follower = MusicFollower(sampleRate: 48_000)

    func start() {
        queue.async { [self] in
            isWanted = true
            latest.withLock { $0 = Heard() }
            openOrRetry()
        }
    }

    func stop() {
        queue.async { [self] in
            isWanted = false
            close()
        }
    }

    /// Core Audio gives up if the permission prompt goes unanswered for a while, so a late answer
    /// only takes effect on another try.
    private func openOrRetry() {
        guard isWanted, tap == kAudioObjectUnknown, !open() else { return }
        close()
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.openOrRetry() }
    }

    private func open() -> Bool {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.isPrivate = true
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return false }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "KeyGlow",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device) == noErr else { return false }

        follower = MusicFollower(sampleRate: sampleRate() ?? 48_000)
        let status = AudioDeviceCreateIOProcIDWithBlock(&reader, device, queue) { [weak self] _, input, _, _, _ in
            self?.read(input)
        }
        return status == noErr && AudioDeviceStart(device, reader) == noErr
    }

    private func close() {
        if let reader {
            AudioDeviceStop(device, reader)
            AudioDeviceDestroyIOProcID(device, reader)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        reader = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    private func sampleRate() -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr,
              format.mSampleRate > 0 else { return nil }
        return format.mSampleRate
    }

    private func read(_ input: UnsafePointer<AudioBufferList>) {
        // A mono tap delivers one buffer of 32-bit float samples.
        let buffer = input.pointee.mBuffers
        guard let data = buffer.mData else { return }
        let samples = UnsafeBufferPointer(
            start: data.assumingMemoryBound(to: Float.self),
            count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)

        for sample in samples { follower.process(Double(sample)) }
        let hasSound = samples.contains { $0 != 0 }
        latest.withLock { [level = follower.level] in
            $0.level = level
            $0.sound = $0.sound || hasSound
        }
    }
}
