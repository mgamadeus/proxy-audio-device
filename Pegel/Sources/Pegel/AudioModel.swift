import Combine
import CoreAudio
import Foundation
import ServiceManagement

/// Runs `block` on the main thread, also while a menu is open. (Work sent to the main queue or
/// to the main actor waits until the menu has closed.)
func onMainRunLoop(_ block: @escaping @MainActor () -> Void) {
    RunLoop.main.perform(inModes: [.common]) {
        MainActor.assumeIsolated(block)
    }
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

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
    /// AirPlay sent by this app itself: receivers found on the network and the state of those in use.
    @Published private(set) var receivers: [AirPlayReceiver] = []
    @Published private(set) var receiverStates: [String: AirPlayEngine.Status] = [:]
    /// true: AirPlay is switched through the system's Sound menu instead.
    @Published private(set) var airPlayViaSystem = false

    /// The device macOS plays to: the proxy, or a device that has its own volume.
    private var controlDevice = AudioSystem.unknown
    private var systemListeners: [AudioSystem.Listener] = []
    private var levelListeners: [AudioSystem.Listener] = []
    private let defaults = UserDefaults.standard
    private let savedVolumesKey = "volumeByTargetUID"
    /// Level used the first time a device without own volume is routed through the proxy.
    private let firstUseVolume: Float = 0.2
    private let airPlayNamesKey = "airPlayNames"
    /// Set while the app itself has moved the output away from the proxy because its target was gone:
    /// the target to go back to, and the device it moved to.
    private let returnToKey = "outputToReturnTo"
    private let fallbackKey = "fallbackOutputUID"
    private var fallbackCheckPending = false
    private var returnPending = false
    private let isPreview = CommandLine.arguments.contains("--preview")
    private var localOutputNames: Set<String> = []
    private var defaultOutputIsAirPlay = false
    private var lastAirPlayChange = Date.distantPast
    /// While true, observed levels are not stored: the driver may be showing its start-up value.
    private var holdRemembering = true

    private let engine = AirPlayEngine()
    private let browser = AirPlayBrowser()
    private let airPlayViaSystemKey = "airPlayViaSystem"
    private let receiverVolumesKey = "airPlayVolumes"
    private let localVolumeKey = "localVolumeBeforeAirPlay"
    /// Level for a receiver that is used for the first time.
    private let firstReceiverVolume = 20
    /// The Mac's own level when sending started. While sending, the volume keys move the
    /// receivers instead (the Mac's output is silent), and this level is put back afterwards.
    private var localVolumeBeforeAirPlay: Float?
    /// Receiver levels at the Mac level above; the Mac's level scales them.
    private var receiverBaseVolumes: [String: Double] = [:]

    init() {
        for selector in [kAudioHardwarePropertyDevices,
                         kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            systemListeners.append(AudioSystem.listen(AudioSystem.system, AudioSystem.address(selector)) { [weak self] in
                onMainRunLoop { self?.refresh() }
            })
        }
        systemListeners.append(AudioSystem.listen(AudioSystem.system, AudioSystem.address(kAudioHardwarePropertyServiceRestarted)) { [weak self] in
            onMainRunLoop { self?.audioServiceRestarted() }
        })
        airPlayNames = defaults.stringArray(forKey: airPlayNamesKey) ?? []
        airPlayViaSystem = defaults.bool(forKey: airPlayViaSystemKey)
        // For screenshots: PEGEL_HIDE_RECEIVERS="Name 1,Name 2" leaves receivers out of the list.
        let hidden = Set((ProcessInfo.processInfo.environment["PEGEL_HIDE_RECEIVERS"] ?? "")
            .split(separator: ",").map(String.init))
        browser.onChange = { [weak self] list in
            MainActor.assumeIsolated { self?.receivers = list.filter { !hidden.contains($0.name) } }
        }
        engine.onChange = { [weak self] states in
            MainActor.assumeIsolated { self?.engineChanged(states) }
        }
        // Forget keys the receiver turns down, so that choosing it again starts a new pairing.
        engine.onCredentialsRejected = { AirPlayCredentials.remove($0) }
        systemListeners.append(AudioSystem.listen(AudioSystem.system, AudioSystem.address(kAudioHardwarePropertyDefaultOutputDevice)) { [engine] in
            engine.restartSource()
        })
        // For checks and screenshots: send a PCM file (s16le, 44.1 kHz, stereo) instead of the system audio.
        if let path = ProcessInfo.processInfo.environment["PEGEL_AIRPLAY_FILE"],
           let file = FileSource(path: path, gapSeconds: 1) {
            engine.makeSource = { file }
        }
        if !airPlayViaSystem { browser.start() }
        refresh()
        // A preview instance (--preview, for screenshots) runs next to the real app and must not move levels.
        if !CommandLine.arguments.contains("--preview") {
            restoreLocalVolumeAfterCrash()
            restoreProxyVolume()
        }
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
                onMainRunLoop {
                    guard let self else { return }
                    self.refresh()
                    self.restoreProxyVolume()
                    if delay == 3.0 { self.holdRemembering = false }
                }
            }
        }
    }

    // MARK: State

    func refresh() {
        let all = AudioSystem.allDevices().compactMap(AudioSystem.info)
            .filter { !$0.uid.hasPrefix(SystemAudioTap.deviceUIDPrefix) }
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
                    onMainRunLoop { self?.refreshLevel() }
                }
            }
        }
        refreshLevel()
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if !isPreview { reconcileProxyTarget() }
    }

    // MARK: The proxy's target gone and back (undocking)

    /// With the proxy as output and its target unplugged nothing is heard, and the system does not move
    /// on by itself because the proxy is still there. So move to the built-in speakers, and back when the
    /// target returns, unless the owner chose something else meanwhile.
    private func reconcileProxyTarget() {
        let present = Set(outputs.map(\.uid))
        if viaProxy, let target = activeOutputUID, !present.contains(target) {
            guard !fallbackCheckPending else { return }
            fallbackCheckPending = true
            // Not at once: after waking, a USB device can take a few seconds to appear.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                onMainRunLoop { self?.fallBackIfTargetStillMissing() }
            }
            return
        }
        guard let back = defaults.string(forKey: returnToKey) else { return }
        let current = outputs.first { $0.id == AudioSystem.defaultDevice(input: false) }?.uid
        if viaProxy || current != defaults.string(forKey: fallbackKey) {
            clearReturn()
        } else if present.contains(back), !returnPending, !sendingAirPlay {
            returnPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                onMainRunLoop { self?.returnToTarget() }
            }
        }
    }

    private func fallBackIfTargetStillMissing() {
        fallbackCheckPending = false
        let all = AudioSystem.allDevices().compactMap(AudioSystem.info)
            .filter { !$0.uid.hasPrefix(SystemAudioTap.deviceUIDPrefix) }
        let proxy = ProxyControl.device
        guard proxy != AudioSystem.unknown, AudioSystem.defaultDevice(input: false) == proxy,
              let target = ProxyControl.targetUID(), !all.contains(where: { $0.uid == target && $0.hasOutput }) else { return }
        let candidates = all.filter { $0.hasOutput && !$0.isProxy && $0.transport != kAudioDeviceTransportTypeAirPlay }
        guard let fallback = candidates.first(where: { $0.transport == kAudioDeviceTransportTypeBuiltIn })
                ?? candidates.first(where: \.hasOwnVolume) ?? candidates.first else { return }
        // Leave the proxy at the level its target last played at: whatever the volume keys did while
        // nothing was heard must not be there when the target comes back.
        AudioSystem.setVolume(proxy, savedVolumes[target] ?? firstUseVolume)
        defaults.set(target, forKey: returnToKey)
        defaults.set(fallback.uid, forKey: fallbackKey)
        AudioSystem.setDefaultOutput(fallback.id)
        refreshSoon()
    }

    private func returnToTarget() {
        returnPending = false
        refresh()
        guard let back = defaults.string(forKey: returnToKey), let device = outputs.first(where: { $0.uid == back }),
              !viaProxy, !sendingAirPlay,
              outputs.first(where: { $0.id == AudioSystem.defaultDevice(input: false) })?.uid == defaults.string(forKey: fallbackKey)
        else { return }
        selectOutput(device)
    }

    private func clearReturn() {
        defaults.removeObject(forKey: returnToKey)
        defaults.removeObject(forKey: fallbackKey)
    }

    private func refreshLevel() {
        volumeAvailable = controlDevice != AudioSystem.unknown && AudioSystem.hasVolume(controlDevice)
        volume = volumeAvailable ? (AudioSystem.volume(controlDevice) ?? 0) : 0
        muted = volumeAvailable && AudioSystem.isMuted(controlDevice)
        if sendingAirPlay {
            applyMasterToReceivers()
        } else {
            rememberProxyVolume()
        }
    }

    // MARK: Actions

    func selectOutput(_ device: AudioDeviceInfo) {
        if sendingAirPlay {
            // Like in the system's menu: choosing a local device ends AirPlay.
            stopSendingAirPlay()
            if device.uid == activeOutputUID { return }
        }
        guard device.uid != activeOutputUID || !airPlayActive.isEmpty else { return }
        airPlayActive = []
        clearReturn()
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
        if sendingAirPlay {
            applyMasterToReceivers()
        } else {
            rememberProxyVolume()
        }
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

    // MARK: AirPlay, sent by this app

    var airPlaySenderAvailable: Bool { engine.isAvailable }

    /// A receiver is connecting or playing.
    var sendingAirPlay: Bool { receiverStates.values.contains { $0.phase != .failed } }

    func toggleReceiver(_ receiver: AirPlayReceiver) {
        if let state = receiverStates[receiver.id], state.phase != .failed {
            engine.deactivate(receiver.id)
            return
        }
        if !sendingAirPlay {
            localVolumeBeforeAirPlay = volumeAvailable ? volume : nil
            receiverBaseVolumes = [:]
            // Also on disk, in case the app ends without getting to put the level back.
            if let level = localVolumeBeforeAirPlay {
                defaults.set(Double(level), forKey: localVolumeKey)
            } else {
                defaults.removeObject(forKey: localVolumeKey)
            }
        }
        let level = receiverVolumes[receiver.id] ?? firstReceiverVolume
        receiverBaseVolumes[receiver.id] = Double(level) / masterFactor
        // Shown at once; the engine's own state follows.
        receiverStates[receiver.id] = AirPlayEngine.Status(phase: .connecting, volume: level, message: nil)
        engine.activate(receiver, volume: muted ? 0 : level,
                        credentials: receiver.needsPairing ? AirPlayCredentials.load(receiver.id) : nil)
    }

    /// The menu opens with an empty list: look again (the permission may have come meanwhile).
    func searchReceiversAgainIfNone() {
        if !airPlayViaSystem { browser.restartIfEmpty() }
    }

    /// The receiver wants a pairing that has not been done yet.
    func needsPairingFirst(_ receiver: AirPlayReceiver) -> Bool {
        receiver.needsPairing && AirPlayCredentials.load(receiver.id) == nil
    }

    private var pairing: AirPlayPairing?

    /// Makes the receiver show its code and stores the keys it hands out.
    func pair(_ receiver: AirPlayReceiver,
              askCode: @escaping (@escaping (String?) -> Void) -> Void,
              completion: @escaping (Result<Void, AirPlayPairing.Failure>) -> Void) {
        guard let binary = engine.senderBinary,
              let localAddress = LocalNetwork.localAddress(reaching: receiver.address) else {
            completion(.failure(.failed))
            return
        }
        let pairing = AirPlayPairing()
        self.pairing = pairing
        pairing.run(receiver: receiver, binary: binary, localAddress: localAddress, askCode: askCode) { [weak self] result in
            self?.pairing = nil
            switch result {
            case .success(let keys):
                AirPlayCredentials.save(receiver.id, keys)
                completion(.success(()))
            case .failure(let failure):
                completion(.failure(failure))
            }
        }
    }

    /// Sets one receiver's level (0–100).
    func setReceiverVolume(_ id: String, _ percent: Int) {
        let level = min(max(percent, 0), 100)
        receiverBaseVolumes[id] = Double(level) / masterFactor
        var saved = receiverVolumes
        saved[id] = level
        receiverVolumes = saved
        if var state = receiverStates[id] {
            state.volume = level
            receiverStates[id] = state
        }
        engine.setVolume(id, muted ? 0 : level)
    }

    func setAirPlayViaSystem(_ viaSystem: Bool) {
        guard viaSystem != airPlayViaSystem else { return }
        airPlayViaSystem = viaSystem
        defaults.set(viaSystem, forKey: airPlayViaSystemKey)
        if viaSystem {
            stopSendingAirPlay()
            browser.stop()
            receivers = []
        } else {
            browser.start()
        }
    }

    /// Ends all streams at once. Also used when the app quits.
    func stopSendingAirPlay() {
        guard !receiverStates.isEmpty else { return }
        // First the level, then the stop: the Mac's own output is audible again right after it.
        restoreLocalVolume()
        engine.shutDown()
        engineChanged([:])
    }

    /// Back to the level the Mac had before sending started.
    private func restoreLocalVolume() {
        if let level = localVolumeBeforeAirPlay, volumeAvailable {
            AudioSystem.setVolume(controlDevice, level)
            volume = level
        }
        localVolumeBeforeAirPlay = nil
        receiverBaseVolumes = [:]
        defaults.removeObject(forKey: localVolumeKey)
    }

    /// The app ended while it was sending: the Mac's level may still be where the volume keys
    /// left it for the speakers.
    private func restoreLocalVolumeAfterCrash() {
        guard let level = defaults.object(forKey: localVolumeKey) as? Double else { return }
        defaults.removeObject(forKey: localVolumeKey)
        if volumeAvailable { AudioSystem.setVolume(controlDevice, Float(level)) }
        refreshLevel()
    }

    /// The Mac's level relative to where it was when sending started.
    private var masterFactor: Double {
        guard let start = localVolumeBeforeAirPlay, volumeAvailable else { return 1 }
        return Double(volume) / Double(max(start, 0.05))
    }

    /// The volume keys and the slider at the top change the Mac's level; pass that on.
    private func applyMasterToReceivers() {
        let factor = masterFactor
        for (id, state) in receiverStates where state.phase != .failed {
            guard let base = receiverBaseVolumes[id] else { continue }
            let level = min(max(Int((base * factor).rounded()), 0), 100)
            if level != state.volume {
                var changed = state
                changed.volume = level
                receiverStates[id] = changed
                var saved = receiverVolumes
                saved[id] = level
                receiverVolumes = saved
            }
            engine.setVolume(id, muted ? 0 : level)
        }
    }

    private func engineChanged(_ states: [String: AirPlayEngine.Status]) {
        let wasSending = sendingAirPlay
        var merged = states
        // The engine reports 0 while muted; keep showing the level that comes back afterwards.
        for (id, state) in states {
            if let known = receiverStates[id], state.phase != .failed { merged[id]?.volume = known.volume }
            if state.phase == .failed {
                // Show the reason for a while, then list the receiver as idle again.
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                    self?.engine.clearFailure(id)
                }
            }
        }
        receiverStates = merged
        if wasSending, !sendingAirPlay {
            // The Mac plays by itself again in a moment.
            restoreLocalVolume()
        }
    }

    private var receiverVolumes: [String: Int] {
        get { defaults.dictionary(forKey: receiverVolumesKey) as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: receiverVolumesKey) }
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
                    self.airPlayProblem = L("Kontrollzentrum nicht gefunden", "Control Center not found")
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
            onMainRunLoop { self?.refresh() }
        }
    }

    private func refreshSoon() {
        refresh()
        // The default device and the proxy target change asynchronously.
        for delay in [0.25, 1.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                onMainRunLoop { self?.refresh() }
            }
        }
    }

    // MARK: Remembered proxy levels (per target; the driver itself only keeps one level)

    private var savedVolumes: [String: Float] {
        get { (defaults.dictionary(forKey: savedVolumesKey) as? [String: Double])?.mapValues { Float($0) } ?? [:] }
        set { defaults.set(newValue.mapValues { Double($0) }, forKey: savedVolumesKey) }
    }

    private func rememberProxyVolume() {
        // Only while the target is there: with the target unplugged nothing is heard, and what the volume
        // keys do then is not the level the target should come back with.
        guard !holdRemembering, viaProxy, volumeAvailable, let uid = activeOutputUID,
              outputs.contains(where: { $0.uid == uid }) else { return }
        var saved = savedVolumes
        guard saved[uid] != volume else { return }
        saved[uid] = volume
        savedVolumes = saved
    }

    /// A second line behind the driver, which stores its level itself since 4b0fc22: if the proxy comes up
    /// at full level (or zero) after the audio service restarted, put back the last level this app saw
    /// for the current target.
    private func restoreProxyVolume() {
        guard viaProxy, volumeAvailable, let uid = activeOutputUID, let saved = savedVolumes[uid] else { return }
        let atStartupValue = volume >= 0.99 || volume <= 0.001
        guard atStartupValue, abs(volume - saved) > 0.01 else { return }
        AudioSystem.setVolume(controlDevice, saved)
        refreshLevel()
    }
}
