import Foundation

enum RemoteControlMode: String, CaseIterable, Identifiable {
    case standard, keyboard, keypad, eyesFree, cursor
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: String(localized: "Directional pad")
        case .keyboard: String(localized: "Keyboard")
        case .keypad: String(localized: "Number pad")
        case .eyesFree: String(localized: "Eyes-free")
        case .cursor: String(localized: "Cursor")
        }
    }
    var symbol: String {
        switch self {
        case .standard: "dpad.fill"
        case .keyboard: "keyboard.fill"
        case .keypad: "circle.grid.3x3.fill"
        case .eyesFree: "l.joystick.tilt.up.fill"
        case .cursor: "cursorarrow"
        }
    }
    var isTool: Bool { self == .keyboard || self == .keypad }
    var isGestureMode: Bool { self == .eyesFree || self == .cursor }

}

enum KeyboardInputMode: String {
    case live, compose
}

/// Only a view preference is saved. Touches, held directions and pending commands are never restored.
@MainActor
struct RemoteModePreferences {
    private let defaults: UserDefaults
    private static let key = "remoteView.modes.v1"

    private static let startupKey = "remoteView.startupTools.v1"
    private static let keyboardKey = "remoteView.keyboardInput.v1"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func mode(for deviceID: String?, available: [RemoteControlMode] = RemoteControlMode.allCases) -> RemoteControlMode {
        guard let deviceID,
              let raw = defaults.dictionary(forKey: Self.key)?[deviceID] as? String,
              let mode = RemoteControlMode(rawValue: raw), available.contains(mode) else { return .standard }
        return mode
    }

    func save(_ mode: RemoteControlMode, for deviceID: String?) {
        guard let deviceID else { return }
        var modes = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        modes[deviceID] = mode.rawValue
        defaults.set(modes, forKey: Self.key)
    }

    /// A tool saved before Quick tools was the user's preferred initial view.
    /// Migrate it once without making subsequent one-off tool use sticky.
    func startupTool(for deviceID: String?) -> RemoteControlMode? {
        guard let deviceID else { return nil }
        let legacy = mode(for: deviceID)
        if legacy.isTool {
            setStartupTool(legacy, for: deviceID)
            save(.standard, for: deviceID)
            return legacy
        }
        guard let raw = defaults.dictionary(forKey: Self.startupKey)?[deviceID] as? String,
              let tool = RemoteControlMode(rawValue: raw), tool.isTool else { return nil }
        return tool
    }

    func setStartupTool(_ tool: RemoteControlMode?, for deviceID: String?) {
        guard let deviceID else { return }
        var tools = defaults.dictionary(forKey: Self.startupKey) as? [String: String] ?? [:]
        tools[deviceID] = tool?.isTool == true ? tool?.rawValue : nil
        defaults.set(tools, forKey: Self.startupKey)
    }

    func keyboardMode(for deviceID: String?, supportsLiveTyping: Bool) -> KeyboardInputMode {
        guard supportsLiveTyping else { return .compose }
        guard let deviceID,
              let raw = defaults.dictionary(forKey: Self.keyboardKey)?[deviceID] as? String,
              let mode = KeyboardInputMode(rawValue: raw) else { return .live }
        return mode
    }

    func setKeyboardMode(_ mode: KeyboardInputMode, for deviceID: String?) {
        guard let deviceID else { return }
        var choices = defaults.dictionary(forKey: Self.keyboardKey) as? [String: String] ?? [:]
        choices[deviceID] = mode.rawValue
        defaults.set(choices, forKey: Self.keyboardKey)
    }

    func move(from oldID: String, to newID: String) {
        guard oldID != newID else { return }
        apply(moves: [oldID: newID], clearing: [], keepingDestinationModes: [newID])
    }

    /// Read all source modes before changing any destination, including during an address swap.
    func apply(moves: [String: String], clearing replaced: Set<String>, keepingDestinationModes: Set<String> = [],
               selection: (source: String, destination: String)? = nil) {
        guard !moves.isEmpty || !replaced.isEmpty else { return }
        for key in [Self.key, Self.startupKey, Self.keyboardKey] {
            let original = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
            var modes = original
            for id in replaced.union(moves.keys) { modes.removeValue(forKey: id) }
            for (source, destination) in moves {
                modes[destination] = original[source] ?? (keepingDestinationModes.contains(destination) ? original[destination] : nil)
            }
            if let selection, let value = original[selection.source] {
                modes[selection.destination] = value
            }
            defaults.set(modes, forKey: key)
        }
    }

    func forget(_ deviceID: String) {
        apply(moves: [:], clearing: [deviceID])
    }

    /// The old beta preference applied to its selected TV, not every subsequently selected TV.
    func migrateLegacy(for deviceID: String?) {
        guard let deviceID, !defaults.bool(forKey: "remoteView.legacyMigrated.v1") else { return }
        if defaults.dictionary(forKey: Self.key)?[deviceID] == nil {
            if defaults.bool(forKey: "remoteView.eyesFree.v1") {
                save(.eyesFree, for: deviceID)
            } else if let raw = defaults.string(forKey: "padMode"),
                      let mode = RemoteControlMode(rawValue: raw), !mode.isGestureMode {
                save(mode, for: deviceID)
            }
        }
        defaults.set(true, forKey: "remoteView.legacyMigrated.v1")
        defaults.removeObject(forKey: "remoteView.eyesFree.v1")
    }
}
