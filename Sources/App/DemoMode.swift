#if DEBUG
import Foundation

/// Debug-only fake TV for App Store screenshots and UI work without touching a real TV.
/// Launch with `-demo` (optionally `-padMode keyboard|keypad`, `-demoSheet apps|devices|keyboard|settings`).
/// Simulator-only `-demoLiveActivity YES` opts in to the system Live Activity with the fake TV.
@MainActor
final class DemoDriver: TVInputProvider {
    let device: TVDevice
    weak var delegate: TVDriverDelegate?
    private var delayedConnection: Task<Void, Never>?
    private(set) var state: ConnectionState {
        didSet { delegate?.driver(self, didChangeState: state) }
    }

    init(device: TVDevice) {
        self.device = device
        if DemoMode.showsUnreachableTV {
            state = .failed("The demo TV is unavailable.")
        } else {
            state = device.hasCredentials ? .connected : .unpaired
        }
    }

    func connect() {
        guard !DemoMode.showsUnreachableTV else { return }
        delayedConnection?.cancel()
        let next: ConnectionState = device.hasCredentials ? .connected : .unpaired
        let delay = UserDefaults.standard.integer(forKey: "demoConnectionDelayMS")
        guard delay > 0 else { state = next; return }
        state = .connecting
        delayedConnection = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            self?.delayedConnection = nil
            self?.state = next
        }
    }

    func pair() { state = .pairing(.enterCode(length: 6, error: nil)) }
    func submitPairingCode(_ code: String) {
        guard case .pairing(.enterCode) = state else { return }
        if DemoMode.guideTestProfile != nil, code == "123456" {
            state = .connected
        } else {
            state = .pairing(.enterCode(length: 6, error: String(localized: "Incorrect pairing code.")))
        }
    }
    func disconnect() {
        delayedConnection?.cancel()
        delayedConnection = nil
    }
    func supports(_ key: RemoteKey) -> Bool {
        switch device.brand {
        case .androidTV: return key != .powerOff
        case .lg: return LGDriver.supportsKey(key)
        case .samsung: return SamsungDriver.supportsKey(key)
        case .roku:
            let isTV = !DemoMode.showsRokuPlayer
            let capabilities = RokuDriver.KeyCapabilities(isTV: isTV, playerVolume: false, playerPower: false)
            return capabilities.keyName(key) != nil
        }
    }

    private var activeInput = "com.webos.app.hdmi1"

    func externalInputs() async -> [TVInput]? {
        guard device.brand == .lg, state.isConnected else { return nil }
        return LGDriver.parseInputs([
            ["id": "HDMI_1", "label": "Apple TV", "appId": "com.webos.app.hdmi1"],
            ["id": "HDMI_2", "label": "PlayStation 5", "appId": "com.webos.app.hdmi2"],
            ["id": "HDMI_3", "label": "Cable Box", "appId": "com.webos.app.hdmi3"],
            ["id": "HDMI_4", "label": "HDMI 4", "appId": "com.webos.app.hdmi4"],
        ], foreground: activeInput)
    }

    func switchInput(to input: TVInput) async -> TVInputSwitchResult {
        guard device.brand == .lg, state.isConnected, !Task.isCancelled else { return .rejected }
        activeInput = "com.webos.app." + input.id.lowercased().replacingOccurrences(of: "_", with: "")
        return .switched
    }

    var typesLive: Bool { device.brand != .samsung && !UserDefaults.standard.bool(forKey: "demoBufferedKeyboard") }
    var supportsCursor: Bool { device.brand == .lg }
    func send(_ key: RemoteKey) {}
    func sendCursor(_ command: CursorCommand, request: RemoteInputRequest) async -> Bool { request.canDispatch }
    func sendInteractive(_ key: RemoteKey, request: RemoteInputRequest) async {
        guard request.beginDispatch() else { return }
        let delay = UserDefaults.standard.integer(forKey: "demoInteractiveDelayMS")
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
    }
    func sendText(_ text: String) -> Bool { state == .connected }
    func launch(_ request: TVAppLaunch) {
        guard state == .connected, request.beginDispatch() else { return }
        if request.app.launchID == CatalogApp.jellyfin?.launchID(for: device.brand) {
            DemoMode.jellyfinLaunchCount += 1
            DemoMode.jellyfinOpenedAt = .now
        }
    }
    func installedApps() async -> [TVApp]? { DemoMode.artworkApps }
}

enum DemoMode {
    @MainActor static var jellyfinLaunchCount = 0
    @MainActor static var jellyfinOpenedAt: ContinuousClock.Instant?

    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }

    static var devices: [TVDevice] {
        if showsRokuPlayer {
            return [TVDevice(name: "Roku Player", brand: .roku, host: "127.0.0.1")]
        }
        if UserDefaults.standard.bool(forKey: "demoRokuTV") {
            return [TVDevice(name: "Roku TV", brand: .roku, host: "127.0.0.1")]
        }
        if UserDefaults.standard.bool(forKey: "demoSamsung") {
            return [TVDevice(name: "Samsung TV", brand: .samsung, host: "127.0.0.1", token: "demo")]
        }
        let primary = UserDefaults.standard.bool(forKey: "demoLGCursor")
            ? TVDevice(name: "Living Room LG", brand: .lg, host: "192.168.1.20", token: "demo")
            : TVDevice(name: UserDefaults.standard.string(forKey: "demoTVName") ?? "Living Room TV",
                       brand: .androidTV, host: "192.168.1.20",
                       isPaired: !UserDefaults.standard.bool(forKey: "demoUnpaired"))
        return [
            primary,
            TVDevice(name: "Bedroom Roku", brand: .roku, host: "192.168.1.31"),
        ]
    }

    static var sheet: String? { UserDefaults.standard.string(forKey: "demoSheet") }
    static var guideTestProfile: UUID? {
        guard isEnabled, let value = UserDefaults.standard.string(forKey: "demoGuideTestProfile") else { return nil }
        return UUID(uuidString: value)
    }
    static var foregroundAppPackage: String? { UserDefaults.standard.string(forKey: "demoForegroundAppPackage") }
    static var showsUnreachableTV: Bool { UserDefaults.standard.bool(forKey: "demoUnreachableTV") }
    static var showsRokuPlayer: Bool { UserDefaults.standard.bool(forKey: "demoRokuPlayer") }
    static var showsShortTabletop: Bool { isEnabled && UserDefaults.standard.bool(forKey: "demoShortTabletop") }
    static var shortTabletopCompanionWidth: CGFloat? {
        let width = UserDefaults.standard.double(forKey: "demoShortTabletopCompanionWidth")
        return isEnabled && width > 0 ? CGFloat(width) : nil
    }
    static var artworkApps: [TVApp]? {
        guard let value = UserDefaults.standard.string(forKey: "demoAppArtworkURL"),
              let iconURL = URL(string: value), iconURL.scheme == "data" else { return nil }
        return (1...6).map { index in
            TVApp(name: "Artwork \(index)", launchID: "artwork-\(index)", iconURL: iconURL)
        }
    }
}
#endif
