#if DEBUG
import Foundation

/// An offline library for exercising the same browser and playback paths as a connected server.
actor WatchLayoutFixture: WatchLibraryAPI {
    let token: String? = "demo"
    let provider: WatchProvider
    private var current = 1
    private var paused = false

    init(provider: WatchProvider) { self.provider = provider }

    private var show: String { provider == .plex ? "Northbound" : "Signal Fires" }

    private func episode(_ number: Int) -> WatchItem {
        item("episode-\(number)", number == 1 ? "Low Tide" : "Last Light", type: "Episode", episode: number)
    }

    private func item(_ id: String, _ name: String, type: String, episode: Int? = nil) -> WatchItem {
        WatchItem(id: id, name: name, type: type, collectionType: type == "CollectionFolder" ? "tvshows" : nil,
                  seriesName: episode == nil ? nil : show, seriesID: episode == nil ? nil : "show",
                  seasonNumber: episode == nil ? nil : 1, episodeNumber: episode, year: nil, overview: nil,
                  runTimeTicks: episode == nil ? nil : 2_880 * .ticksPerSecond, imageTags: nil, userData: nil)
    }

    func views(user: String) async throws -> [WatchItem] { [item("library", "Demo Library", type: "CollectionFolder")] }
    func resume(user: String) async throws -> [WatchItem] { [episode(current)] }
    func nextUp(user: String, series: String) async throws -> WatchItem? { episode(2) }
    func items(user: String, parent: String, search: String?) async throws -> [WatchItem] {
        let items = [item("show", show, type: "Series"), item("movie", "After the Rain", type: "Movie")]
        guard let search else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    func seasons(user: String, series: String) async throws -> [WatchItem] { [item("season", "Season 1", type: "Season")] }
    func episodes(user: String, series: String, season: String) async throws -> [WatchItem] { [episode(1), episode(2)] }

    func sessions(user: String) async throws -> [WatchPlayer] {
        [WatchPlayer(id: "demo-\(provider.rawValue)", deviceID: provider.rawValue, deviceName: "Living Room TV",
                     client: provider.name, remoteEndPoint: "192.168.1.20", remoteControl: true,
                     nowPlaying: episode(current), playState: .init(positionTicks: 42 * .ticksPerSecond, isPaused: paused))]
    }

    func play(_ items: [String], on session: String, command: WatchPlayCommand, startTicks: Int64?,
              deadline: ContinuousClock.Instant?) async throws -> WatchPlayReceipt {
        if items.first == "movie" { throw PlexAPI.Failure.status(503) }
        current = items.first == "episode-2" ? 2 : 1
        paused = false
        return .sent
    }

    func send(_ command: WatchPlaybackControl, to session: WatchPlayer, seekTicks: Int64?) async throws {
        if command == .playPause { paused.toggle() }
    }
}
#endif
