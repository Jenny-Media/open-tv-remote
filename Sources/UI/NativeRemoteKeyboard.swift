#if os(iOS)
import Observation
import SwiftUI
import UIKit

/// Keeps deliberate keyboard actions in order while this presentation reconnects.
@MainActor
@Observable
final class LiveKeyboardInput {
    private var pending: Pending?
    @ObservationIgnored private var drainTask: Task<Void, Never>?

    private struct Pending {
        let deviceID: String
        let deadline: ContinuousClock.Instant
        var commands: [NativeRemoteKeyboard.Command]
    }

    var hasPending: Bool { pending != nil }

    func cancel() {
        drainTask?.cancel()
        drainTask = nil
        pending = nil
    }

    func send(_ command: NativeRemoteKeyboard.Command, to model: AppModel) {
        guard let deviceID = model.currentID else { return }
        if model.isConnectionPaused {
            cancel()
            pending = Pending(deviceID: deviceID, deadline: .now + .seconds(4), commands: [command])
            model.reconnect()
            flush(to: model)
        } else if model.state.isConnected {
            flush(to: model)
            if let pending {
                if pending.commands.count < 64 { self.pending?.commands.append(command) }
            } else {
                command.send(to: model)
            }
        } else if model.state == .connecting, let pending,
                  pending.deviceID == deviceID, pending.deadline > .now {
            if pending.commands.count < 64 {
                self.pending?.commands.append(command)
            }
        } else {
            cancel()
            if case .press = command {
                // Deliberate navigation can still recover a connection on supported TVs.
                command.send(to: model)
            }
        }
    }

    func flush(to model: AppModel) {
        guard let pending else { return }
        guard model.currentID == pending.deviceID, pending.deadline > .now, !model.isConnectionPaused else {
            cancel()
            return
        }
        if model.state == .connecting && drainTask == nil { return }
        guard model.state.isConnected else {
            cancel()
            return
        }
        guard drainTask == nil else { return }
        if model.keyboardNavigationUsesSeparateTransport && pending.commands.contains(where: { $0.navigationKey != nil }) {
            drainTask = Task { [weak self] in
                await self?.drain(to: model, deviceID: pending.deviceID, deadline: pending.deadline)
            }
        } else {
            cancel()
            for command in pending.commands { command.send(to: model) }
        }
    }

    private func drain(to model: AppModel, deviceID: String, deadline: ContinuousClock.Instant) async {
        let request = RemoteInputRequest(deadline: deadline) {
            model.currentID == deviceID && model.state.isConnected && !model.isConnectionPaused &&
                model.remoteCommandsAvailable && model.remoteControlMode == .keyboard
        }
        defer { if !Task.isCancelled { cancel() } }
        while request.canDispatch, let command = pending?.commands.first {
            pending?.commands.removeFirst()
            if let key = command.navigationKey {
                guard await model.sendKeyboardNavigation(key, request: request) else { return }
            } else {
                command.send(to: model)
            }
        }
    }
}

struct RemoteLiveKeyboardInput: View {
    @Environment(AppModel.self) private var model
    let input: LiveKeyboardInput
    let isActive: () -> Bool
    var onDismiss: () -> Void = {}

    var body: some View {
        let deviceID = model.currentID
        NativeRemoteKeyboard(isActive: isActive(), onDismiss: onDismiss) { command in
            guard let deviceID, model.currentID == deviceID, isActive() else { return }
            input.send(command, to: model)
        }
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .id(deviceID)
        .onChange(of: model.state) { _, _ in
            if isActive() { input.flush(to: model) }
            else { input.cancel() }
        }
        .onChange(of: isActive()) { _, active in
            if !active { input.cancel() }
        }
        .onChange(of: model.currentID) { _, _ in input.cancel() }
        .onDisappear { input.cancel() }
    }
}

/// Receives system keyboard input while the remote stays on screen.
struct NativeRemoteKeyboard: UIViewRepresentable {
    enum Command {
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

        @MainActor func send(to model: AppModel) {
            switch self {
            case let .insert(text): model.type(text)
            case .delete: model.typeDelete()
            case .submit: model.typeReturn()
            case .clear: model.typeClear()
            case let .press(key): model.press(key)
            }
        }
    }

    let isActive: Bool
    var onDismiss: () -> Void = {}
    let onCommand: (Command) -> Void

    func makeUIView(context: Context) -> InputField {
        InputField()
    }

    func updateUIView(_ field: InputField, context: Context) {
        field.onCommand = onCommand
        field.onDismiss = onDismiss
        field.isActive = isActive
    }

    static func dismantleUIView(_ field: InputField, coordinator: ()) {
        field.isActive = false
    }

    final class InputField: UITextField, UITextFieldDelegate {
        var onCommand: (Command) -> Void = { _ in }
        var onDismiss: () -> Void = {}
        var isActive = false {
            didSet {
                guard isActive != oldValue else { return }
                if isActive {
                    requestFocus()
                } else {
                    text = nil
                    resignFirstResponder()
                }
            }
        }

        init() {
            super.init(frame: .zero)
            delegate = self
            textColor = .clear
            tintColor = .clear
            backgroundColor = .clear
            autocapitalizationType = .none
            autocorrectionType = .no
            spellCheckingType = .no
            keyboardAppearance = .dark
            accessibilityElementsHidden = true
            addTarget(self, action: #selector(forwardCommittedText), for: .editingChanged)
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            requestFocus()
        }

        override func deleteBackward() {
            guard isActive, isFirstResponder else { return }
            if markedTextRange != nil || !(text ?? "").isEmpty {
                super.deleteBackward()
            } else {
                onCommand(.delete)
            }
        }

        override func unmarkText() {
            super.unmarkText()
            // UIKit can replace the marked text with the selected candidate in the same edit.
            DispatchQueue.main.async { [weak self] in self?.forwardCommittedText() }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            guard isActive, isFirstResponder, markedTextRange == nil else { return false }
            forwardCommittedText()
            onCommand(.submit)
            return false
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            guard isActive else { return }
            onDismiss()
        }

        @objc private func forwardCommittedText() {
            guard isActive, isFirstResponder, markedTextRange == nil, let text, !text.isEmpty else { return }
            self.text = nil
            onCommand(.insert(text))
        }

        private func requestFocus() {
            guard isActive, window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isActive, self.window != nil, !self.isFirstResponder else { return }
                self.becomeFirstResponder()
            }
        }
    }
}
#endif
