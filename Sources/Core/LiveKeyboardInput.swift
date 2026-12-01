import Foundation
import Observation

enum LiveKeyboardCommand: Equatable {
    case insert(String)
    case delete
    case submit
    case clear
    case press(RemoteKey)

    var navigationKey: RemoteKey? {
        switch self {
        case .press(.back): .back
        case .press(.home): .home
        default: nil
        }
    }
}

@MainActor
protocol LiveKeyboardSession: AnyObject {
    var currentID: String? { get }
    var state: ConnectionState { get }
    var isConnectionPaused: Bool { get }
    var keyboardNavigationUsesSeparateTransport: Bool { get }
    func reconnect(explicit: Bool)
    func dispatchKeyboardInput(_ command: LiveKeyboardCommand)
    func sendKeyboardNavigation(_ key: RemoteKey, request: RemoteInputRequest) async -> Bool
}

/// Owns the bounded batch of input waiting for a connection or an ordered navigation send.
@MainActor
@Observable
final class LiveKeyboardInput {
    private struct Batch {
        let id = UUID()
        let deviceID: String
        let deadline: ContinuousClock.Instant
        var commands: [LiveKeyboardCommand]
    }

    private var pending: Batch?
    private let timeout: Duration
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    @ObservationIgnored private var expiryTask: Task<Void, Never>?

    init(timeout: Duration = .seconds(4)) {
        self.timeout = timeout
    }

    var hasPending: Bool { pending != nil }

    func cancel() {
        pending = nil
        drainTask?.cancel()
        drainTask = nil
        expiryTask?.cancel()
        expiryTask = nil
    }

    func send(_ command: LiveKeyboardCommand, to session: LiveKeyboardSession, isActive: @escaping () -> Bool) {
        guard isActive(), let deviceID = session.currentID else {
            cancel()
            return
        }

        if session.isConnectionPaused { cancel() }
        else { flush(to: session, isActive: isActive) }

        if let pending {
            if pending.commands.count < 64 { self.pending?.commands.append(command) }
            return
        }

        if session.isConnectionPaused ||
            (session.keyboardNavigationUsesSeparateTransport && command.navigationKey != nil) {
            startBatch(with: command, deviceID: deviceID)
            if session.isConnectionPaused || (session.state != .connecting && !session.state.isConnected) {
                session.reconnect(explicit: true)
            }
            flush(to: session, isActive: isActive)
        } else if session.state.isConnected {
            session.dispatchKeyboardInput(command)
        } else if case .press = command {
            // Other deliberate navigation can use the driver's normal recovery path.
            session.dispatchKeyboardInput(command)
        }
    }

    func flush(to session: LiveKeyboardSession, isActive: @escaping () -> Bool) {
        guard let pending else { return }
        guard isActive(), session.currentID == pending.deviceID, pending.deadline > .now,
              !session.isConnectionPaused else {
            cancel()
            return
        }
        if session.state == .connecting && drainTask == nil { return }
        guard session.state.isConnected else {
            cancel()
            return
        }
        guard drainTask == nil else { return }
        drainTask = Task { [weak self] in
            await self?.drain(pending, to: session, isActive: isActive)
        }
    }

    private func startBatch(with command: LiveKeyboardCommand, deviceID: String) {
        let batch = Batch(deviceID: deviceID, deadline: .now + timeout, commands: [command])
        pending = batch
        expiryTask = Task { [weak self] in
            do {
                try await Task.sleep(until: batch.deadline, clock: .continuous)
                self?.finish(batch.id)
            } catch {
                return
            }
        }
    }

    private func drain(_ batch: Batch, to session: LiveKeyboardSession, isActive: @escaping () -> Bool) async {
        let request = RemoteInputRequest(deadline: batch.deadline) { [weak self] in
            self?.pending?.id == batch.id && isActive() && session.currentID == batch.deviceID &&
                session.state.isConnected && !session.isConnectionPaused
        }
        defer { finish(batch.id) }
        while request.canDispatch, let command = pending?.commands.first {
            pending?.commands.removeFirst()
            if session.keyboardNavigationUsesSeparateTransport, let key = command.navigationKey {
                guard await session.sendKeyboardNavigation(key, request: request) else { return }
            } else {
                session.dispatchKeyboardInput(command)
            }
        }
    }

    private func finish(_ id: UUID) {
        if pending?.id == id { cancel() }
    }
}
