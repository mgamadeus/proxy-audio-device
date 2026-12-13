import AppKit
import ApplicationServices

/// One entry of the system's own Sound menu.
struct SystemSoundEntry: Equatable {
    let name: String
    let selected: Bool
}

/// Reads and operates the Sound menu of macOS through Accessibility.
///
/// AirPlay receivers are not Core Audio devices until the system has selected one, and the
/// API Control Center uses needs Apple-only entitlements. Pressing the entry in the system's
/// menu is the remaining way to let the system switch to one. The menu opens briefly while this runs.
enum SystemSoundMenu {
    enum Failure: Error {
        case notTrusted
        case menuExtraMissing
        case menuDidNotOpen
        case entryMissing
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system dialog that leads to the Accessibility list, if access is missing.
    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Opens the Sound menu, reads all entries as they are, presses the entry called `name` if one
    /// is given and closes the menu again. Blocks for a few tenths of a second; call it off the main thread.
    static func run(pressing name: String?) -> Result<[SystemSoundEntry], Failure> {
        guard isTrusted else { return .failure(.notTrusted) }
        // The Sound item opens the list directly. If it is not in the menu bar, the list is
        // reached through Control Center, which is always there.
        let soundExtra = menuExtra("com.apple.menuextra.sound")
        guard let extra = soundExtra ?? menuExtra("com.apple.menuextra.controlcenter") else {
            return .failure(.menuExtraMissing)
        }
        defer { close(extra) }
        var opened: [AXUIElement]? = entryElements()
        // A press toggles the menu, so only press while it is closed. Retry once: a press that
        // arrives while the menu is still fading out from an earlier use is swallowed.
        for _ in 0..<2 where opened == nil {
            AXUIElementPerformAction(extra, kAXPressAction as CFString)
            if soundExtra == nil {
                guard let details = waitForElement("controlcenter-airplay") else { continue }
                AXUIElementPerformAction(details, kAXPressAction as CFString)
            }
            opened = waitForEntries()
        }
        guard let boxes = opened else { return .failure(.menuDidNotOpen) }
        // The state as it is before anything is pressed. The system shows a new selection only
        // once the receiver has connected, which can take seconds; the caller works that out
        // itself, so the menu can close right after the press.
        let entries = boxes.map { SystemSoundEntry(name: entryName($0), selected: isSelected($0)) }
        if let name {
            guard let box = boxes.first(where: { entryName($0) == normalized(name) }) else {
                return .failure(.entryMissing)
            }
            AXUIElementPerformAction(box, kAXPressAction as CFString)
            Thread.sleep(forTimeInterval: 0.1)
        }
        return .success(entries)
    }

    static func normalized(_ name: String) -> String {
        name.replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    // MARK: Accessibility tree

    private static let entryPrefix = "sound-device-"

    private static func application(_ bundleID: String) -> AXUIElement? {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) else {
            return nil
        }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1)
        return element
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func find(in element: AXUIElement, depth: Int, where matches: (AXUIElement) -> Bool,
                             into result: inout [AXUIElement], firstOnly: Bool) {
        if matches(element) {
            result.append(element)
            if firstOnly { return }
        }
        guard depth > 0 else { return }
        for child in children(element) {
            find(in: child, depth: depth - 1, where: matches, into: &result, firstOnly: firstOnly)
            if firstOnly, !result.isEmpty { return }
        }
    }

    /// An item of the system in the menu bar. Since macOS 26 these belong to MenuBarAgent,
    /// before that to Control Center.
    private static func menuExtra(_ identifier: String) -> AXUIElement? {
        for bundleID in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {
            guard let app = application(bundleID),
                  let bar = attribute(app, "AXExtrasMenuBar") else { continue }
            var found: [AXUIElement] = []
            find(in: bar as! AXUIElement, depth: 4, where: {
                (attribute($0, kAXIdentifierAttribute) as? String) == identifier
            }, into: &found, firstOnly: true)
            if let extra = found.first { return extra }
        }
        return nil
    }

    /// Waits for an element inside the open Control Center window.
    private static func waitForElement(_ identifier: String) -> AXUIElement? {
        for _ in 0..<30 {
            if let controlCenter = application("com.apple.controlcenter") {
                var found: [AXUIElement] = []
                for window in (attribute(controlCenter, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                    find(in: window, depth: 8, where: {
                        (attribute($0, kAXIdentifierAttribute) as? String) == identifier
                    }, into: &found, firstOnly: true)
                }
                if let element = found.first { return element }
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }

    private static func entryElements() -> [AXUIElement]? {
        guard let controlCenter = application("com.apple.controlcenter") else { return nil }
        var found: [AXUIElement] = []
        for window in (attribute(controlCenter, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
            find(in: window, depth: 8, where: {
                ((attribute($0, kAXIdentifierAttribute) as? String) ?? "").hasPrefix(entryPrefix)
            }, into: &found, firstOnly: false)
        }
        return found.isEmpty ? nil : found
    }

    private static func waitForEntries() -> [AXUIElement]? {
        for _ in 0..<30 {
            if let entries = entryElements() { return entries }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }

    private static func entryName(_ element: AXUIElement) -> String {
        let identifier = (attribute(element, kAXIdentifierAttribute) as? String) ?? ""
        return normalized(String(identifier.dropFirst(entryPrefix.count)))
    }

    private static func isSelected(_ element: AXUIElement) -> Bool {
        ((attribute(element, kAXValueAttribute) as? NSNumber)?.intValue ?? 0) != 0
    }

    private static func hasOpenWindow() -> Bool {
        guard let controlCenter = application("com.apple.controlcenter") else { return false }
        return !((attribute(controlCenter, kAXWindowsAttribute) as? [AXUIElement]) ?? []).isEmpty
    }

    private static func close(_ extra: AXUIElement) {
        guard hasOpenWindow() else { return }
        AXUIElementPerformAction(extra, kAXPressAction as CFString)
        for _ in 0..<20 where hasOpenWindow() {
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
}
