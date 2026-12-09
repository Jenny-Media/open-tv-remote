import Foundation

enum PairingPrompt: Equatable, Sendable {
    /// The TV is showing a code the user must type in.
    case enterCode(length: Int, error: String?)
    /// The TV is showing an Allow / Deny dialog.
    case acceptOnTV
    /// We've sent the code and are waiting for the TV to confirm it.
    case verifying
}

enum ConnectionState: Equatable, Sendable {
    case idle
    case connecting
    /// We have no credentials yet. Pairing only starts when the user asks,
    /// so nothing pops up on a TV someone else is watching.
    case unpaired
    case pairing(PairingPrompt)
    case connected
    case failed(String)

    var isConnected: Bool { self == .connected }
}

enum InteractionOutcome: Equatable { case success, error }

struct PairingFeedback {
    private var isActive = false

    mutating func start() { isActive = true }
    mutating func cancel() { isActive = false }

    mutating func receive(_ state: ConnectionState) -> InteractionOutcome? {
        guard isActive else { return nil }
        switch state {
        case .connected:
            cancel()
            return .success
        case .failed, .unpaired:
            cancel()
            return .error
        case .pairing(.enterCode(_, .some)):
            return .error
        default:
            return nil
        }
    }
}

/// Something the TV can open: either an installed app reported by the TV, or a catalog entry.
struct TVApp: Identifiable, Hashable, Sendable {
    var id: String { launchID }
    let name: String
    /// Driver-specific: Roku channel ID, Samsung/LG app ID, or Android TV app link.
    let launchID: String
    var iconURL: URL?
    /// Samsung needs to know whether an app launches as a deep link or native app.
    var extra: String?
}

/// A queued app launch stays valid only while its original destination is selected.
struct TVAppLaunch {
    let app: TVApp
    let isCurrent: @MainActor () -> Bool
    private let onDispatch: @MainActor () -> Void
    private let onUnsentFailure: (@MainActor () -> Void)?
    private let onRokuResult: @MainActor (Bool) -> Void

    init(app: TVApp, isCurrent: @escaping @MainActor () -> Bool, onDispatch: @escaping @MainActor () -> Void = {},
         onUnsentFailure: (@MainActor () -> Void)? = nil,
         onRokuResult: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.app = app
        self.isCurrent = isCurrent
        self.onDispatch = onDispatch
        self.onUnsentFailure = onUnsentFailure
        self.onRokuResult = onRokuResult
    }

    @MainActor
    func beginDispatch() -> Bool {
        guard isCurrent() else { return false }
        onDispatch()
        return true
    }

    /// Returns true when the caller opted to take over recovery after a failed queued launch.
    @discardableResult
    @MainActor
    func reportUnsentFailure() -> Bool {
        guard let onUnsentFailure else { return false }
        if isCurrent() { onUnsentFailure() }
        return true
    }

    @MainActor
    func reportRokuResult(accepted: Bool) {
        if isCurrent() { onRokuResult(accepted) }
    }
}

@MainActor
protocol TVDriverDelegate: AnyObject {
    func driver(_ driver: TVDriver, didChangeState state: ConnectionState)
    /// Called when the driver learns something worth persisting (tokens, names, pairing).
    func driver(_ driver: TVDriver, didUpdateDevice device: TVDevice)
    func driver(_ driver: TVDriver, didReportForegroundAppPackage package: String?)
}

extension TVDriverDelegate {
    func driver(_ driver: TVDriver, didReportForegroundAppPackage package: String?) {}
}

@MainActor
protocol TVDriver: AnyObject {
    var device: TVDevice { get }
    var delegate: TVDriverDelegate? { get set }
    var state: ConnectionState { get }

    /// Connect with stored credentials. Must never cause anything to appear on the TV.
    func connect()
    /// Start pairing. This *will* show a code or prompt on the TV.
    func pair()
    func submitPairingCode(_ code: String)
    func disconnect()
    /// Close for app suspension and report a queued launch that was never sent.
    func disconnectForBackground()

    func supports(_ key: RemoteKey) -> Bool
    func send(_ key: RemoteKey)
    /// Await transport completion; discard invalidated input instead of replaying it.
    func sendInteractive(_ key: RemoteKey, request: RemoteInputRequest) async
    var supportsCursor: Bool { get }
    /// True only when handed to the current pointer transport, not a TV acknowledgment.
    func sendCursor(_ command: CursorCommand, request: RemoteInputRequest) async -> Bool
    /// True when the driver accepts the text for dispatch.
    @discardableResult
    func sendText(_ text: String) -> Bool
    /// Whether text sent a piece at a time is appended on the TV, so the keyboard pad can type live.
    var typesLive: Bool { get }
    func launch(_ request: TVAppLaunch)
    /// Apps installed on the TV, or nil if the protocol can't list them.
    func installedApps() async -> [TVApp]?
}

extension TVDriver {
    func disconnectForBackground() { disconnect() }

    func launch(_ app: TVApp) {
        launch(TVAppLaunch(app: app, isCurrent: { true }))
    }
    var supportsCursor: Bool { false }
    func sendCursor(_ command: CursorCommand, request: RemoteInputRequest) async -> Bool { false }
    var typesLive: Bool { true }
    func sendInteractive(_ key: RemoteKey, request: RemoteInputRequest) async {
        guard supports(key), request.beginDispatch() else { return }
        send(key)
    }
}
