import Foundation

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
    private var resolved: [ObjectIdentifier: AirPlayReceiver] = [:]
    private var running = false

    func start() {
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
        stop()
        start()
    }

    func stop() {
        guard running else { return }
        running = false
        browser.stop()
        services.forEach { $0.stop() }
        services = []
        resolved = [:]
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 8)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 === service }
        resolved[ObjectIdentifier(service)] = nil
        publish()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        NSLog("Pegel: AirPlay search failed: \(errorDict)")
        running = false
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        update(sender)
        sender.startMonitoring()
    }

    func netService(_ sender: NetService, didUpdateTXTRecord data: Data) {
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
        // This Mac is an AirPlay receiver too; sending its own sound to itself would loop.
        guard includesThisMac || !LocalNetwork.isOwnAddress(address) else {
            resolved[ObjectIdentifier(service)] = nil
            publish()
            return
        }
        // Names from Bonjour can contain no-break spaces.
        let name = service.name.replacingOccurrences(of: "\u{00A0}", with: " ")
        resolved[ObjectIdentifier(service)] = AirPlayReceiver(id: txt["deviceid"] ?? name, name: name,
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
        let list = resolved.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard list != receivers else { return }
        receivers = list
        onChange?(list)
    }
}
