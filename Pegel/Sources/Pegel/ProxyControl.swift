import CoreAudio
import Foundation

/// Talks to the Proxy Audio Device driver through its box object, the same way the
/// original settings app does: register as configurator, then read or write the box name.
enum ProxyControl {
    static let deviceUID = "ProxyAudioDevice_UID"
    static let boxUID = "ProxyAudioBox_UID"

    /// Mirrors ProxyAudioDevice::ConfigType in the driver.
    private enum Config: Int32 {
        case outputDevice = 1
        case bufferFrameSize = 2
        case deviceName = 3
    }

    static var device: AudioDeviceID {
        AudioSystem.translate(uid: deviceUID, selector: kAudioHardwarePropertyTranslateUIDToDevice)
    }

    private static var box: AudioObjectID {
        AudioSystem.translate(uid: boxUID, selector: kAudioHardwarePropertyTranslateUIDToBox)
    }

    static var isInstalled: Bool { box != AudioSystem.unknown }

    private static func registeredBox() -> AudioObjectID? {
        let box = self.box
        guard box != AudioSystem.unknown,
              AudioSystem.write(box, AudioSystem.address(kAudioObjectPropertyIdentify), Int32(getpid())) else { return nil }
        return box
    }

    private static func read(_ config: Config) -> String? {
        guard let box = registeredBox(),
              AudioSystem.write(box, AudioSystem.address(kAudioObjectPropertyIdentify), -config.rawValue) else { return nil }
        return AudioSystem.readString(box, kAudioObjectPropertyName)
    }

    static func targetUID() -> String? {
        guard let uid = read(.outputDevice), !uid.isEmpty else { return nil }
        return uid
    }

    static func bufferFrameSize() -> Int? {
        read(.bufferFrameSize).flatMap { Int($0) }
    }

    @discardableResult
    static func setTarget(uid: String) -> Bool {
        guard let box = registeredBox() else { return false }
        return AudioSystem.writeString(box, kAudioObjectPropertyName, "outputDevice=\(uid)")
    }
}
