import AppKit
import Combine

/// Matches the insets of native menu items in a menu without a state column.
private enum MenuMetrics {
    static let leadingInset: CGFloat = 14.5
    static let trailingInset: CGFloat = 14
    static let width: CGFloat = 300
}

private final class ReceiverChoice: NSObject {
    let receiver: AirPlayReceiver
    init(_ receiver: AirPlayReceiver) { self.receiver = receiver }
}

private final class DeviceChoice: NSObject {
    let device: AudioDeviceInfo
    let input: Bool
    init(_ device: AudioDeviceInfo, input: Bool) {
        self.device = device
        self.input = input
    }
}

/// The status item and its menu. A plain NSMenu, so the system draws the surface, the
/// selection, the section headers and the separators.
@MainActor
final class StatusMenuController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AudioModel()
    private let menu = NSMenu()
    private var statusItem: NSStatusItem!
    private var observation: AnyCancellable?
    private var signature = ""
    private var previewSeconds: Double?

    private lazy var volumeView = VolumeItemView(
        onVolume: { [weak self] in self?.model.setVolume($0) },
        onMute: { [weak self] in self?.model.toggleMute() })
    private lazy var volumeItem: NSMenuItem = {
        let item = NSMenuItem()
        item.view = volumeView
        return item
    }()
    private lazy var loginView = SwitchItemView(title: L("Bei Anmeldung starten", "Launch at Login")) { [weak self] isOn in
        self?.model.setLaunchAtLogin(isOn)
    }
    private lazy var viaSystemView = SwitchItemView(title: L("Über macOS schalten", "Switch through macOS")) { [weak self] isOn in
        self?.model.setAirPlayViaSystem(isOn)
    }
    private lazy var viaSystemItem: NSMenuItem = {
        let item = NSMenuItem()
        item.view = viaSystemView
        item.toolTip = L("Aus: Pegel sendet selbst an die Lautsprecher (mehrere zugleich, je eigene Lautstärke). Ein: Pegel schaltet die Ausgabe über das Ton-Menü des Systems um.",
                         "Off: Pegel sends to the speakers itself (several at once, each with its own volume). On: Pegel switches the output through the system's Sound menu.")
        return item
    }()
    /// One slider per receiver in use. Kept across rebuilds so that dragging is not interrupted.
    private var receiverVolumeViews: [String: ReceiverVolumeItemView] = [:]
    private lazy var loginItem: NSMenuItem = {
        let item = NSMenuItem()
        item.view = loginView
        return item
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        // Items are switched off by hand while the system's Sound menu is being operated.
        menu.autoenablesItems = false
        menu.minimumWidth = MenuMetrics.width
        // Selection is shown by the filled badge, so titles start at the edge.
        menu.showsStateColumn = false
        statusItem.menu = menu
        rebuild()
        updateLevel()
        observation = model.objectWillChange.sink { [weak self] in
            // The values change after this fires; read them on the next pass, also while the menu tracks.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { self?.modelChanged() }
            }
        }
        if let index = CommandLine.arguments.firstIndex(of: "--preview") {
            let seconds = CommandLine.arguments.dropFirst(index + 1).first.flatMap(Double.init) ?? 3
            // --preview-receiver <name>: switch that AirPlay receiver on first.
            var wait = 1.0
            if let flag = CommandLine.arguments.firstIndex(of: "--preview-receiver"),
               let name = CommandLine.arguments.dropFirst(flag + 1).first {
                wait = 5
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self, let receiver = self.model.receivers.first(where: { $0.name == name }) else { return }
                    self.model.toggleReceiver(receiver)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.runPreview(seconds: seconds) }
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.searchReceiversAgainIfNone()
        model.refresh()
        rebuild()
        updateLevel()
    }

    private func modelChanged() {
        updateLevel()
        if currentSignature() != signature { rebuild() }
    }

    private func currentSignature() -> String {
        let devices = (model.outputs + model.inputs)
            .map { "\($0.uid)|\($0.name)|\($0.sampleRate)|\($0.hasOwnVolume)|\($0.hasOutput)|\($0.hasInput)" }
        let direct = model.receivers.map { receiver -> String in
            let state = model.receiverStates[receiver.id]
            return "\(receiver.id)|\(receiver.name)|\(receiver.model)|\(state.map { "\($0.phase)" } ?? "-")|\(state?.message ?? "-")"
        }
        return (devices + direct + ["\(model.airPlayViaSystem)", "\(model.airPlaySenderAvailable)"]
                + model.airPlayNames + model.airPlayActive.sorted()
                + [model.activeOutputUID ?? "-", model.activeInputUID ?? "-", "\(model.proxyInstalled)",
                   "\(model.launchAtLogin)", "\(model.airPlayBusy)", model.airPlayProblem ?? "-",
                   "\(model.airPlayNeedsPermission)"]).joined(separator: "\n")
    }

    private func rebuild() {
        signature = currentSignature()
        menu.removeAllItems()

        menu.addItem(.sectionHeader(title: L("Lautstärke", "Volume")))
        menu.addItem(volumeItem)

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Ausgabe", "Output")))
        for device in model.outputs {
            menu.addItem(deviceItem(device, input: false))
        }

        addAirPlaySection()

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Eingabe", "Input")))
        for device in model.inputs {
            menu.addItem(deviceItem(device, input: true))
        }

        menu.addItem(.separator())
        let settings = NSMenuItem(title: L("Ton-Einstellungen …", "Sound Settings…"),
                                  action: #selector(openSoundSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        loginView.isOn = model.launchAtLogin
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Pegel beenden", "Quit Pegel"),
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func addAirPlaySection() {
        menu.addItem(.sectionHeader(title: "AirPlay"))
        viaSystemView.isOn = model.airPlayViaSystem
        guard model.airPlayViaSystem else {
            addReceivers()
            menu.addItem(viaSystemItem)
            return
        }
        addSystemAirPlayItems()
        menu.addItem(viaSystemItem)
    }

    /// AirPlay sent by Pegel itself: any number of receivers, each with its own level.
    private func addReceivers() {
        guard model.airPlaySenderAvailable else {
            let item = NSMenuItem(title: L("Sender-Programm fehlt", "Sender program missing"), action: nil, keyEquivalent: "")
            item.subtitle = "fetch-cliairplay.sh"
            item.isEnabled = false
            menu.addItem(item)
            return
        }
        if model.receivers.isEmpty {
            // Most likely macOS has not (yet) allowed this app to look around the local network.
            let item = NSMenuItem(title: L("Keine AirPlay-Geräte gefunden", "No AirPlay devices found"),
                                  action: #selector(openLocalNetworkSettings), keyEquivalent: "")
            item.target = self
            item.subtitle = L("Freigabe „Lokales Netzwerk“ prüfen …", "Check “Local Network” access…")
            menu.addItem(item)
        }
        var shown: Set<String> = []
        for receiver in model.receivers {
            let state = model.receiverStates[receiver.id]
            let active = state.map { $0.phase != .failed } ?? false
            let item = NSMenuItem(title: receiver.name, action: #selector(selectReceiver(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ReceiverChoice(receiver)
            item.image = DeviceBadge.image(symbol: receiver.symbol, selected: active)
            switch state?.phase {
            case .connecting: item.subtitle = L("Verbindet …", "Connecting…")
            case .playing: item.subtitle = L("AirPlay · spielt", "AirPlay · playing")
            case .failed: item.subtitle = state?.message ?? L("Übertragung abgebrochen", "Stream ended")
            case nil:
                item.subtitle = model.needsPairingFirst(receiver)
                    ? "\(receiver.kind) · \(L("Kopplung mit Code nötig", "needs pairing with a code"))" : receiver.kind
            }
            if active { item.setAccessibilityValue(L("ausgewählt", "selected")) }
            menu.addItem(item)

            guard active, let state else { continue }
            shown.insert(receiver.id)
            let view = receiverVolumeViews[receiver.id] ?? ReceiverVolumeItemView(name: receiver.name) { [weak self] percent in
                self?.model.setReceiverVolume(receiver.id, percent)
            }
            receiverVolumeViews[receiver.id] = view
            view.update(percent: state.volume)
            let sliderItem = NSMenuItem()
            sliderItem.view = view
            menu.addItem(sliderItem)
        }
        receiverVolumeViews = receiverVolumeViews.filter { shown.contains($0.key) }
    }

    /// AirPlay switched through the system's own Sound menu.
    private func addSystemAirPlayItems() {
        for name in model.airPlayNames {
            let selected = model.airPlayActive.contains(name)
            let item = NSMenuItem(title: name, action: #selector(selectAirPlay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.image = DeviceBadge.image(symbol: "airplayaudio", selected: selected)
            item.subtitle = selected ? L("AirPlay · aktiv", "AirPlay · active") : "AirPlay"
            item.isEnabled = !model.airPlayBusy
            if selected { item.setAccessibilityValue(L("ausgewählt", "selected")) }
            menu.addItem(item)
        }

        let title: String
        if model.airPlayNeedsPermission {
            title = L("AirPlay einrichten …", "Set Up AirPlay…")
        } else if model.airPlayBusy {
            title = L("Wird umgeschaltet …", "Switching…")
        } else if model.airPlayNames.isEmpty {
            title = L("AirPlay-Geräte suchen", "Find AirPlay Devices")
        } else {
            title = L("Liste aktualisieren", "Refresh List")
        }
        let refresh = NSMenuItem(title: title, action: #selector(refreshAirPlay), keyEquivalent: "")
        refresh.target = self
        refresh.isEnabled = !model.airPlayBusy
        if model.airPlayNeedsPermission {
            refresh.subtitle = L("Braucht die Freigabe „Bedienungshilfen“", "Needs Accessibility access")
        } else if let problem = model.airPlayProblem {
            refresh.subtitle = problem
        }
        menu.addItem(refresh)
    }

    private func deviceItem(_ device: AudioDeviceInfo, input: Bool) -> NSMenuItem {
        let style = DeviceStyle(device, input: input)
        let selected = input
            ? device.uid == model.activeInputUID
            : device.uid == model.activeOutputUID && model.airPlayActive.isEmpty && !model.sendingAirPlay
        let item = NSMenuItem(title: style.title, action: #selector(selectDevice(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = DeviceChoice(device, input: input)
        item.image = DeviceBadge.image(symbol: style.symbol, selected: selected)
        // No state: the system would bring back the checkmark column and indent every title.
        if selected { item.setAccessibilityValue(L("ausgewählt", "selected")) }

        var subtitle = style.subtitle
        if !input, !device.hasOwnVolume {
            let note = model.proxyInstalled ? L("über Proxy", "via proxy") : L("ohne Lautstärkeregelung", "no volume control")
            subtitle = subtitle.isEmpty ? note : "\(subtitle) · \(note)"
            item.toolTip = model.proxyInstalled
                ? L("Dieses Gerät hat keine eigene Lautstärke. Der Ton läuft über das Proxy Audio Device.",
                    "This device has no volume of its own. Audio is routed through the Proxy Audio Device.")
                : nil
        }
        item.subtitle = subtitle
        return item
    }

    private func updateLevel() {
        volumeView.update(volume: model.volume, muted: model.muted, available: model.volumeAvailable)
        for (id, view) in receiverVolumeViews {
            if let state = model.receiverStates[id] { view.update(percent: state.volume) }
        }
        // The knob of the app icon, showing level and mute; while sending to AirPlay speakers the system's
        // AirPlay symbol, so that it shows where the sound goes.
        let image: NSImage?
        if model.sendingAirPlay {
            image = NSImage(systemSymbolName: "airplayaudio", accessibilityDescription: "AirPlay")
            image?.isTemplate = true
        } else {
            image = MenuBarIcon.knob(level: model.volumeAvailable ? model.volume : nil, muted: model.muted)
            image?.accessibilityDescription = L("Lautstärke", "Volume")
        }
        statusItem.button?.image = image
    }

    // MARK: Actions

    @objc private func selectDevice(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? DeviceChoice else { return }
        if choice.input { model.selectInput(choice.device) } else { model.selectOutput(choice.device) }
    }

    @objc private func selectReceiver(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ReceiverChoice else { return }
        if model.needsPairingFirst(choice.receiver) {
            pair(choice.receiver)
        } else {
            model.toggleReceiver(choice.receiver)
        }
    }

    /// Apple TVs and some Macs show a code on their screen the first time.
    private func pair(_ receiver: AirPlayReceiver) {
        model.pair(receiver, askCode: { answer in
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = L("Code von „\(receiver.name)“ eingeben", "Enter the code from “\(receiver.name)”")
            alert.informativeText = L("Das Gerät zeigt jetzt einen Code auf seinem Bildschirm an.",
                                      "The device is now showing a code on its screen.")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
            field.placeholderString = "0000"
            field.alignment = .center
            alert.accessoryView = field
            alert.addButton(withTitle: L("Koppeln", "Pair"))
            alert.addButton(withTitle: L("Abbrechen", "Cancel"))
            alert.window.initialFirstResponder = field
            let pressed = alert.runModal()
            answer(pressed == .alertFirstButtonReturn ? field.stringValue.trimmingCharacters(in: .whitespaces) : nil)
        }, completion: { [weak self] result in
            switch result {
            case .success:
                self?.model.toggleReceiver(receiver)
            case .failure(.cancelled):
                break
            case .failure(let failure):
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L("„\(receiver.name)“ lässt sich nicht koppeln", "“\(receiver.name)” cannot be paired")
                alert.informativeText = failure == .refused
                    ? L("Das Gerät lehnt die Kopplung ab. Bei einem Mac steht der AirPlay-Empfänger vermutlich auf „Aktueller Benutzer“; mit „Alle im selben Netzwerk“ nimmt er auch Pegel an (Systemeinstellungen › Allgemein › AirDrop & Handoff).",
                        "The device refuses pairing. On a Mac the AirPlay Receiver is probably set to “Current User”; with “Anyone on the Same Network” it accepts Pegel too (System Settings › General › AirDrop & Handoff).")
                    : L("Der Code wurde nicht angenommen oder die Verbindung brach ab.",
                        "The code was not accepted or the connection broke off.")
                alert.runModal()
            }
        })
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stopSendingAirPlay()
    }

    @objc private func selectAirPlay(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        model.toggleAirPlay(name)
    }

    @objc private func refreshAirPlay() {
        model.refreshAirPlay()
    }

    @objc private func openLocalNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSoundSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Preview

    /// Opens the menu for a few seconds and prints where it is on screen (top-left origin),
    /// so a screenshot of just that area can be taken. Then quits.
    private func runPreview(seconds: Double) {
        if let frame = statusItem.button?.window?.frame, let primary = NSScreen.screens.first {
            let x = Int(frame.minX) - 40
            let y = Int(primary.frame.height - frame.maxY)
            print("PREVIEW_REGION \(x),\(y),\(Int(MenuMetrics.width) + 120),640")
            fflush(stdout)
        }
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.menu.cancelTracking()
                NSApp.terminate(nil)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        // The open menu is a window of this process; its number lets `screencapture -l` take exactly it,
        // on whichever display it opened.
        let report = Timer(timeInterval: 1.2, repeats: false) { _ in
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            let own = windows.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
            let largest = own.max { a, b in
                let ah = (a[kCGWindowBounds as String] as? [String: CGFloat])?["Height"] ?? 0
                let bh = (b[kCGWindowBounds as String] as? [String: CGFloat])?["Height"] ?? 0
                return ah < bh
            }
            if let largest, let number = largest[kCGWindowNumber as String] as? Int {
                print("PREVIEW_WINDOW \(number)")
                fflush(stdout)
            }
        }
        RunLoop.main.add(report, forMode: .common)
        statusItem.button?.performClick(nil)
    }
}

// MARK: - Views inside menu items

/// Mute button, native slider and the level in percent.
final class VolumeItemView: NSView {
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let muteButton = NSButton()
    private let percent = NSTextField(labelWithString: "")
    private let onVolume: (Float) -> Void
    private let onMute: () -> Void

    init(onVolume: @escaping (Float) -> Void, onMute: @escaping () -> Void) {
        self.onVolume = onVolume
        self.onMute = onMute
        super.init(frame: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: 30))
        autoresizingMask = [.width]

        muteButton.isBordered = false
        muteButton.imagePosition = .imageOnly
        muteButton.contentTintColor = .labelColor
        muteButton.target = self
        muteButton.action = #selector(mutePressed)

        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.setAccessibilityLabel(L("Lautstärke", "Volume"))

        percent.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        percent.textColor = .secondaryLabelColor
        percent.alignment = .right

        for view in [muteButton, slider, percent] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            muteButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: MenuMetrics.leadingInset),
            muteButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            muteButton.widthAnchor.constraint(equalToConstant: 22),
            muteButton.heightAnchor.constraint(equalToConstant: 22),
            slider.leadingAnchor.constraint(equalTo: muteButton.trailingAnchor, constant: 6),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),
            percent.leadingAnchor.constraint(equalTo: slider.trailingAnchor, constant: 8),
            percent.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -MenuMetrics.trailingInset),
            percent.centerYAnchor.constraint(equalTo: centerYAnchor),
            percent.widthAnchor.constraint(equalToConstant: 38),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update(volume: Float, muted: Bool, available: Bool) {
        slider.isEnabled = available
        muteButton.isEnabled = available
        slider.floatValue = muted ? 0 : volume
        percent.stringValue = available ? "\(Int((volume * 100).rounded())) %" : "–"
        let symbol: String
        if muted || volume <= 0.001 { symbol = "speaker.slash.fill" }
        else if volume < 0.34 { symbol = "speaker.wave.1.fill" }
        else if volume < 0.67 { symbol = "speaker.wave.2.fill" }
        else { symbol = "speaker.wave.3.fill" }
        muteButton.image = NSImage(systemSymbolName: symbol,
                                   accessibilityDescription: muted ? L("Ton einschalten", "Unmute") : L("Stummschalten", "Mute"))
        muteButton.toolTip = muted ? L("Ton einschalten", "Unmute") : L("Stummschalten", "Mute")
    }

    @objc private func sliderMoved() { onVolume(slider.floatValue) }
    @objc private func mutePressed() { onMute() }
}

/// The level of one AirPlay receiver, below its menu item and aligned with its title.
final class ReceiverVolumeItemView: NSView {
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let percent = NSTextField(labelWithString: "")
    private let onVolume: (Int) -> Void

    init(name: String, onVolume: @escaping (Int) -> Void) {
        self.onVolume = onVolume
        super.init(frame: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: 26))
        autoresizingMask = [.width]

        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.setAccessibilityLabel(L("Lautstärke \(name)", "Volume \(name)"))

        percent.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        percent.textColor = .secondaryLabelColor
        percent.alignment = .right

        for view in [slider, percent] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            // Badge (26 pt) plus the gap to the title.
            slider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: MenuMetrics.leadingInset + 26 + 8),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -2),
            percent.leadingAnchor.constraint(equalTo: slider.trailingAnchor, constant: 8),
            percent.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -MenuMetrics.trailingInset),
            percent.centerYAnchor.constraint(equalTo: slider.centerYAnchor),
            percent.widthAnchor.constraint(equalToConstant: 38),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update(percent value: Int) {
        // Not while the user drags: the model echoes each step.
        if abs(slider.integerValue - value) > 0, NSApp.currentEvent?.type != .leftMouseDragged {
            slider.integerValue = value
        }
        percent.stringValue = "\(value) %"
    }

    @objc private func sliderMoved() {
        percent.stringValue = "\(slider.integerValue) %"
        onVolume(slider.integerValue)
    }
}

/// A line of text with a native switch at the trailing edge. The menu stays open when it is used.
final class SwitchItemView: NSView {
    private let toggle = NSSwitch()
    private let onChange: (Bool) -> Void

    var isOn: Bool {
        get { toggle.state == .on }
        set { toggle.state = newValue ? .on : .off }
    }

    init(title: String, onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: 26))
        autoresizingMask = [.width]

        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 0)
        label.textColor = .labelColor
        toggle.controlSize = .mini
        toggle.target = self
        toggle.action = #selector(toggled)
        toggle.setAccessibilityLabel(title)

        for view in [label, toggle] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: MenuMetrics.leadingInset + 1.5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -MenuMetrics.trailingInset),
            toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func toggled() { onChange(isOn) }
}
