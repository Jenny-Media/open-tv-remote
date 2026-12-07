// Platform services used by AppModel in the offline host test package.
import Foundation

typealias AndroidTVDriver = DemoDriver

@MainActor enum DeviceStore {
    static var currentID: String?
    static func load() -> [TVDevice] { [] }
    static var shared: [TVDevice]?
    static var didSave: (([TVDevice], Bool) -> Void)?
    static func loadShared() -> [TVDevice]? { shared }
    static func saveLocally(_ devices: [TVDevice]) { didSave?(devices, false) }
    static func save(_ devices: [TVDevice]) { didSave?(devices, true) }
}

@MainActor enum CloudSettings {
    static let didChange = Notification.Name("fixture.settingsChanged")
    static let devices = "fixture.devices"
    static let appChoices = "fixture.appChoices"
    static func start() {}
    static func set(_ value: [String: Bool], forKey key: String) {}
}

@MainActor final class Discovery {
    var isScanning = false
    var completedResults: [DiscoveredTV]?
    func start() {}
    func stop() {}
}

@MainActor final class WatchLibraryStore {
    let provider: WatchProvider
    var isReady: Bool { false }
    init(provider: WatchProvider = .jellyfin) { self.provider = provider }
    func target(for tv: TVDevice?) -> WatchPlayer? { nil }
    func hasActivePlayback(for tv: TVDevice?) -> Bool { false }
    var onPlaybackRequest: (() -> Void)?
    var onPlaybackTargetActivated: (() -> Void)?
    var onPlaybackStateChanged: (() -> Void)?
    func settingsChanged(_ keys: [String]) {}
    private(set) var deviceChanges: [TVDeviceChanges] = []
    private(set) var supersededTVIDs: [String] = []
    private(set) var playbackCancellations = 0
    func reconcileTVs(_ changes: TVDeviceChanges) { deviceChanges.append(changes) }
    func supersedePlayback(on tv: TVDevice) { supersededTVIDs.append(tv.id) }
    func cancelPlayback() { playbackCancellations += 1 }
    func invalidatePlexPlayback() {}
}

enum Haptics {
    static func selection() {}
    static func outcome(_ outcome: InteractionOutcome) {}
}
