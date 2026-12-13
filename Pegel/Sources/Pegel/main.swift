import AppKit
import SwiftUI

struct PegelApp: App {
    @StateObject private var model = AudioModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            Image(systemName: model.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Renders the menu to a PNG with the live device state. Used to check the design without opening the menu.
@MainActor
enum Snapshot {
    static func write(to path: String, dark: Bool) {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let model = AudioModel()
        let view = MenuView()
            .environmentObject(model)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(dark ? Color(white: 0.17) : Color(white: 0.96)))
            .padding(28)
            .background(dark ? Color(white: 0.07) : Color(white: 0.78))
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("snapshot failed\n".utf8))
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            FileHandle.standardError.write(Data("snapshot failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}

if let index = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > index + 1 {
    let path = CommandLine.arguments[index + 1]
    let dark = CommandLine.arguments.contains("--dark")
    MainActor.assumeIsolated { Snapshot.write(to: path, dark: dark) }
} else {
    PegelApp.main()
}
