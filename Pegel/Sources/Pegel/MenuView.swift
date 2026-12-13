import AppKit
import SwiftUI

struct MenuView: View {
    @EnvironmentObject private var model: AudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                SectionLabel(L("Lautstärke", "Volume"))
                Spacer()
                Text(model.volumeAvailable ? "\(Int((model.volume * 100).rounded())) %" : "–")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)

            HStack(spacing: 8) {
                VolumeSlider(value: model.muted ? 0 : model.volume, onChange: model.setVolume)
                MuteButton(muted: model.muted, action: model.toggleMute)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .opacity(model.volumeAvailable ? 1 : 0.4)
            .allowsHitTesting(model.volumeAvailable)

            SectionLabel(L("Ausgabe", "Output")).padding(.horizontal, 8)
            VStack(spacing: 1) {
                ForEach(model.outputs) { device in
                    let style = DeviceStyle(device, input: false)
                    DeviceRow(
                        style: style,
                        note: outputNote(device),
                        selected: device.uid == model.activeOutputUID
                    ) { model.selectOutput(device) }
                }
            }

            separator

            SectionLabel(L("Eingabe", "Input")).padding(.horizontal, 8)
            VStack(spacing: 1) {
                ForEach(model.inputs) { device in
                    DeviceRow(
                        style: DeviceStyle(device, input: true),
                        note: nil,
                        selected: device.uid == model.activeInputUID
                    ) { model.selectInput(device) }
                }
            }

            separator
            footer
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(width: 320)
        .onAppear { model.refresh() }
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.1))
            .frame(height: 1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
    }

    private func outputNote(_ device: AudioDeviceInfo) -> String? {
        guard !device.hasOwnVolume else { return nil }
        return model.proxyInstalled ? L("über Proxy", "via proxy") : L("ohne Lautstärkeregelung", "no volume control")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(L("Ton-Einstellungen …", "Sound Settings…")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()

            Spacer()

            Text(model.statusText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()

            Menu {
                Toggle(L("Bei Anmeldung starten", "Launch at Login"), isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Divider()
                Button(L("Pegel beenden", "Quit Pegel")) { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }
}

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

private struct DeviceRow: View {
    let style: DeviceStyle
    let note: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(selected ? Color.pegel : Color.primary.opacity(0.08))
                    Image(systemName: style.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                }
                .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 1) {
                    Text(style.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                    subtitle
                        .font(.system(size: 11))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var subtitle: Text {
        let base = Text(style.subtitle).foregroundColor(.secondary)
        guard let note else { return base }
        let separator = Text(style.subtitle.isEmpty ? "" : " · ").foregroundColor(.secondary)
        return base + separator + Text(note).foregroundColor(.pegel).fontWeight(.semibold)
    }
}

private struct MuteButton: View {
    let muted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(muted ? Color.pegel : Color.primary.opacity(0.08))
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(muted ? Color.white : Color.primary)
            }
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .help(muted ? L("Ton einschalten", "Unmute") : L("Stummschalten", "Mute"))
    }
}

/// Capsule slider in the style of Control Center, drawn by hand so it also renders off screen.
private struct VolumeSlider: View {
    let value: Float
    let onChange: (Float) -> Void
    private let height: CGFloat = 26

    var body: some View {
        GeometryReader { geometry in
            let usable = max(geometry.size.width - height, 1)
            let offset = CGFloat(min(max(value, 0), 1)) * usable
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(Color.white).frame(width: offset + height)
                Circle()
                    .fill(Color.white)
                    .frame(width: height, height: height)
                    .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                    .offset(x: offset)
                Image(systemName: "speaker.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.black.opacity(0.55))
                    .padding(.leading, 9)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                onChange(Float(min(max((gesture.location.x - height / 2) / usable, 0), 1)))
            })
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(L("Lautstärke", "Volume"))
        .accessibilityValue("\(Int((value * 100).rounded())) %")
        .accessibilityAdjustableAction { direction in
            onChange(value + (direction == .increment ? 0.0625 : -0.0625))
        }
    }
}
