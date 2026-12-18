import Foundation
import Observation

enum LiveKeyboardCommand: Equatable {
    case insert(String)
    case delete
    case submit
    case clear
    case press(RemoteKey)

    var navigationKey: RemoteKey? {
        guard case let .press(key) = self, key.isKeyboardNavigation else { return nil }
        return key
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
    private enum Step {
        case command(LiveKeyboardCommand)
        case draft((Bool) -> Void)
    }

    private struct Batch {
        let id = UUID()
        let deviceID: String
        let deadline: ContinuousClock.Instant
        var steps: [Step]
    }

    private var pending: Batch?
    private var navigationFailed = false
    private let timeout: Duration
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    @ObservationIgnored private var expiryTask: Task<Void, Never>?

    init(timeout: Duration = .seconds(4)) {
        self.timeout = timeout
    }

    var hasPending: Bool { pending != nil }

    /// Compose may wait for navigation on an active connection. A reconnect
    /// or failed navigation requires another explicit tap on Send.
    func afterNavigation(on session: LiveKeyboardSession, _ submit: @escaping (Bool) -> Void) {
        guard session.state.isConnected, !session.isConnectionPaused else {
            if session.isConnectionPaused || session.state != .connecting { session.reconnect(explicit: true) }
            submit(false)
            return
        }
        guard let pending else {
            let ready = !navigationFailed
            navigationFailed = false
            submit(ready)
            return
        }
        for case .draft in pending.steps { return }
        self.pending?.steps.append(.draft(submit))
    }

    /// Editing the draft withdraws its pending Send, but leaves deliberate navigation intact.
    func discardPendingDraft() {
        pending?.steps.removeAll {
            if case .draft = $0 { return true }
            return false
        }
    }

    func cancel() {
        navigationFailed = false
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

        // Search changes the target field. Withdraw any queued Send for the old field
        // and keep subsequent typing behind the Search button on the pointer socket.
        if session.isConnectionPaused || (command == .press(.search) && session.keyboardNavigationUsesSeparateTransport) {
            cancel()
        } else {
            flush(to: session, isActive: isActive)
        }

        if let pending {
            if pending.steps.count < 64 { self.pending?.steps.append(.command(command)) }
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
        guard isActive(), session.currentID == pending.deviceID else {
            cancel()
            return
        }
        guard pending.deadline > .now, !session.isConnectionPaused else {
            finish(pending.id, succeeded: false)
            return
        }
        if session.state == .connecting && drainTask == nil { return }
        guard session.state.isConnected else {
            finish(pending.id, succeeded: false)
            return
        }
        guard drainTask == nil else { return }
        drainTask = Task { [weak self] in
            await self?.drain(pending, to: session, isActive: isActive)
        }
    }

    private func startBatch(with command: LiveKeyboardCommand, deviceID: String) {
        navigationFailed = false
        let batch = Batch(deviceID: deviceID, deadline: .now + timeout, steps: [.command(command)])
        pending = batch
        expiryTask = Task { [weak self] in
            do {
                try await Task.sleep(until: batch.deadline, clock: .continuous)
                self?.finish(batch.id, succeeded: false)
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
        while request.canDispatch, let step = pending?.steps.first {
            pending?.steps.removeFirst()
            switch step {
            case .draft(let submit):
                submit(true)
            case .command(let command):
                if session.keyboardNavigationUsesSeparateTransport, let key = command.navigationKey {
                    guard await session.sendKeyboardNavigation(key, request: request) else {
                        finish(batch.id, succeeded: false)
                        return
                    }
                } else {
                    session.dispatchKeyboardInput(command)
                }
            }
        }
        finish(batch.id, succeeded: request.canDispatch)
    }

    private func finish(_ id: UUID, succeeded: Bool) {
        guard let pending, pending.id == id else { return }
        cancel()
        guard !succeeded else { return }
        for case .draft(let submit) in pending.steps {
            submit(false)
            return
        }
        navigationFailed = true
    }
}
