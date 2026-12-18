import Foundation

/// LG webOS TVs: SSAP over WebSocket (wss://:3001 on current firmware, ws://:3000 on older).
/// Registration shows an Accept prompt on the TV once; afterwards we reuse the client key.
/// Navigation buttons go over a second "pointer input" socket the TV hands us.
@MainActor
final class LGDriver: TVInputProvider {
    private(set) var device: TVDevice
    weak var delegate: TVDriverDelegate?
    private(set) var state: ConnectionState = .idle {
        didSet { if state != oldValue { delegate?.driver(self, didChangeState: state) } }
    }

    private var socket: LocalWebSocket?
    private var pointer: LocalWebSocket?
    private var nextID = 1
    private var callbacks: [String: ([String: Any]) -> Void] = [:]
    private var playing = true
    /// Presses made while (re)connecting or before the pointer socket is up.
    private var pendingKeys: [RemoteKey] = []
    private var pendingLaunch: TVAppLaunch?
    private var pendingButtons: [RemoteKey] = []
    private var pendingSearchUntil: ContinuousClock.Instant?
    private weak var keyboardSearch: RemoteInputRequest?
    private(set) var inputListTimedOut = false
    private var inputGeneration = 0
    private var requestingPointer = false
    private var pointerRequestID: String?
    private var pointerGeneration = 0
    private var pointerAcquisitionStarted: ContinuousClock.Instant?

    init(device: TVDevice) {
        self.device = device
    }

    func connect() {
        guard device.token != nil else {
            state = .unpaired
            return
        }
        open(secure: true, prompting: false)
    }

    func pair() { open(secure: true, prompting: true) }
    func submitPairingCode(_ code: String) {}

    /// A new source must not inherit keys waiting for registration or the pointer handshake.
    func cancelPendingInput() {
        inputGeneration += 1
        cancelPendingSearch()
        pendingKeys.removeAll()
        pendingButtons.removeAll()
    }

    private func cancelPendingSearch() {
        pendingSearchUntil = nil
        keyboardSearch?.cancel()
        keyboardSearch = nil
    }

    func disconnect() {
        socket?.close()
        invalidatePointerChannel()
        socket = nil
        pointer = nil
        cancelRequests()
        pendingLaunch = nil
        pendingKeys = []
        pendingButtons = []
        requestingPointer = false
        state = .idle
    }

    private func open(secure: Bool, prompting: Bool) {
        socket?.close()
        invalidatePointerChannel()
        inputListTimedOut = false
        cancelRequests()
        let url = URL(string: secure ? "wss://\(device.host):3001" : "ws://\(device.host):3000")!
        let ws = LocalWebSocket(url: url)
        state = .connecting
        var opened = false
        ws.onOpen = { [weak self, weak ws] in
            guard let self, let ws, self.socket === ws else { return }
            opened = true
            self.register(prompting: prompting)
        }
        ws.onText = { [weak self, weak ws] text in
            guard let self, let ws, self.socket === ws, let json = JSON.parse(text) else { return }
            if (json["id"] as? String) == "register_0" {
                self.handleRegistration(json)
            } else if let id = json["id"] as? String, let callback = self.callbacks.removeValue(forKey: id) {
                callback(json["type"] as? String == "error" ? ["returnValue": false] : json["payload"] as? [String: Any] ?? [:])
            }
        }
        ws.onClose = { [weak self, weak ws] _ in
            guard let self, let ws, self.socket === ws else { return }
            self.socket = nil
            self.cancelPendingSearch()
            self.cancelRequests()
            if !opened && secure {
                // Older firmware only speaks plain ws on 3000.
                self.open(secure: false, prompting: prompting)
            } else if self.state == .connected {
                self.state = .idle
            } else if case .pairing = self.state {
                self.state = .failed(String(localized: "The TV didn't accept the connection."))
            } else {
                self.state = .failed(String(localized: "Couldn't reach the TV. Is it on and connected to the same local network?"))
            }
        }
        socket = ws
        ws.start()
    }

    private func register(prompting: Bool) {
        var payload: [String: Any] = [
            "forcePairing": false,
            "pairingType": "PROMPT",
            "manifest": [
                "appVersion": "1.1",
                "manifestVersion": 1,
                "permissions": Self.permissions,
            ],
        ]
        if let key = device.token { payload["client-key"] = key }
        else if !prompting {
            // Never trigger the TV prompt unless the user asked to pair.
            socket?.close()
            state = .unpaired
            return
        }
        socket?.send(json: ["type": "register", "id": "register_0", "payload": payload])
    }

    @discardableResult
    private func handleRegistration(_ json: [String: Any]) -> Bool {
        let payload = json["payload"] as? [String: Any]
        switch json["type"] as? String {
        case "response":
            if (payload?["pairingType"] as? String) == "PROMPT" { state = .pairing(.acceptOnTV) }
            return false
        case "registered":
            if let key = payload?["client-key"] as? String, key != device.token {
                device.token = key
                delegate?.driver(self, didUpdateDevice: device)
            }
            state = .connected
            openPointerSocket()
            let queued = pendingKeys
            pendingKeys = []
            queued.forEach(send)
            if let app = pendingLaunch {
                pendingLaunch = nil
                launch(app)
            }
            return true
        case "error":
            cancelPendingSearch()
            if device.token != nil {
                device.token = nil
                delegate?.driver(self, didUpdateDevice: device)
            }
            socket?.close()
            socket = nil
            state = .failed(String(localized: "The TV rejected the connection. Try pairing again."))
            return false
        default:
            return false
        }
    }

    @discardableResult
    private func request(_ uri: String, _ payload: [String: Any] = [:], completion: (([String: Any]) -> Void)? = nil) -> String? {
        guard let socket else { return nil }
        let (id, message) = requestMessage(uri, payload)
        if let completion { callbacks[id] = completion }
        socket.send(json: message)
        return id
    }

    private func requestMessage(_ uri: String, _ payload: [String: Any]) -> (String, [String: Any]) {
        let id = "req_\(nextID)"
        nextID += 1
        return (id, ["type": "request", "id": id, "uri": uri, "payload": payload])
    }

    private func cancelRequests() {
        let pending = callbacks.values
        callbacks.removeAll()
        for complete in pending { complete([:]) }
    }

    private func read(_ uri: String, timeout: Duration = .seconds(4),
                      onTimeout: (() -> Void)? = nil) async -> [String: Any]? {
        guard let result = await reply(uri, timeout: timeout, onTimeout: onTimeout),
              result["returnValue"] as? Bool != false else { return nil }
        return result
    }

    /// Keep explicit rejections distinct from a missing acknowledgement.
    private func reply(_ uri: String, _ payload: [String: Any] = [:],
                       timeout: Duration = .seconds(4), onTimeout: (() -> Void)? = nil) async -> [String: Any]? {
        guard state.isConnected, let socket, socket.isReady, !Task.isCancelled else { return nil }
        let (id, message) = requestMessage(uri, payload)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let expiry = Task { [weak self] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    guard let complete = self?.callbacks.removeValue(forKey: id) else { return }
                    onTimeout?()
                    complete([:])
                }
                callbacks[id] = { result in
                    expiry.cancel()
                    continuation.resume(returning: result.isEmpty ? nil : result)
                }
                socket.send(json: message)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.callbacks.removeValue(forKey: id)?([:]) }
        }
    }

    private func invalidatePointerChannel() {
        cancelPendingSearch()
        pointerGeneration += 1
        if let pointerRequestID { callbacks.removeValue(forKey: pointerRequestID) }
        pointerRequestID = nil
        requestingPointer = false
        pointerAcquisitionStarted = nil
        pointer?.close()
        pointer = nil
        pendingButtons = []
    }

    private func openPointerSocket() {
        if let started = pointerAcquisitionStarted, pointer?.isReady != true,
           ContinuousClock.now - started >= .seconds(4) { invalidatePointerChannel() }
        guard pointer == nil, !requestingPointer, let control = socket else { return }
        let generation = pointerGeneration
        requestingPointer = true
        pointerAcquisitionStarted = .now
        pointerRequestID = request("ssap://com.webos.service.networkinput/getPointerInputSocket") { [weak self] payload in
            guard let self, self.socket === control, self.pointerGeneration == generation else { return }
            self.requestingPointer = false
            self.pointerRequestID = nil
            guard let path = payload["socketPath"] as? String, let url = URL(string: path) else {
                self.cancelPendingSearch()
                self.pointerAcquisitionStarted = nil
                return
            }
            let ws = LocalWebSocket(url: url)
            ws.onOpen = { [weak self, weak ws] in
                guard let self, let ws, self.pointer === ws, self.state.isConnected else { return }
                self.pointerAcquisitionStarted = nil
                if let deadline = self.pendingSearchUntil {
                    self.pendingSearchUntil = nil
                    if deadline > .now { self.send(.search) }
                }
                // Keep keys cancellable until the handshake completes.
                let queued = self.pendingButtons
                self.pendingButtons = []
                queued.forEach(self.send)
            }
            ws.onClose = { [weak self, weak ws] _ in
                guard let self, self.pointer === ws else { return }
                self.pointer = nil
                self.cancelPendingSearch()
                self.pointerAcquisitionStarted = nil
                self.pendingButtons = []
            }
            self.pointer = ws
            ws.start()
        }
    }

    static func supportsKey(_ key: RemoteKey) -> Bool { key != .powerOff }
    func supports(_ key: RemoteKey) -> Bool { Self.supportsKey(key) }

    func send(_ key: RemoteKey) {
        // Input opens a local picker. Never enqueue a source change across connections.
        guard key != .input else { return }
        // Search changes focus. Give it one bounded connection attempt, never the
        // ordinary key queue that can resume on a later press.
        if key == .search {
            cancelPendingSearch()
            if !state.isConnected || pointer?.isReady != true {
                guard device.token != nil else { return }
                if state.isConnected { openPointerSocket() }
                else if socket == nil { open(secure: true, prompting: false) }
                pendingSearchUntil = .now + .seconds(4)
                return
            }
        }
        if key == .backspace || key == .enter, waitingForSearch { return }
        guard state == .connected else {
            guard device.token != nil else { return }
            if pendingKeys.count < 10 { pendingKeys.append(key) }
            if socket == nil { open(secure: true, prompting: false) }
            return
        }
        switch key {
        case .power: request("ssap://system/turnOff")
        case .backspace: request("ssap://com.webos.service.ime/deleteCharacters", ["count": 1])
        case .enter: request("ssap://com.webos.service.ime/sendEnterKey")
        default:
            guard let name = key == .playPause ? (playing ? "PAUSE" : "PLAY") : Self.buttonName(key) else { return }
            guard let pointer, pointer.isReady else {
                openPointerSocket()
                if pendingButtons.count < 10 { pendingButtons.append(key) }
                return
            }
            pointer.send("type:button\nname:\(name)\n\n")
            if key == .playPause { playing.toggle() }
        }
    }

    func sendInteractive(_ key: RemoteKey, request: RemoteInputRequest) async {
        if key == .backspace {
            guard state == .connected, !waitingForSearch, request.canDispatch, let controlSocket = socket else { return }
            let (_, message) = requestMessage("ssap://com.webos.service.ime/deleteCharacters", ["count": 1])
            await controlSocket.sendAndWait(json: message, beginDispatch: request.beginDispatch)
            return
        }
        _ = await sendPointerButton(key, request: request)
    }

    func sendKeyboardNavigation(_ key: RemoteKey, request: RemoteInputRequest) async -> Bool {
        guard key.isKeyboardNavigation else { return false }
        if key == .search {
            guard state.isConnected, request.canDispatch else { return false }
            cancelPendingSearch()
            openPointerSocket()
            keyboardSearch = request
        }
        defer { if keyboardSearch === request { keyboardSearch = nil } }
        return await sendPointerButton(key, request: request, keyboardNavigation: true)
    }

    private func sendPointerButton(_ key: RemoteKey, request: RemoteInputRequest,
                                   keyboardNavigation: Bool = false) async -> Bool {
        guard state == .connected, request.canDispatch, let controlSocket = socket,
              let name = Self.buttonName(key) else { return false }
        let packet = "type:button\nname:\(name)\n\n"
        // The cap's initial tap can recover the pointer. Repeats use a ready socket only.
        if request.requiresCurrentConnection {
            guard let pointer else { return false }
            return await pointer.sendReportingResult(packet, beginDispatch: request.beginDispatch)
        }
        let deliberate = keyboardNavigation || key == .select || key == .back || key == .home
        let deadline = ContinuousClock.now + .seconds(4)
        enum Acquisition { case notAttempted, waiting, requested }
        var acquisition = Acquisition.notAttempted
        var discardRecoveryDirection = false
        let generation = inputGeneration
        while state == .connected, socket === controlSocket, generation == inputGeneration, request.canDispatch {
            if let pointer, pointer.isReady {
                guard !discardRecoveryDirection else { return false }
                let sent = await pointer.sendReportingResult(packet, beginDispatch: request.beginDispatch)
                return sent && socket === controlSocket && self.pointer === pointer && request.canDispatch
            } else if pointer == nil || keyboardNavigation {
                if !deliberate { discardRecoveryDirection = true }
                if acquisition != .requested, acquisition != .waiting || !requestingPointer,
                   ContinuousClock.now < deadline {
                    let previousRequestID = pointerRequestID
                    openPointerSocket()
                    // A deliberate press can still replace a request it only joined.
                    acquisition = deliberate && pointerRequestID == previousRequestID ? .waiting : .requested
                }
                // Movement also waits through bounded acquisition, but its
                // recovery-triggering key is discarded when the channel becomes ready.
            }
            // Keep valid one-shots through channel creation/handshake. Lift cancels
            // movement; lifecycle/session cancellation also invalidates one-shots.
            guard ContinuousClock.now < deadline else {
                // Make navigation unavailable without erasing credentials or reporting
                // a failed primary address, which would trigger network rediscovery.
                disconnect()
                return false
            }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return false }
        }
        return false
    }

    var supportsCursor: Bool { true }

    func sendCursor(_ command: CursorCommand, request input: RemoteInputRequest) async -> Bool {
        guard state == .connected, !input.isCancelled, !Task.isCancelled,
              let command = command.bounded, let control = socket else { return false }
        if case let .move(dx, dy) = command {
            guard max(abs(dx), abs(dy)) <= CursorCommand.maximumPacketDelta + 0.001 else { return false }
        }
        if pointer?.isReady != true {
            openPointerSocket()
            let generation = pointerGeneration
            // Never replay a drag after recovering a socket. A new gesture can try again.
            guard !command.isContinuous else { return false }
            let deadline = ContinuousClock.now + .seconds(4)
            while pointer?.isReady != true {
                guard state == .connected, socket === control, !input.isCancelled,
                      !Task.isCancelled, pointerGeneration == generation else { return false }
                guard ContinuousClock.now < deadline else {
                    invalidatePointerChannel()
                    return false
                }
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return false }
            }
        }
        guard state == .connected, socket === control, !input.isCancelled,
              !Task.isCancelled, let pointer, pointer.isReady else { return false }
        let packet: String
        switch command {
        case .move(let dx, let dy):
            packet = "type:move\ndx:\(Self.coordinate(dx))\ndy:\(Self.coordinate(dy))\ndown:0\n\n"
        case .scroll(let dx, let dy):
            packet = "type:scroll\ndx:\(Self.coordinate(dx))\ndy:\(Self.coordinate(dy))\n\n"
        case .click: packet = "type:click\n\n"
        case .back: packet = "type:button\nname:BACK\n\n"
        case .home: packet = "type:button\nname:HOME\n\n"
        }
        let sent = await pointer.sendReportingResult(packet)
        guard socket === control, self.pointer === pointer, state == .connected else { return false }
        if !sent { invalidatePointerChannel() }
        return sent && !input.isCancelled
    }

    private static func coordinate(_ value: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // Other editors can open while the remote's Search is still waiting for the pointer.
    private var waitingForSearch: Bool {
        (pendingSearchUntil.map { $0 > .now } ?? false) || keyboardSearch?.canDispatch == true
    }

    @discardableResult
    func sendText(_ text: String) -> Bool {
        guard !waitingForSearch else { return false }
        return request("ssap://com.webos.service.ime/insertText", ["text": text, "replace": 0]) != nil
    }

    func launch(_ launch: TVAppLaunch) {
        guard launch.isCurrent() else { return }
        cancelPendingSearch()
        guard state == .connected else {
            guard device.token != nil else { return }
            pendingLaunch = launch
            if socket == nil { open(secure: true, prompting: false) }
            return
        }
        guard socket?.isReady == true, launch.beginDispatch() else { return }
        request("ssap://system.launcher/launch", ["id": launch.app.launchID])
    }

    func externalInputs() async -> [TVInput]? {
        inputListTimedOut = false
        guard let control = socket,
              let result = await read("ssap://tv/getExternalInputList", onTimeout: { [weak self] in
                  self?.inputListTimedOut = true
              }),
              let devices = result["devices"] as? [[String: Any]], socket === control else { return nil }
        // A connected cable does not mean that port is on screen. Some TVs omit app IDs.
        var foreground: String?
        if devices.contains(where: { $0["appId"] as? String != nil }) {
            let info = await read("ssap://com.webos.applicationManager/getForegroundAppInfo",
                                  timeout: .milliseconds(800))
            foreground = info?["appId"] as? String
        }
        guard socket === control, !Task.isCancelled else { return nil }
        return Self.parseInputs(devices, foreground: foreground)
    }

    static func parseInputs(_ devices: [[String: Any]], foreground: String?) -> [TVInput] {
        var seen = Set<String>()
        var matches = Set<String>()
        var inputs: [TVInput] = []
        for device in devices {
            guard let id = device["id"] as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let foreground, !foreground.isEmpty, device["appId"] as? String == foreground { matches.insert(id) }
            guard seen.insert(id).inserted else { continue }
            var port = id.replacingOccurrences(of: "_", with: " ")
            if port.hasPrefix("HDMI"), port.dropFirst(4).first?.isNumber == true {
                port = "HDMI " + port.dropFirst(4)
            }
            let name = ["label", "deviceName"].compactMap { key in
                (device[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.first { !$0.isEmpty && $0.caseInsensitiveCompare(port) != .orderedSame && $0 != id }
            inputs.append(TVInput(id: id, port: port, name: name, isCurrent: false))
        }
        if matches.count == 1, let index = inputs.firstIndex(where: { matches.contains($0.id) }) {
            inputs[index].isCurrent = true
        }
        return inputs
    }

    func switchInput(to input: TVInput) async -> TVInputSwitchResult {
        guard state.isConnected, socket?.isReady == true, !Task.isCancelled else { return .rejected }
        let result = await reply("ssap://tv/switchInput", ["inputId": input.id])
        guard let accepted = result?["returnValue"] as? Bool else { return .unconfirmed }
        return accepted ? .switched : .rejected
    }

    func installedApps() async -> [TVApp]? {
        guard let payload = await read("ssap://com.webos.applicationManager/listLaunchPoints"),
              let points = payload["launchPoints"] as? [[String: Any]] else { return nil }
        return points.compactMap { p in
            guard let id = p["id"] as? String, let title = p["title"] as? String else { return nil }
            let icon = (p["largeIcon"] as? String ?? p["icon"] as? String).flatMap(URL.init(string:))
            return TVApp(name: title, launchID: id, iconURL: icon)
        }
    }

    private static func buttonName(_ key: RemoteKey) -> String? {
        switch key {
        case .up: "UP"
        case .down: "DOWN"
        case .left: "LEFT"
        case .right: "RIGHT"
        case .select: "ENTER"
        case .back: "BACK"
        case .home: "HOME"
        case .menu: "MENU"
        case .info: "INFO"
        case .search: "SEARCH"
        case .exit: "EXIT"
        case .volumeUp: "VOLUMEUP"
        case .volumeDown: "VOLUMEDOWN"
        case .mute: "MUTE"
        case .channelUp: "CHANNELUP"
        case .channelDown: "CHANNELDOWN"
        case .rewind: "REWIND"
        case .fastForward: "FASTFORWARD"
        case .digit(let n): "\(n)"
        default: nil
        }
    }

    private static let permissions = [
        "APP_TO_APP", "CLOSE", "CONTROL_AUDIO", "CONTROL_DISPLAY", "CONTROL_INPUT_JOYSTICK",
        "CONTROL_INPUT_MEDIA_PLAYBACK", "CONTROL_INPUT_MEDIA_RECORDING", "CONTROL_INPUT_TEXT", "CONTROL_INPUT_TV",
        "CONTROL_MOUSE_AND_KEYBOARD", "CONTROL_POWER", "CONTROL_TV_SCREEN", "LAUNCH", "LAUNCH_WEBAPP",
        "READ_APP_STATUS", "READ_COUNTRY_INFO", "READ_CURRENT_CHANNEL", "READ_INPUT_DEVICE_LIST",
        "READ_INSTALLED_APPS", "READ_LGE_SDX", "READ_LGE_TV_INPUT_EVENTS", "READ_NETWORK_STATE",
        "READ_NOTIFICATIONS", "READ_POWER_STATE", "READ_RUNNING_APPS", "READ_SETTINGS", "READ_TV_CHANNEL_LIST",
        "READ_TV_CURRENT_TIME", "READ_UPDATE_INFO", "SEARCH", "TEST_OPEN", "TEST_PROTECTED", "TEST_SECURE",
        "UPDATE_FROM_REMOTE_APP", "WRITE_NOTIFICATION_ALERT", "WRITE_NOTIFICATION_TOAST", "WRITE_SETTINGS",
    ]
}
