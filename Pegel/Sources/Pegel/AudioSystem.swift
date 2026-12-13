import AudioToolbox
import CoreAudio
import Foundation

struct AudioDeviceInfo: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    let hasOutput: Bool
    let hasInput: Bool
    let hasOwnVolume: Bool
    let sampleRate: Double

    var isProxy: Bool { uid == ProxyControl.deviceUID }
}

/// Thin wrappers around the Core Audio object API.
enum AudioSystem {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let unknown = AudioObjectID(kAudioObjectUnknown)

    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func read<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, initial: T) -> T? {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    @discardableResult
    static func write<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var address = address
        var value = value
        let size = UInt32(MemoryLayout<T>.size)
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(object, &address, 0, nil, size, $0)
        } == noErr
    }

    static func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = self.address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    @discardableResult
    static func writeString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ string: String) -> Bool {
        var address = self.address(selector)
        var value: CFString = string as CFString
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<CFString>.size), $0)
        } == noErr
    }

    static func translate(uid: String, selector: AudioObjectPropertySelector) -> AudioObjectID {
        var address = self.address(selector)
        var qualifier: CFString = uid as CFString
        var result = unknown
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = withUnsafePointer(to: &qualifier) {
            AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &result)
        }
        return status == noErr ? result : unknown
    }

    static func allDevices() -> [AudioDeviceID] {
        var address = self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices
    }

    static func streamCount(_ device: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = self.address(kAudioDevicePropertyStreams, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    static func info(_ device: AudioDeviceID) -> AudioDeviceInfo? {
        guard let uid = readString(device, kAudioDevicePropertyDeviceUID),
              let name = readString(device, kAudioObjectPropertyName) else { return nil }
        let transport = read(device, address(kAudioDevicePropertyTransportType), initial: UInt32(0)) ?? 0
        let rate = read(device, address(kAudioDevicePropertyNominalSampleRate), initial: Float64(0)) ?? 0
        return AudioDeviceInfo(
            id: device,
            uid: uid,
            // Apple device names contain non-breaking spaces; normalise them for display and matching.
            name: name.replacingOccurrences(of: "\u{00A0}", with: " "),
            transport: transport,
            hasOutput: streamCount(device, scope: kAudioObjectPropertyScopeOutput) > 0,
            hasInput: streamCount(device, scope: kAudioObjectPropertyScopeInput) > 0,
            hasOwnVolume: hasVolume(device),
            sampleRate: rate
        )
    }

    // MARK: Default devices

    static func defaultDevice(input: Bool) -> AudioDeviceID {
        let selector = input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
        return read(system, address(selector), initial: unknown) ?? unknown
    }

    static func setDefaultOutput(_ device: AudioDeviceID) {
        write(system, address(kAudioHardwarePropertyDefaultOutputDevice), device)
        write(system, address(kAudioHardwarePropertyDefaultSystemOutputDevice), device)
    }

    static func setDefaultInput(_ device: AudioDeviceID) {
        write(system, address(kAudioHardwarePropertyDefaultInputDevice), device)
    }

    // MARK: Volume

    private static var volumeAddress: AudioObjectPropertyAddress {
        address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioObjectPropertyScopeOutput)
    }

    private static var muteAddress: AudioObjectPropertyAddress {
        address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput)
    }

    static func hasVolume(_ device: AudioDeviceID) -> Bool {
        var address = volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    static func volume(_ device: AudioDeviceID) -> Float? {
        read(device, volumeAddress, initial: Float32(0))
    }

    static func setVolume(_ device: AudioDeviceID, _ value: Float) {
        write(device, volumeAddress, Float32(min(max(value, 0), 1)))
    }

    static func isMuted(_ device: AudioDeviceID) -> Bool {
        (read(device, muteAddress, initial: UInt32(0)) ?? 0) != 0
    }

    static func setMuted(_ device: AudioDeviceID, _ muted: Bool) {
        write(device, muteAddress, UInt32(muted ? 1 : 0))
    }

    /// Addresses that change when the output level of a device changes.
    static func levelAddresses() -> [AudioObjectPropertyAddress] {
        [
            volumeAddress,
            muteAddress,
            address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput),
            address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: 1),
            address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: 2),
        ]
    }

    // MARK: Listeners

    typealias Listener = (object: AudioObjectID, address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)

    /// Not the main queue: that one stands still while a menu is open. Handlers hop to the main
    /// thread themselves (`onMainRunLoop`).
    private static let listenerQueue = DispatchQueue(label: "net.gerdan.Pegel.listeners")

    /// `handler` runs on a background queue.
    static func listen(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ handler: @escaping () -> Void) -> Listener {
        var address = address
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        AudioObjectAddPropertyListenerBlock(object, &address, listenerQueue, block)
        return (object, address, block)
    }

    static func remove(_ listener: Listener) {
        var address = listener.address
        AudioObjectRemovePropertyListenerBlock(listener.object, &address, listenerQueue, listener.block)
    }
}
