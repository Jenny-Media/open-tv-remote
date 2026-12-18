import Foundation

/// A brand-agnostic remote button. Each driver maps these onto whatever its TV speaks.
enum RemoteKey: Hashable, Sendable {
    case power
    /// A full power-off, for TVs where the power key only toggles a standby or art mode.
    case powerOff
    case up, down, left, right, select
    case back, home, menu, info, input, search
    case volumeUp, volumeDown, mute
    case channelUp, channelDown
    case playPause, rewind, fastForward
    case backspace, enter, exit
    case digit(Int)

    var isKeyboardNavigation: Bool {
        switch self {
        case .up, .down, .left, .right, .select, .back, .home, .search: true
        default: false
        }
    }

    var accessibilityName: String {
        switch self {
        case .power: String(localized: "Power")
        case .powerOff: String(localized: "Turn off")
        case .up: String(localized: "Up")
        case .down: String(localized: "Down")
        case .left: String(localized: "Left")
        case .right: String(localized: "Right")
        case .select: String(localized: "OK")
        case .back: String(localized: "Back")
        case .home: String(localized: "Home")
        case .menu: String(localized: "Menu")
        case .info: String(localized: "Info")
        case .input: String(localized: "Input")
        case .search: String(localized: "Search")
        case .volumeUp: String(localized: "Volume up")
        case .volumeDown: String(localized: "Volume down")
        case .mute: String(localized: "Mute")
        case .channelUp: String(localized: "Channel up")
        case .channelDown: String(localized: "Channel down")
        case .playPause: String(localized: "Play or pause")
        case .rewind: String(localized: "Rewind")
        case .fastForward: String(localized: "Fast forward")
        case .backspace: String(localized: "Delete")
        case .enter: String(localized: "Enter")
        case .exit: String(localized: "Exit")
        case .digit(let n): "\(n)"
        }
    }
}
