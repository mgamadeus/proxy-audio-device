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

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = StatusMenuController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    app.run()
}
