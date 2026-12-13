import AppKit
import CoreAudio

/// Display name, subtitle and symbol for a device row.
struct DeviceStyle {
    let title: String
    let subtitle: String
    let symbol: String

    init(_ device: AudioDeviceInfo, input: Bool) {
        var title = device.name
        var kind: String?
        let suffixes = input
            ? ["-Mikrofon", " Microphone", " Mikrofon"]
            : ["-Lautsprecher", " Speakers", " Lautsprecher"]
        for suffix in suffixes where title.hasSuffix(suffix) && title.count > suffix.count {
            title = String(title.dropLast(suffix.count))
            kind = input ? L("Mikrofon", "Microphone") : L("Lautsprecher", "Speakers")
            break
        }
        // Continuity microphones are named "Mikrofon von „<Gerät>“" / "<Device> Microphone".
        for prefix in ["Mikrofon von ", "Microphone of "] where input && title.hasPrefix(prefix) {
            title = String(title.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "„“”\"‚‘’ "))
            kind = L("Mikrofon", "Microphone")
        }
        self.title = title

        var parts: [String] = []
        parts.append(kind ?? DeviceStyle.transportName(device.transport))
        if !input, device.sampleRate > 0 {
            let khz = device.sampleRate / 1000
            parts.append(khz == khz.rounded() ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz))
        }
        subtitle = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        symbol = DeviceStyle.symbol(name: device.name, transport: device.transport, input: input)
    }

    static func transportName(_ transport: UInt32) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return L("Integriert", "Built-in")
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeVirtual: return L("Virtuell", "Virtual")
        case kAudioDeviceTransportTypeAggregate: return L("Verbund", "Aggregate")
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            return L("Integration", "Continuity")
        default: return ""
        }
    }

    static func symbol(name: String, transport: UInt32, input: Bool) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("iphone") || lower.contains("phone")
            || transport == kAudioDeviceTransportTypeContinuityCaptureWired
            || transport == kAudioDeviceTransportTypeContinuityCaptureWireless { return "iphone" }
        if lower.contains("display") { return "display" }
        if lower.contains("macbook") { return "laptopcomputer" }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeUSB: return input ? "waveform" : "hifispeaker.2"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "square.stack.3d.up"
        default: return input ? "mic" : "speaker.wave.2"
        }
    }
}

extension NSColor {
    /// The app's own green, tuned separately for light and dark appearance.
    static let pegel = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.25, green: 0.75, blue: 0.55, alpha: 1)
            : NSColor(srgbRed: 0.08, green: 0.50, blue: 0.35, alpha: 1)
    }
}

/// Round symbol badge shown in front of a device, filled when the device is in use.
enum DeviceBadge {
    static func image(symbol: String, selected: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 26, height: 26), flipped: false) { rect in
            (selected ? NSColor.pegel : NSColor.labelColor.withAlphaComponent(0.1)).setFill()
            NSBezierPath(ovalIn: rect).fill()
            let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
                .applying(.init(paletteColors: [selected ? .white : .labelColor]))
            if let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                let size = glyph.size
                glyph.draw(in: NSRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2,
                                      width: size.width, height: size.height))
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
