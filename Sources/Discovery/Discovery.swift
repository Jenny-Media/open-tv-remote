import Foundation
import Network
import Observation

/// Finds TVs three ways, all of them passive — nothing here shows up on a TV screen:
///  1. Bonjour (`_androidtvremote2._tcp`) for Google TV / Android TV.
///  2. SSDP for Roku, Samsung and LG. (iOS only allows this with Apple's multicast
///     entitlement; on macOS and in the simulator it always works.)
///  3. A quick TCP port sweep of the local subnet, which needs no special entitlement.
@MainActor
@Observable
final class Discovery {
    private var scan = DiscoveryScan()
    var found: [DiscoveredTV] { scan.found }
    var completedResults: [DiscoveredTV]? { scan.completed && !localNetworkDenied ? scan.found : nil }
    var isScanning: Bool { scan.id != nil && !scan.completed && !localNetworkDenied }
    /// iOS local network permission was declined (or hasn't been answered yet).
    private(set) var localNetworkDenied = false

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var fallbackTask: Task<Void, Never>?
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var probesStarted = false

    /// Bonjour starts first because it's what surfaces the local network permission prompt.
    /// The SSDP/port probes wait until the browser is ready — probing while the prompt is
    /// still up would just fail and miss every TV.
    func start() {
        stop()
        probesStarted = false
        let id = scan.begin()
        startBonjour(id)
        fallbackTask = Task {
            // If the browser never reports ready (no Wi-Fi, Bonjour hiccup), probe anyway.
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            startProbes(id)
        }
    }

    func stop() {
        scan.stop()
        browser?.cancel()
        browser = nil
        fallbackTask?.cancel()
        fallbackTask = nil
        probeTask?.cancel()
        probeTask = nil
    }

    private func startProbes(_ id: UUID) {
        guard scan.id == id, !probesStarted, browser != nil else { return }
        guard !localNetworkDenied else { return }
        probesStarted = true
        fallbackTask?.cancel()
        probeTask = Task {
            async let ssdp: Void = runSSDP(id)
            async let sweep: Void = runSweep(id)
            _ = await (ssdp, sweep)
            guard !Task.isCancelled, scan.id == id else { return }
            scan.finish(id)
        }
    }

    // MARK: Bonjour

    private func startBonjour(_ id: UUID) {
        let browser = NWBrowser(for: .bonjour(type: "_androidtvremote2._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self, self.scan.id == id else { return }
                for result in results {
                    if case .service(let name, _, _, _) = result.endpoint {
                        self.resolve(result.endpoint, name: name, scanID: id)
                    }
                }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.scan.id == id else { return }
                switch state {
                case .ready:
                    self.localNetworkDenied = false
                    self.startProbes(id)
                case .waiting(let error):
                    // kDNSServiceErr_PolicyDenied: local network access is off for this app.
                    if case .dns(let code) = error, code == -65570 {
                        self.localNetworkDenied = true
                    }
                case .failed:
                    self.startProbes(id)
                default:
                    break
                }
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    /// Bonjour gives us a service name; open (and immediately drop) a plain TCP socket to learn its IP.
    private func resolve(_ endpoint: NWEndpoint, name: String, scanID: UUID) {
        guard scan.startResolving(name, from: scanID) else { return }
        let params = NWParameters.tcp
        (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: params)
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.scan.id == scanID else { return }
                switch state {
                case .ready:
                    if case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint {
                        let ip = Self.string(host)
                        self.scan.add(DiscoveredTV(name: name, brand: .androidTV, host: ip), from: scanID)
                    }
                    connection.cancel()
                case .failed, .cancelled:
                    connection.stateUpdateHandler = nil
                    self.scan.endResolving(name, from: scanID)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
    }

    nonisolated static func string(_ host: NWEndpoint.Host) -> String {
        let raw: String
        switch host {
        case .ipv4(let a): raw = "\(a)"
        case .ipv6(let a): raw = "\(a)"
        case .name(let n, _): raw = n
        @unknown default: raw = "\(host)"
        }
        return String(raw.split(separator: "%").first ?? Substring(raw))
    }

    // MARK: SSDP

    private func runSSDP(_ id: UUID) async {
        let responses = await Task.detached { SSDP.search(timeout: 3) }.value
        guard !Task.isCancelled, scan.id == id else { return }
        await withTaskGroup(of: DiscoveredTV?.self) { group in
            for r in responses {
                group.addTask { await Self.identify(ssdp: r) }
            }
            for await tv in group {
                if let tv { scan.add(tv, from: id) }
            }
        }
    }

    nonisolated private static func identify(ssdp r: SSDP.Response) async -> DiscoveredTV? {
        let st = (r.headers["ST"] ?? r.headers["NT"] ?? "") + " " + (r.headers["USN"] ?? "")
        let server = r.headers["SERVER"] ?? ""
        if st.contains("roku:ecp") || server.contains("Roku") {
            return await rokuInfo(r.ip)
        }
        if st.contains("samsung.com:device:RemoteControlReceiver") {
            return await samsungInfo(r.ip)
        }
        if st.contains("lge-com:service:webos-second-screen") {
            var name = "LG TV"
            if let loc = r.headers["LOCATION"].flatMap(URL.init(string:)), let xml = await LocalHTTP.get(loc) {
                name = XMLText.first("friendlyName", in: xml) ?? name
            }
            return DiscoveredTV(name: name, brand: .lg, host: r.ip)
        }
        return nil
    }

    // MARK: Subnet sweep

    private func runSweep(_ id: UUID) async {
        let hosts = LocalNetwork.subnetHosts()
        guard !hosts.isEmpty else { return }
        for batch in stride(from: 0, to: hosts.count, by: 48).map({ Array(hosts[$0..<min($0 + 48, hosts.count)]) }) {
            if Task.isCancelled { return }
            await withTaskGroup(of: DiscoveredTV?.self) { group in
                for host in batch {
                    group.addTask { await Self.probe(host) }
                }
                for await tv in group {
                    if let tv { scan.add(tv, from: id) }
                }
            }
        }
    }

    nonisolated private static func probe(_ host: String) async -> DiscoveredTV? {
        async let roku = PortProbe.isOpen(host, 8060)
        async let atvRemote = PortProbe.isOpen(host, 6466)
        async let atvPair = PortProbe.isOpen(host, 6467)
        async let samsung = PortProbe.isOpen(host, 8001)
        async let lgPlain = PortProbe.isOpen(host, 3000)
        async let lgSecure = PortProbe.isOpen(host, 3001)
        let (r, a1, a2, s, l1, l2) = await (roku, atvRemote, atvPair, samsung, lgPlain, lgSecure)

        if r, let tv = await rokuInfo(host) { return tv }
        if a1 && a2 {
            var name = "Google TV"
            if let xml = await LocalHTTP.get(URL(string: "http://\(host):8008/ssdp/device-desc.xml")!) {
                name = XMLText.first("friendlyName", in: xml) ?? name
            }
            return DiscoveredTV(name: name, brand: .androidTV, host: host)
        }
        if s, let tv = await samsungInfo(host) { return tv }
        // Both webOS ports open is a strong enough signal (a lone :3000 is often a dev server).
        if l1 && l2 { return DiscoveredTV(name: "LG TV", brand: .lg, host: host) }
        return nil
    }

    nonisolated private static func rokuInfo(_ host: String) async -> DiscoveredTV? {
        guard let data = await LocalHTTP.get(URL(string: "http://\(host):8060/query/device-info")!) else { return nil }
        let name = XMLText.first("user-device-name", in: data)
            ?? XMLText.first("friendly-device-name", in: data)
            ?? "Roku"
        return DiscoveredTV(name: name, brand: .roku, host: host, model: XMLText.first("model-name", in: data),
                            rokuIdentity: RokuDriver.identity(in: data))
    }

    nonisolated private static func samsungInfo(_ host: String) async -> DiscoveredTV? {
        guard let data = await LocalHTTP.get(URL(string: "http://\(host):8001/api/v2/")!),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let info = json["device"] as? [String: Any]
        let name = (info?["name"] as? String) ?? (json["name"] as? String) ?? "Samsung TV"
        let mac = TVDevice.normalizedMACAddress(info?["wifiMac"] as? String)
        return DiscoveredTV(name: XMLText.unescape(name), brand: .samsung, host: host, model: info?["modelName"] as? String, macAddress: mac)
    }
}

enum PortProbe {
    private static let queue = DispatchQueue(label: "freeremote.probe")

    /// TCP connect-and-drop. Nothing is sent, so the TV never notices.
    static func isOpen(_ host: String, _ port: UInt16, timeout: TimeInterval = 0.9) async -> Bool {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            var done = false
            let finish: (Bool) -> Void = { open in
                guard !done else { return }
                done = true
                connection.cancel()
                continuation.resume(returning: open)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .waiting: finish(false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }
}
