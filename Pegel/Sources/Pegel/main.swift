import AppKit
import CoreAudio
import ServiceManagement

// The menu bar mark as a picture, to look at it without the menu bar (black on white, 12 times its size):
//   Pegel --menu-icon <level 0-100 | none> <muted 0|1> <file.png>
if let index = CommandLine.arguments.firstIndex(of: "--menu-icon"), CommandLine.arguments.count > index + 3 {
    let level = Float(CommandLine.arguments[index + 1]).map { $0 / 100 }
    let icon = MenuBarIcon.knob(level: level, muted: CommandLine.arguments[index + 2] == "1")
    let side = 18 * 12
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()
    icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.current = nil
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 3]))
    exit(0)
}

// The audio devices as the app sees them:
//   Pegel --devices
if CommandLine.arguments.contains("--devices") {
    let output = AudioSystem.defaultDevice(input: false), input = AudioSystem.defaultDevice(input: true)
    for device in AudioSystem.allDevices().compactMap(AudioSystem.info) {
        let transport = withUnsafeBytes(of: device.transport.bigEndian) { String(bytes: $0, encoding: .ascii) ?? "?" }
        let level = AudioSystem.hasVolume(device.id) ? "\(Int(((AudioSystem.volume(device.id) ?? 0) * 100).rounded())) %" : "no level"
        print(device.id == output ? "out>" : "    ", device.id == input ? "in>" : "   ", device.name, "|", device.uid, "|", transport,
              "|", device.hasOutput ? "output" : "", device.hasInput ? "input" : "", "|", level)
    }
    print("proxy target:", ProxyControl.targetUID() ?? "-")
    exit(0)
}

// Start at login, from the command line (run the binary inside the installed bundle):
//   Pegel --login-item on | off | status
if let index = CommandLine.arguments.firstIndex(of: "--login-item") {
    let service = SMAppService.mainApp
    do {
        switch CommandLine.arguments.dropFirst(index + 1).first {
        case "on": try service.register()
        case "off": try service.unregister()
        default: break
        }
    } catch {
        print("failed:", error.localizedDescription)
    }
    let names: [SMAppService.Status: String] = [.enabled: "enabled", .notRegistered: "not registered",
                                                .requiresApproval: "requires approval", .notFound: "not found"]
    print("login item:", names[service.status] ?? "unknown", "|", Bundle.main.bundlePath)
    exit(service.status == .enabled || CommandLine.arguments.contains("off") ? 0 : 1)
}

// Checks of the system Sound menu access from the command line:
//   Pegel --system-sound list
//   Pegel --system-sound press "<entry name>"
if let index = CommandLine.arguments.firstIndex(of: "--system-sound") {
    let rest = Array(CommandLine.arguments.dropFirst(index + 1))
    let name = rest.first == "press" ? rest.dropFirst().first : nil
    switch SystemSoundMenu.run(pressing: name) {
    case .success(let entries):
        for entry in entries { print(entry.selected ? "[x]" : "[ ]", entry.name) }
        exit(0)
    case .failure(let failure):
        print("failed:", failure)
        exit(1)
    }
}

// Check of the system audio capture:
//   Pegel --tap-capture <seconds> <file.raw> [--mute]     (44.1 kHz s16le stereo)
if let index = CommandLine.arguments.firstIndex(of: "--tap-capture"), CommandLine.arguments.count > index + 2 {
    let seconds = Double(CommandLine.arguments[index + 1]) ?? 3
    let path = CommandLine.arguments[index + 2]
    FileManager.default.createFile(atPath: path, contents: nil)
    guard let file = FileHandle(forWritingAtPath: path) else { print("cannot write", path); exit(1) }
    let tap = SystemAudioTap()
    var bytes = 0
    var peak: Int16 = 0
    var firstMs = 0.0
    var lastMs = 0.0
    var gaps: [String] = []
    do {
        try tap.start(muteLocalOutput: CommandLine.arguments.contains("--mute")) { buffer in
            let now = Date().timeIntervalSince1970 * 1000
            if bytes == 0 { firstMs = now - Double(buffer.count) / 4 / 44.1 }
            if lastMs > 0, now - lastMs > 50 { gaps.append("\(Int(lastMs - firstMs))+\(Int(now - lastMs))") }
            lastMs = now
            file.write(Data(buffer))
            bytes += buffer.count
            for sample in buffer.bindMemory(to: Int16.self) where abs(Int32(sample)) > Int32(peak) {
                peak = Int16(clamping: abs(Int32(sample)))
            }
        }
    } catch {
        print("tap failed:", error)
        exit(1)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    tap.stop()
    let report = "input \(tap.inputDescription), \(bytes) bytes = \(String(format: "%.2f", Double(bytes) / 4 / 44100)) s, peak \(peak), first_ms \(Int(firstMs)), span_ms \(Int(lastMs - firstMs)), gaps(at+length ms) \(gaps.prefix(12).joined(separator: " "))"
    print(report)
    try? report.write(toFile: path + ".txt", atomically: true, encoding: .utf8)
    exit(0)
}

// Check of the AirPlay sender without the menu:
//   Pegel --airplay-test <seconds> --receiver <name> [--receiver <name> …] [--volume 15] [--delay 500]
//         [--file tone.raw] [--list]
// Without --file the system audio is sent (and the normal output is silent meanwhile).
if let index = CommandLine.arguments.firstIndex(of: "--airplay-test") {
    signal(SIGPIPE, SIG_IGN)
    let arguments = CommandLine.arguments
    func values(_ flag: String) -> [String] {
        arguments.indices.filter { arguments[$0] == flag && $0 + 1 < arguments.count }.map { arguments[$0 + 1] }
    }
    let seconds = Double(arguments.count > index + 1 ? arguments[index + 1] : "") ?? 6
    let names = values("--receiver")
    let volume = Int(values("--volume").first ?? "") ?? 15
    let browser = AirPlayBrowser()
    browser.includesThisMac = arguments.contains("--include-self")
    browser.start()
    RunLoop.main.run(until: Date().addingTimeInterval(3))
    for receiver in browser.receivers {
        print("found: \(receiver.name) | \(receiver.address):\(receiver.port) | \(receiver.model) | id \(receiver.id)")
    }
    // --search-again <n>: search anew n times, as after waking or a change of network, and list again
    // (no receiver may appear twice, none may stay that is gone).
    for round in 0..<(Int(values("--search-again").first ?? "") ?? 0) {
        browser.restart()
        RunLoop.main.run(until: Date().addingTimeInterval(6))
        print("after search \(round + 2): \(browser.receivers.count) receivers, \(Set(browser.receivers.map(\.id)).count) different")
        for receiver in browser.receivers { print("found: \(receiver.name) | \(receiver.address):\(receiver.port) | id \(receiver.id)") }
    }
    if arguments.contains("--list") { exit(0) }
    let engine = AirPlayEngine()
    engine.verbose = true
    if let delay = Double(values("--delay").first ?? "") { engine.delayMs = delay }
    if let file = values("--file").first {
        guard let test = FileSource(path: file, gapSeconds: 1) else { print("cannot read", file); exit(1) }
        engine.makeSource = { test }
    }
    engine.onChange = { states in
        print("state:", states.map { "\($0.key)=\($0.value.phase) vol \($0.value.volume) \($0.value.message ?? "")" }.sorted().joined(separator: "; "))
    }
    engine.onCredentialsRejected = { id in
        print("keys of \(id) rejected, removed")
        AirPlayCredentials.remove(id)
    }
    guard engine.isAvailable, let binary = engine.senderBinary else { print("cliairplay not found"); exit(1) }
    var chosen = names.compactMap { name in browser.receivers.first { $0.name == name } }
    guard chosen.count == names.count else { print("receiver not found"); exit(1) }
    // --manual <name>@<ip>:<port>: a receiver that is not looked up with Bonjour;
    // --manual-flags <hex> gives it the flags of its Bonjour record (0x200: wants pairing).
    var manuals: [AirPlayReceiver] = []
    for manual in values("--manual") {
        let parts = manual.split(whereSeparator: { $0 == "@" || $0 == ":" }).map(String.init)
        guard parts.count == 3, let port = Int(parts[2]) else { print("bad --manual"); exit(1) }
        let txt = values("--manual-flags").first.map { ["flags": $0] } ?? [:]
        manuals.append(AirPlayReceiver(id: parts[0], name: parts[0], address: parts[1], port: port, txt: txt))
    }
    // --pair <name>: pair with a receiver that shows a code; the code is asked for on the terminal.
    // --unpair <name>: forget its keys.
    let known = browser.receivers + manuals
    if let name = values("--unpair").first, let receiver = known.first(where: { $0.name == name }) {
        AirPlayCredentials.remove(receiver.id)
        print("keys of \(name) removed")
        exit(0)
    }
    if let name = values("--pair").first {
        guard let receiver = known.first(where: { $0.name == name }),
              let local = LocalNetwork.localAddress(reaching: receiver.address) else { print("receiver not found"); exit(1) }
        let pairing = AirPlayPairing()
        pairing.run(receiver: receiver, binary: binary, localAddress: local, askCode: { answer in
            print("Code shown on \(receiver.name): ", terminator: "")
            fflush(stdout)
            answer(readLine())
        }, completion: { result in
            switch result {
            case .success(let keys):
                AirPlayCredentials.save(receiver.id, keys)
                print("paired, keys stored (\(keys.count) characters)")
                exit(0)
            case .failure(let failure):
                print("pairing failed: \(failure)")
                exit(1)
            }
        })
        RunLoop.main.run(until: Date().addingTimeInterval(120))
        exit(1)
    }
    chosen += manuals
    guard !chosen.isEmpty else { print("no receiver given"); exit(1) }
    // As in the app: the capture hangs on the output device it was started with.
    let outputListener = AudioSystem.listen(AudioSystem.system, AudioSystem.address(kAudioHardwarePropertyDefaultOutputDevice)) {
        print("default output changed")
        engine.restartSource()
    }
    defer { AudioSystem.remove(outputListener) }
    // --stagger <seconds>: add the receivers one after the other.
    let stagger = Double(values("--stagger").first ?? "") ?? 0
    for (position, receiver) in chosen.enumerated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + stagger * Double(position)) {
            engine.activate(receiver, volume: volume,
                            credentials: receiver.needsPairing ? AirPlayCredentials.load(receiver.id) : nil)
        }
    }
    // --volume-at <seconds>:<percent>: change the volume of the first receiver while playing.
    for change in values("--volume-at") {
        let parts = change.split(separator: ":")
        guard parts.count == 2, let at = Double(parts[0]), let percent = Int(parts[1]) else { continue }
        DispatchQueue.main.asyncAfter(deadline: .now() + at) { engine.setVolume(chosen[0].id, percent) }
    }
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    engine.shutDown()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    exit(0)
}

// A sender process that has gone away must not take the app with it.
signal(SIGPIPE, SIG_IGN)

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = StatusMenuController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    app.run()
}
