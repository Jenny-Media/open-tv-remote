#if os(iOS)
import SwiftUI
import UIKit

extension AppModel: LiveKeyboardSession {}

struct RemoteLiveKeyboardInput: View {
    @Environment(AppModel.self) private var model
    let input: LiveKeyboardInput
    let isActive: () -> Bool
    var onDismiss: () -> Void = {}

    var body: some View {
        let deviceID = model.currentID
        NativeRemoteKeyboard(isActive: isActive(), onDismiss: {
            input.cancel()
            onDismiss()
        }) { command in
            guard let deviceID, model.currentID == deviceID, isActive() else { return }
            input.send(command, to: model, isActive: isActive)
        }
        .frame(width: 1, height: 1)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .id(deviceID)
        .onChange(of: model.state) { _, _ in
            input.flush(to: model, isActive: isActive)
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
    let isActive: Bool
    var onDismiss: () -> Void = {}
    let onCommand: (LiveKeyboardCommand) -> Void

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
        var onCommand: (LiveKeyboardCommand) -> Void = { _ in }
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
            isAccessibilityElement = false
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
