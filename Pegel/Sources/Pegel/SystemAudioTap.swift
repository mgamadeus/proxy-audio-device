import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Captures everything the Mac plays, as 44.1 kHz 16-bit stereo PCM, the format AirPlay senders expect.
///
/// Uses a Core Audio process tap (macOS 14.2+) on a private aggregate device, so no driver is involved.
/// macOS asks once for permission to record system audio (NSAudioCaptureUsageDescription).
final class SystemAudioTap {
    enum Failure: Error {
        case noOutputDevice
        case tap(OSStatus)
        case aggregate(OSStatus)
        case format
        case io(OSStatus)
    }

    static let sampleRate: Double = 44_100
    static let bytesPerFrame = 4
    /// The capture needs a device of its own; this prefix keeps it out of the device lists.
    static let deviceUIDPrefix = "net.gerdan.Pegel.tap."

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: SystemAudioTap.sampleRate,
                                             channels: 2, interleaved: true)!
    private let queue = DispatchQueue(label: "net.gerdan.Pegel.tap", qos: .userInteractive)

    /// - Parameters:
    ///   - muteLocalOutput: silence the normal output while capturing, so the sound comes from AirPlay only.
    ///   - handler: called on a private queue with interleaved s16le stereo frames.
    func start(muteLocalOutput: Bool, handler: @escaping (UnsafeRawBufferPointer) -> Void) throws {
        let outputDevice = AudioSystem.defaultDevice(input: false)
        guard outputDevice != AudioSystem.unknown,
              let outputUID = AudioSystem.readString(outputDevice, kAudioDevicePropertyDeviceUID) else {
            throw Failure.noOutputDevice
        }

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.name = "Pegel"
        description.isPrivate = true
        description.muteBehavior = muteLocalOutput ? .mutedWhenTapped : .unmuted
        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw Failure.tap(status) }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Pegel Tap",
            kAudioAggregateDeviceUIDKey: SystemAudioTap.deviceUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
        guard status == noErr else { stop(); throw Failure.aggregate(status) }

        guard var tapFormat = AudioSystem.read(tapID, AudioSystem.address(kAudioTapPropertyFormat),
                                               initial: AudioStreamBasicDescription()),
              let input = AVAudioFormat(streamDescription: &tapFormat),
              let converter = AVAudioConverter(from: input, to: outputFormat) else {
            stop()
            throw Failure.format
        }
        inputFormat = input
        self.converter = converter

        status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, inputData, _, _, _ in
            self?.convert(inputData, handler: handler)
        }
        guard status == noErr else { stop(); throw Failure.io(status) }
        status = AudioDeviceStart(aggregateID, procID)
        guard status == noErr else { stop(); throw Failure.io(status) }
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        converter = nil
    }

    var inputDescription: String {
        guard let inputFormat else { return "-" }
        return "\(Int(inputFormat.sampleRate)) Hz, \(inputFormat.channelCount) ch"
    }

    private func convert(_ inputData: UnsafePointer<AudioBufferList>, handler: (UnsafeRawBufferPointer) -> Void) {
        guard let converter, let inputFormat,
              let input = AVAudioPCMBuffer(pcmFormat: inputFormat, bufferListNoCopy: inputData, deallocator: nil),
              input.frameLength > 0 else { return }
        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }

        var delivered = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if delivered {
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, output.frameLength > 0, let data = output.int16ChannelData else { return }
        handler(UnsafeRawBufferPointer(start: data[0], count: Int(output.frameLength) * SystemAudioTap.bytesPerFrame))
    }
}
