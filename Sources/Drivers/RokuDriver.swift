import Foundation
import Observation

/// Roku External Control Protocol: plain HTTP on port 8060, no pairing.
@MainActor
@Observable
final class RokuDriver: TVDriver {
    struct KeyCapabilities: Equatable {
        var isTV: Bool?
        var playerVolume: Bool?
        var playerPower: Bool?

        // These flags describe streaming players. Older firmware may omit either.
        var supportsVolume: Bool { isTV == true || playerVolume != false }
        var supportsPower: Bool { isTV == true || playerPower != false }
    }

    private(set) var device: TVDevice
    @ObservationIgnored weak var delegate: TVDriverDelegate?
    private(set) var state: ConnectionState = .idle {
        didSet {
            if oldValue == .connected, state != .connected { availabilityGeneration += 1 }
            if state != oldValue { delegate?.driver(self, didChangeState: state) }
        }
    }

    private var base: URL { URL(string: "http://\(device.host):8060")! }
    /// Keypresses must arrive in order, so they go through one serial chain.
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var deviceInfoTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var availabilityGeneration = 0
    @ObservationIgnored private var needsDeviceInfoRetry = false
    private var keyCapabilities = KeyCapabilities()

    init(device: TVDevice) {
        self.device = device
    }

    func connect() {
        generation += 1
        deviceInfoTask?.cancel()
        needsDeviceInfoRetry = false
        state = .connecting
        readDeviceInfo(isRetry: false)
    }

    private func readDeviceInfo(isRetry: Bool) {
        let token = generation
        let url = base.appending(path: "query/device-info")
        deviceInfoTask = Task { [weak self] in
            let data = await LocalHTTP.get(url, timeout: 4)
            guard let self, token == generation else { return }
            deviceInfoTask = nil
            guard let data, let info = RokuDeviceInfo.parse(data),
                  device.rokuIdentity == nil || info.identity != nil else {
                needsDeviceInfoRetry = !isRetry && device.rokuIdentity == nil
                if state == .connecting {
                    state = .failed(String(localized: "Couldn't reach the Roku. Is it on and connected to the same local network?"))
                }
                retryDeviceInfoIfReachable()
                return
            }
            applyDeviceInfo(info)
            if token == generation, !isRetry || state == .connecting { state = .connected }
        }
    }

    private func retryDeviceInfoIfReachable() {
        guard needsDeviceInfoRetry, state == .connected else { return }
        // Consume the retry before starting it so successful commands can keep flowing.
        needsDeviceInfoRetry = false
        readDeviceInfo(isRetry: true)
    }

    func adoptSavedIdentity(_ identity: TVDevice.RokuIdentity) {
        let wasUnidentified = device.rokuIdentity == nil
        device.rokuIdentity = identity
        if wasUnidentified, state == .connected {
            if deviceInfoTask != nil { state = .connecting }
            else { connect() }
        }
    }

    private func applyDeviceInfo(_ info: RokuDeviceInfo) {
        let identity = info.identity
        if let identity, device.rokuIdentity?.matches(identity) == false {
            var occupant = device
            occupant.rokuIdentity = identity
            disconnect()
            delegate?.driver(self, didUpdateDevice: occupant)
            return
        }
        var capabilities = keyCapabilities
        if let isTV = info.fields["is-tv"].flatMap(Bool.init) {
            capabilities.isTV = isTV
        }
        if let volume = info.fields["supports-audio-volume-control"].flatMap(Bool.init) {
            capabilities.playerVolume = volume
        }
        if let power = info.fields["supports-tv-power-control"].flatMap(Bool.init) {
            capabilities.playerPower = power
        }
        if capabilities != keyCapabilities {
            keyCapabilities = capabilities
        }
        var updated = device
        if let name = info.fields["user-device-name"] ?? info.fields["friendly-device-name"] {
            updated.name = name
        }
        updated.model = info.fields["model-name"] ?? device.model
        if let identity {
            updated.rokuIdentity = identity.preservingMissingFields(from: device.rokuIdentity)
        }
        if updated != device {
            device = updated
            delegate?.driver(self, didUpdateDevice: updated)
        }
    }

    nonisolated static func identity(in info: Data) -> TVDevice.RokuIdentity? {
        RokuDeviceInfo.parse(info)?.identity
    }

    func pair() { connect() }
    func submitPairingCode(_ code: String) {}

    func disconnect() {
        generation += 1
        deviceInfoTask?.cancel()
        deviceInfoTask = nil
        needsDeviceInfoRetry = false
        queue?.cancel()
        state = .idle
    }

    func supports(_ key: RemoteKey) -> Bool { keyCapabilities.keyName(key) != nil }

    func send(_ key: RemoteKey) {
        guard let name = keyCapabilities.keyName(key) else { return }
        enqueue("keypress/\(name)", key: key)
    }

    func sendInteractive(_ key: RemoteKey, request: RemoteInputRequest) async {
        guard state == .connected, !request.isCancelled, !Task.isCancelled,
              let name = keyCapabilities.keyName(key) else { return }
        let operation = enqueue("keypress/" + name, key: key, request: request)
        await withTaskCancellationHandler {
            await operation.value
        } onCancel: {
            operation.cancel()
        }
    }

    @discardableResult
    func sendText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        for scalar in text.unicodeScalars {
            let encoded = String(scalar).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            enqueue("keypress/Lit_\(encoded)")
        }
        return true
    }

    func launch(_ launch: TVAppLaunch) {
        enqueue("launch/\(launch.app.launchID)", isCurrent: launch.beginDispatch,
                onResult: { launch.reportRokuResult(accepted: $0) })
    }

    func installedApps() async -> [TVApp]? {
        guard let data = await LocalHTTP.get(base.appending(path: "query/apps")) else { return nil }
        return RokuAppsParser.parse(data).map {
            TVApp(name: $0.name, launchID: $0.id, iconURL: base.appending(path: "query/icon/\($0.id)"))
        }
    }

    @discardableResult
    private func enqueue(_ path: String, key: RemoteKey? = nil, request: RemoteInputRequest? = nil,
                         isCurrent: @escaping @MainActor () -> Bool = { true },
                         onResult: (@MainActor (Bool) -> Void)? = nil) -> Task<Void, Never> {
        if device.rokuIdentity != nil, state != .connecting, state != .connected { connect() }
        let previous = queue
        let token = generation
        // An active hold can resume, but a queued repeat belongs to the connection it entered on.
        let repeatAvailability = request?.requiresCurrentConnection == true ? availabilityGeneration : nil
        // Percent-encoded paths must not be re-encoded by appending(path:).
        let url = URL(string: base.absoluteString + "/" + path)!
        let operation = Task { @MainActor [weak self] in
            var accepted = false
            defer { onResult?(accepted) }
            await previous?.value
            guard let self, !Task.isCancelled, token == self.generation else { return }
            if self.device.rokuIdentity != nil {
                await self.deviceInfoTask?.value
                guard !Task.isCancelled, token == self.generation, self.state == .connected else { return }
            }
            guard isCurrent() else { return }
            if let key, !self.supports(key) { return }
            if let repeatAvailability, repeatAvailability != self.availabilityGeneration { return }
            if let request {
                guard self.state == .connected, request.beginDispatch() else { return }
            }
            let status = await LocalHTTP.post(url, timeout: request == nil ? 3 : 2)
            guard !Task.isCancelled, token == self.generation else { return }
            // Sync can supply a fingerprint while a command from an unidentified Roku is in flight.
            guard self.device.rokuIdentity == nil || self.state == .connected else { return }
            switch status {
            case 200?, 202?, 204?:
                guard request?.isCancelled != true else { return }
                accepted = true
                if self.state != .connected { self.state = .connected }
                self.retryDeviceInfoIfReachable()
            case 403?:
                self.state = .failed(String(localized: "Your Roku is blocking remote apps. On your Roku, go to Settings → System → Advanced system settings. Choose Enabled under Control by mobile apps if available. Otherwise, open Network access under Control by mobile apps or External Control and choose Default. If your local network uses public IP addresses, choose Permissive in the older Network access menu."))
            case nil:
                self.state = .failed(String(localized: "Couldn't reach the Roku."))
            default:
                break
            }
        }
        queue = operation
        return operation
    }
}

extension RokuDriver.KeyCapabilities {
    func keyName(_ key: RemoteKey) -> String? {
        switch key {
        case .power: supportsPower ? "Power" : nil
        case .powerOff: nil
        case .up: "Up"
        case .down: "Down"
        case .left: "Left"
        case .right: "Right"
        case .select: "Select"
        case .back: "Back"
        case .home, .exit: "Home"
        case .menu: nil
        case .info: "Info"
        case .input: isTV == true ? "InputTuner" : nil
        case .search: "Search"
        case .volumeUp: supportsVolume ? "VolumeUp" : nil
        case .volumeDown: supportsVolume ? "VolumeDown" : nil
        case .mute: supportsVolume ? "VolumeMute" : nil
        case .channelUp: isTV == false ? nil : "ChannelUp"
        case .channelDown: isTV == false ? nil : "ChannelDown"
        case .playPause: "Play"
        case .rewind: "Rev"
        case .fastForward: "Fwd"
        case .backspace: "Backspace"
        case .enter: "Enter"
        case .digit(let n): "Lit_\(n)"
        }
    }
}

/// ECP device information consists of fields directly inside the device-info element.
private final class RokuDeviceInfo: NSObject, XMLParserDelegate {
    private(set) var fields: [String: String] = [:]
    private var depth = 0
    private var text = ""
    var identity: TVDevice.RokuIdentity? {
        .init(serialNumber: fields["serial-number"], deviceID: fields["device-id"])
    }

    static func parse(_ data: Data) -> RokuDeviceInfo? {
        let info = RokuDeviceInfo()
        let parser = XMLParser(data: data)
        parser.delegate = info
        return parser.parse() && parser.parserError == nil ? info : nil
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if depth == 0, name != "device-info" { parser.abortParsing(); return }
        depth += 1
        if depth == 2 { text = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if depth == 2 { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if depth == 2 {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { fields[name] = value }
        }
        depth -= 1
    }
}

/// Parses `<apps><app id="12" type="appl" version="…">Netflix</app>…</apps>`.
final class RokuAppsParser: NSObject, XMLParserDelegate {
    private var apps: [(id: String, name: String)] = []
    private var currentID: String?
    private var text = ""

    static func parse(_ data: Data) -> [(id: String, name: String)] {
        let p = RokuAppsParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.apps
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        guard name == "app" else { return }
        // Skip system entries like the TV tuner and HDMI inputs.
        currentID = attributes["type"] == "appl" ? attributes["id"] : nil
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "app", let id = currentID {
            apps.append((id, text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        currentID = nil
    }
}
