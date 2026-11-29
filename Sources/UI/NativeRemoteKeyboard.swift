#if os(iOS)
import SwiftUI
import UIKit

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
