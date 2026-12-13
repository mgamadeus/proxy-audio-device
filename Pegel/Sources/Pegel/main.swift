import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = StatusMenuController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    app.run()
}
