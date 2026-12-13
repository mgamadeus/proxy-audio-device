import AppKit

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
    do {
        try tap.start(muteLocalOutput: CommandLine.arguments.contains("--mute")) { buffer in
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
    let report = "input \(tap.inputDescription), \(bytes) bytes = \(String(format: "%.2f", Double(bytes) / 4 / 44100)) s, peak \(peak)"
    print(report)
    try? report.write(toFile: path + ".txt", atomically: true, encoding: .utf8)
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = StatusMenuController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    app.run()
}
