#if os(iOS)
import SwiftUI
import UIKit

/// Routes committed keyboard input to the current TV and buffers input during a deliberate reconnect.
struct RemoteLiveKeyboardInput: View {
    @Environment(AppModel.self) private var model
    @State private var pendingNativeKeyboard: PendingNativeKeyboard?
    let isActive: () -> Bool
    var onDismiss: () -> Void = {}

    private struct PendingNativeKeyboard {
        let deviceID: String
        let deadline: ContinuousClock.Instant
        var commands: [NativeRemoteKeyboard.Command]
    }

    var body: some View {
        let deviceID = model.currentID
        NativeRemoteKeyboard(isActive: isActive(), onDismiss: onDismiss) { command in
            guard let deviceID, model.currentID == deviceID, isActive() else { return }
            sendNativeKeyboardCommand(command, deviceID: deviceID)
        }
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .id(deviceID)
        .onChange(of: model.state) { _, _ in flushPendingNativeKeyboard() }
        .onChange(of: isActive()) { _, active in
            if !active { pendingNativeKeyboard = nil }
        }
        .onChange(of: model.currentID) { _, _ in pendingNativeKeyboard = nil }
        .onDisappear { pendingNativeKeyboard = nil }
    }

    private func sendNativeKeyboardCommand(_ command: NativeRemoteKeyboard.Command, deviceID: String) {
        if model.isConnectionPaused {
            // Retain deliberate typing only while this keyboard's reconnect is in flight.
            pendingNativeKeyboard = PendingNativeKeyboard(deviceID: deviceID, deadline: .now + .seconds(4),
                                                          commands: [command])
            model.reconnect()
            flushPendingNativeKeyboard()
        } else if model.state.isConnected {
            flushPendingNativeKeyboard()
            command.send(to: model)
        } else if model.state == .connecting, let pendingNativeKeyboard,
                  pendingNativeKeyboard.deviceID == deviceID, pendingNativeKeyboard.deadline > .now,
                  pendingNativeKeyboard.commands.count < 64 {
            self.pendingNativeKeyboard?.commands.append(command)
        }
    }

    private func flushPendingNativeKeyboard() {
        guard let pending = pendingNativeKeyboard else { return }
        guard isActive(), model.currentID == pending.deviceID, pending.deadline > .now,
              !model.isConnectionPaused else {
            pendingNativeKeyboard = nil
            return
        }
        guard model.state != .connecting else { return }
        pendingNativeKeyboard = nil
        if model.state.isConnected {
            for command in pending.commands { command.send(to: model) }
        }
    }
}

/// Receives system keyboard input while the remote stays on screen.
struct NativeRemoteKeyboard: UIViewRepresentable {
    enum Command {
        case insert(String)
        case delete
        case submit

        @MainActor func send(to model: AppModel) {
            switch self {
            case let .insert(text): model.type(text)
            case .delete: model.typeDelete()
            case .submit: model.typeReturn()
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
