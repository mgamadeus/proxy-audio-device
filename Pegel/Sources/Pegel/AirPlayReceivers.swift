import AppKit
import Foundation
import Network

/// An AirPlay receiver found on the local network.
struct AirPlayReceiver: Equatable {
    /// Stable across address changes: the receiver's device ID, or its name.
    let id: String
    let name: String
    let address: String
    let port: Int
    let txt: [String: String]

    var model: String { txt["model"] ?? txt["am"] ?? "" }
    var requiresPassword: Bool { txt["pw"] == "true" }

    /// Macs and Apple TVs: they want to be paired first (a code on their screen), or only accept
    /// devices of the same Apple account. HomePods and most speakers do not.
    var needsPairing: Bool {
        let text = (txt["flags"] ?? txt["sf"] ?? "0").replacingOccurrences(of: "0x", with: "")
        let flags = UInt64(text, radix: 16) ?? 0
        return flags & 0x208 != 0 || requiresPassword
    }

    /// The TXT record in the form the sender expects (`key=value` pairs, space separated).
    var txtArgument: String {
        txt.filter { !$0.value.isEmpty && !$0.value.contains(" ") && !$0.key.contains(" ") }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
    }

    /// What kind of device it is, for the line below its name.
    var kind: String {
        let model = self.model
        if model.hasPrefix("AudioAccessory") { return "HomePod" }
        if model.hasPrefix("AppleTV") { return "Apple TV" }
        if model.hasPrefix("Mac") || model.hasPrefix("iMac") { return "Mac" }
        return L("AirPlay-Lautsprecher", "AirPlay speaker")
    }

    var symbol: String {
        let model = self.model
        if model.hasPrefix("AudioAccessory") { return "homepod.fill" }
        if model.hasPrefix("AppleTV") { return "appletv.fill" }
        if model.hasPrefix("MacBook") { return "laptopcomputer" }
        if model.hasPrefix("Mac") || model.hasPrefix("iMac") { return "desktopcomputer" }
        return "hifispeaker.fill"
    }
}

enum LocalNetwork {
    struct Interface {
        let address: UInt32
        let mask: UInt32
        let text: String
    }

    static func ipv4Interfaces() -> [Interface] {
        var result: [Interface] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var cursor = list
        while let entry = cursor {
            cursor = entry.pointee.ifa_next
            let flags = Int32(entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  let mask = entry.pointee.ifa_netmask,
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let a = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let m = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            result.append(Interface(address: a.s_addr, mask: m, text: String(cString: inet_ntoa(a))))
        }
        return result
    }

    /// The local address on the receiver's subnet. The sender must bind to it: with a VPN active
    /// it would otherwise pick the VPN interface.
    static func localAddress(reaching ip: String) -> String? {
        var target = in_addr()
        guard inet_pton(AF_INET, ip, &target) == 1 else { return nil }
        return ipv4Interfaces().first { $0.mask != 0 && $0.mask != UInt32.max
            && ($0.address & $0.mask) == (target.s_addr & $0.mask) }?.text
    }

    static func isOwnAddress(_ ip: String) -> Bool {
        ipv4Interfaces().contains { $0.text == ip }
    }

    /// The Mac's own name as its AirPlay receiver announces it.
    static var ownName: String {
        (Host.current().localizedName ?? "").replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}

/// Browses Bonjour for AirPlay receivers. Use from the main thread.
final class AirPlayBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    var onChange: (([AirPlayReceiver]) -> Void)?
    private(set) var receivers: [AirPlayReceiver] = []
    /// Only for checks: this Mac's own AirPlay receiver is normally left out.
    var includesThisMac = false

    private var browser = NetServiceBrowser()
    private var lastStart = Date.distantPast
    private var services: [NetService] = []
    /// By service name: Bonjour reports a service anew after sleep or a change of network, as another
    /// object and often without taking back the old one.
    private var resolved: [String: AirPlayReceiver] = [:]
    private var running = false
    /// The owner of the browser wants it to search (start was called, stop was not).
    private var wanted = false
    /// After a restart the old list stays until the new search had time to answer.
    private var holdUntil = Date.distantPast
    private var restartPending = false
    private var localAddresses: [String] = []
    private let pathMonitor = NWPathMonitor()
    private var wakeObserver: NSObjectProtocol?

    override init() {
        super.init()
        // What was found before sleep or in another network is not there any more, and the system does not
        // reliably take it back: search afresh after waking and whenever the Mac's addresses change.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRestart(after: 3)
        }
        localAddresses = LocalNetwork.ipv4Interfaces().map(\.text).sorted()
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let now = LocalNetwork.ipv4Interfaces().map(\.text).sorted()
                guard now != self.localAddresses else { return }
                self.localAddresses = now
                self.scheduleRestart(after: 2)
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "net.gerdan.Pegel.path"))
    }

    deinit {
        pathMonitor.cancel()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }

    func start() {
        wanted = true
        guard !running else { return }
        running = true
        lastStart = Date()
        browser = NetServiceBrowser()
        browser.delegate = self
        browser.searchForServices(ofType: "_airplay._tcp.", inDomain: "local.")
    }

    /// Nothing found: search afresh. A search begun without the Local Network permission stays
    /// empty, also after the permission has been given.
    func restartIfEmpty() {
        guard receivers.isEmpty, Date().timeIntervalSince(lastStart) > 5 else { return }
        restart()
    }

    func stop() {
        wanted = false
        halt()
    }

    /// Forgets everything found and searches anew. The list shown changes once, a few seconds later,
    /// from the old one to what the new search found.
    func restart() {
        guard wanted else { return }
        halt()
        holdUntil = Date().addingTimeInterval(4)
        start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) { [weak self] in self?.publish() }
    }

    private func scheduleRestart(after seconds: Double) {
        guard wanted, !restartPending else { return }
        restartPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.restartPending = false
            self?.restart()
        }
    }

    private func halt() {
        guard running else { return }
        running = false
        browser.stop()
        services.forEach { $0.stop() }
        services = []
        resolved = [:]
    }

    private func key(_ service: NetService) -> String { service.name + "|" + service.domain }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        // The same service reported again replaces the earlier report.
        for old in services where key(old) == key(service) { old.stop() }
        services.removeAll { key($0) == key(service) }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 8)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        services.filter { key($0) == key(service) }.forEach { $0.stop() }
        services.removeAll { key($0) == key(service) }
        resolved[key(service)] = nil
        publish()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        NSLog("Pegel: AirPlay search failed: \(errorDict)")
        running = false
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services.contains(where: { $0 === sender }) else { return }
        update(sender)
        sender.startMonitoring()
    }

    func netService(_ sender: NetService, didUpdateTXTRecord data: Data) {
        guard services.contains(where: { $0 === sender }) else { return }
        update(sender)
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        // Try again later: receivers asleep answer slowly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self, weak sender] in
            guard let self, let sender, self.services.contains(where: { $0 === sender }) else { return }
            sender.resolve(withTimeout: 8)
        }
    }

    private func update(_ service: NetService) {
        guard let address = ipv4Address(of: service) else { return }
        var txt: [String: String] = [:]
        if let data = service.txtRecordData() {
            for (key, value) in NetService.dictionary(fromTXTRecord: data) {
                txt[key] = String(data: value, encoding: .utf8) ?? ""
            }
        }
        // Names from Bonjour can contain no-break spaces.
        let name = service.name.replacingOccurrences(of: "\u{00A0}", with: " ")
        // This Mac is an AirPlay receiver too; sending its own sound to itself would loop. By address, and
        // by name as well: an address resolved in the network before is not the Mac's own any more.
        guard includesThisMac || !(LocalNetwork.isOwnAddress(address) || name == LocalNetwork.ownName) else {
            resolved[key(service)] = nil
            publish()
            return
        }
        resolved[key(service)] = AirPlayReceiver(id: txt["deviceid"] ?? name, name: name,
                                                              address: address, port: service.port, txt: txt)
        publish()
    }

    private func ipv4Address(of service: NetService) -> String? {
        for data in service.addresses ?? [] {
            let text: String? = data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress, raw.count >= MemoryLayout<sockaddr_in>.size,
                      base.assumingMemoryBound(to: sockaddr.self).pointee.sa_family == sa_family_t(AF_INET) else { return nil }
                return String(cString: inet_ntoa(base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr))
            }
            if let text { return text }
        }
        return nil
    }

    private func publish() {
        guard Date() >= holdUntil else { return }
        // One entry per receiver, also if it is announced under two service names.
        let unique = Dictionary(resolved.values.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let list = unique.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard list != receivers else { return }
        receivers = list
        onChange?(list)
    }
}
