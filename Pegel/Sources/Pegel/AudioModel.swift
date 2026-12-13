import Combine
import CoreAudio
import Foundation
import ServiceManagement

func L(_ de: String, _ en: String) -> String {
    (Locale.preferredLanguages.first ?? "en").hasPrefix("de") ? de : en
}

@MainActor
final class AudioModel: ObservableObject {
    @Published private(set) var outputs: [AudioDeviceInfo] = []
    @Published private(set) var inputs: [AudioDeviceInfo] = []
    @Published private(set) var activeOutputUID: String?
    @Published private(set) var activeInputUID: String?
    @Published private(set) var viaProxy = false
    @Published private(set) var proxyInstalled = false
    @Published private(set) var volume: Float = 0
    @Published private(set) var muted = false
    @Published private(set) var volumeAvailable = false
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var launchAtLogin = false
    /// AirPlay receivers as the system's Sound menu lists them. Empty until read once.
    @Published private(set) var airPlayNames: [String] = []
    @Published private(set) var airPlayActive: Set<String> = []
    @Published private(set) var airPlayBusy = false
    @Published private(set) var airPlayProblem: String?

    /// The device macOS plays to: the proxy, or a device that has its own volume.
    private var controlDevice = AudioSystem.unknown
    private var systemListeners: [AudioSystem.Listener] = []
    private var levelListeners: [AudioSystem.Listener] = []
    private let defaults = UserDefaults.standard
    private let savedVolumesKey = "volumeByTargetUID"
    /// Level used the first time a device without own volume is routed through the proxy.
    private let firstUseVolume: Float = 0.2
    private let airPlayNamesKey = "airPlayNames"
    private var localOutputNames: Set<String> = []
    private var defaultOutputIsAirPlay = false
    private var lastAirPlayChange = Date.distantPast
    /// While true, observed levels are not stored: the driver may be showing its start-up value.
    private var holdRemembering = true

    init() {
        for selector in [kAudioHardwarePropertyDevices,
                         kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            systemListeners.append(AudioSystem.listen(AudioSystem.system, AudioSystem.address(selector)) { [weak self] in
                Task { @MainActor in self?.refresh() }
            })
        }
        systemListeners.append(AudioSystem.listen(AudioSystem.system, AudioSystem.address(kAudioHardwarePropertyServiceRestarted)) { [weak self] in
            Task { @MainActor in self?.audioServiceRestarted() }
        })
        airPlayNames = defaults.stringArray(forKey: airPlayNamesKey) ?? []
        refresh()
        restoreProxyVolume()
        holdRemembering = false
    }

    /// The audio service restarted: object IDs and listeners are gone, and the driver starts at full level.
    private func audioServiceRestarted() {
        holdRemembering = true
        controlDevice = AudioSystem.unknown
        levelListeners = []
        // The driver connects to its target about a second after loading.
        for delay in [0.3, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.refresh()
                    self.restoreProxyVolume()
                    if delay == 3.0 { self.holdRemembering = false }
                }
            }
        }
    }

    var menuBarSymbol: String {
        guard volumeAvailable else { return "speaker.wave.2.fill" }
        if muted || volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    // MARK: State

    func refresh() {
        let all = AudioSystem.allDevices().compactMap(AudioSystem.info)
        proxyInstalled = ProxyControl.isInstalled
        // An AirPlay receiver the system has selected shows up as a device of its own; it is listed
        // in the AirPlay section instead.
        outputs = all.filter { $0.hasOutput && !$0.isProxy && $0.transport != kAudioDeviceTransportTypeAirPlay }
        localOutputNames = Set(all.filter { $0.hasOutput && $0.transport != kAudioDeviceTransportTypeAirPlay }.map(\.name))
        inputs = all.filter { $0.hasInput && !$0.isProxy }

        let defaultOutput = AudioSystem.defaultDevice(input: false)
        let defaultOutputInfo = all.first { $0.id == defaultOutput }
        viaProxy = defaultOutputInfo?.isProxy ?? false
        defaultOutputIsAirPlay = defaultOutputInfo?.transport == kAudioDeviceTransportTypeAirPlay
        if defaultOutputIsAirPlay, airPlayActive.isEmpty, let name = defaultOutputInfo?.name, airPlayNames.contains(name) {
            airPlayActive = [name]
        } else if !defaultOutputIsAirPlay, !airPlayActive.isEmpty, Date().timeIntervalSince(lastAirPlayChange) > 20 {
            // The output went back to a local device, or the receiver never connected.
            airPlayActive = []
        }
        activeOutputUID = viaProxy ? ProxyControl.targetUID() : defaultOutputInfo?.uid
        sampleRate = outputs.first { $0.uid == activeOutputUID }?.sampleRate ?? defaultOutputInfo?.sampleRate ?? 0

        let defaultInput = AudioSystem.defaultDevice(input: true)
        activeInputUID = all.first { $0.id == defaultInput }?.uid

        if controlDevice != defaultOutput {
            controlDevice = defaultOutput
            levelListeners.forEach(AudioSystem.remove)
            levelListeners = AudioSystem.levelAddresses().map { address in
                AudioSystem.listen(defaultOutput, address) { [weak self] in
                    Task { @MainActor in self?.refreshLevel() }
                }
            }
        }
        refreshLevel()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func refreshLevel() {
        volumeAvailable = controlDevice != AudioSystem.unknown && AudioSystem.hasVolume(controlDevice)
        volume = volumeAvailable ? (AudioSystem.volume(controlDevice) ?? 0) : 0
        muted = volumeAvailable && AudioSystem.isMuted(controlDevice)
        rememberProxyVolume()
    }

    // MARK: Actions

    func selectOutput(_ device: AudioDeviceInfo) {
        guard device.uid != activeOutputUID || !airPlayActive.isEmpty else { return }
        airPlayActive = []
        if device.hasOwnVolume {
            AudioSystem.setDefaultOutput(device.id)
        } else if proxyInstalled {
            let proxy = ProxyControl.device
            // Set the level before audio reaches the new target, so a switch can never come up loud.
            AudioSystem.setVolume(proxy, savedVolumes[device.uid] ?? firstUseVolume)
            ProxyControl.setTarget(uid: device.uid)
            AudioSystem.setDefaultOutput(proxy)
        } else {
            AudioSystem.setDefaultOutput(device.id)
        }
        refreshSoon()
    }

    func selectInput(_ device: AudioDeviceInfo) {
        guard device.uid != activeInputUID else { return }
        AudioSystem.setDefaultInput(device.id)
        refreshSoon()
    }

    func setVolume(_ value: Float) {
        guard volumeAvailable else { return }
        if muted && value > 0 { AudioSystem.setMuted(controlDevice, false) }
        AudioSystem.setVolume(controlDevice, value)
        volume = min(max(value, 0), 1)
        rememberProxyVolume()
    }

    func toggleMute() {
        guard volumeAvailable else { return }
        AudioSystem.setMuted(controlDevice, !muted)
        refreshLevel()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Pegel: launch at login could not be changed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: AirPlay, through the system's own Sound menu

    var airPlayNeedsPermission: Bool { !SystemSoundMenu.isTrusted }

    /// Switches the system output to an AirPlay receiver, or away from it if it is in use.
    func toggleAirPlay(_ name: String) {
        runSystemSoundMenu(pressing: name)
    }

    func refreshAirPlay() {
        runSystemSoundMenu(pressing: nil)
    }

    private func runSystemSoundMenu(pressing name: String?) {
        guard !airPlayBusy else { return }
        guard SystemSoundMenu.isTrusted else {
            SystemSoundMenu.requestTrust()
            return
        }
        airPlayBusy = true
        airPlayProblem = nil
        let local = localOutputNames
        // Give this app's own menu time to close before the system's opens.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15) {
            let result = SystemSoundMenu.run(pressing: name)
            DispatchQueue.main.async {
                self.airPlayBusy = false
                switch result {
                case .success(let entries):
                    let remote = entries.filter { !local.contains($0.name) }
                    self.airPlayNames = remote.map(\.name)
                    // The entries are from before the press. Receivers add to each other, so a
                    // press on one that was off adds it, a press on one that was on removes it.
                    var active = Set(remote.filter(\.selected).map(\.name))
                    if let name, self.airPlayNames.contains(name) {
                        if active.contains(name) { active.remove(name) } else { active.insert(name) }
                    }
                    self.airPlayActive = active
                    self.lastAirPlayChange = Date()
                    self.scheduleAirPlayCheck()
                    self.defaults.set(self.airPlayNames, forKey: self.airPlayNamesKey)
                case .failure(.menuExtraMissing):
                    self.airPlayProblem = L("„Ton“ muss in der Menüleiste eingeblendet sein", "“Sound” must be shown in the menu bar")
                case .failure(.entryMissing):
                    self.airPlayProblem = L("Gerät gerade nicht erreichbar", "Device not available right now")
                case .failure:
                    self.airPlayProblem = L("Ton-Menü des Systems nicht erreichbar", "System Sound menu not reachable")
                }
                self.refreshSoon()
            }
        }
    }

    /// A receiver that does not connect leaves the output where it was; drop the mark then.
    private func scheduleAirPlayCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 21) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func refreshSoon() {
        refresh()
        // The default device and the proxy target change asynchronously.
        for delay in [0.25, 1.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                Task { @MainActor in self?.refresh() }
            }
        }
    }

    // MARK: Remembered proxy levels (the driver does not persist its volume)

    private var savedVolumes: [String: Float] {
        get { (defaults.dictionary(forKey: savedVolumesKey) as? [String: Double])?.mapValues { Float($0) } ?? [:] }
        set { defaults.set(newValue.mapValues { Double($0) }, forKey: savedVolumesKey) }
    }

    private func rememberProxyVolume() {
        guard !holdRemembering, viaProxy, volumeAvailable, let uid = activeOutputUID else { return }
        var saved = savedVolumes
        guard saved[uid] != volume else { return }
        saved[uid] = volume
        savedVolumes = saved
    }

    /// The driver does not persist its volume. After the audio service restarts it reports full level
    /// (or zero), so put back the last level this app saw for the current target.
    private func restoreProxyVolume() {
        guard viaProxy, volumeAvailable, let uid = activeOutputUID, let saved = savedVolumes[uid] else { return }
        let atStartupValue = volume >= 0.99 || volume <= 0.001
        guard atStartupValue, abs(volume - saved) > 0.01 else { return }
        AudioSystem.setVolume(controlDevice, saved)
        refreshLevel()
    }
}
