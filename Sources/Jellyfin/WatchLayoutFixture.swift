#if DEBUG
import Foundation

/// An offline library for exercising the same browser and playback paths as a connected server.
actor WatchLayoutFixture: WatchQueuePlaybackAPI {
    enum Scenario: String {
        case plexIdle, delayedPlayback, veryDelayedPlayback, plexTargetChanges, staleSession
    }

    let token: String? = "demo"
    let provider: WatchProvider
    private let scenario: Scenario?
    private var current: Int?
    private var paused = false
    private var playbackVisibleAt: ContinuousClock.Instant?
    private var previousEpisode: Int?
    private var otherPlexPlayerIsPlaying = false
    private var libraryReads = 0
    private var sessionReads = 0

    init(provider: WatchProvider, scenario: Scenario? = nil) {
        self.provider = provider
        self.scenario = scenario
        let plexIsIdle = provider == .plex && (scenario == .plexIdle || scenario == .delayedPlayback)
        current = plexIsIdle ? nil : 1
    }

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

    func views(user: String) async throws -> [WatchItem] {
        libraryReads += 1
        if provider == .plex, scenario == .staleSession, libraryReads > 1 {
            try await Task.sleep(for: .seconds(9))
        }
        return [item("library", "Demo Library", type: "CollectionFolder")]
    }

    func resume(user: String) async throws -> [WatchItem] { [episode(current ?? 1)] }
    func nextUp(user: String, series: String) async throws -> WatchItem? { episode(2) }
    func items(user: String, parent: String, search: String?) async throws -> [WatchItem] {
        let items = [item("show", show, type: "Series"), item("movie", "After the Rain", type: "Movie")]
        guard let search else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    func seasons(user: String, series: String) async throws -> [WatchItem] { [item("season", "Season 1", type: "Season")] }
    func episodes(user: String, series: String, season: String) async throws -> [WatchItem] { [episode(1), episode(2)] }

    func sessions(user: String) async throws -> [WatchPlayer] {
        if scenario == .staleSession {
            guard provider == .plex else { return [] }
            sessionReads += 1
            if sessionReads == 2 {
                try await Task.sleep(for: .seconds(3))
                paused = true
            }
        }
        let isVisible = playbackVisibleAt.map { ContinuousClock.now >= $0 } ?? true
        let item = (isVisible ? current : previousEpisode).map(episode)
        var players = [WatchPlayer(id: "demo-\(provider.rawValue)", deviceID: provider.rawValue, deviceName: "Living Room TV",
                            client: provider.name, remoteEndPoint: "192.168.1.20", remoteControl: true,
                            nowPlaying: item, playState: item.map { _ in
                                .init(positionTicks: 42 * .ticksPerSecond, isPaused: paused)
                            })]
        if provider == .plex && scenario == .plexTargetChanges {
            players.append(WatchPlayer(id: "demo-plex-other", deviceID: "plex-other", deviceName: "Other Plex Player",
                                       client: provider.name, remoteEndPoint: "192.168.1.20", remoteControl: true,
                                       nowPlaying: otherPlexPlayerIsPlaying ? episode(2) : nil,
                                       playState: otherPlexPlayerIsPlaying ? .init(positionTicks: 0, isPaused: false) : nil))
        }
        return players
    }

    func play(_ items: [String], on session: String, command: WatchPlayCommand, startTicks: Int64?,
              deadline: ContinuousClock.Instant?) async throws -> WatchPlayReceipt {
        if items.first == "movie" {
            if provider == .plex && scenario == .plexTargetChanges {
                current = nil
                otherPlexPlayerIsPlaying = true
            }
            throw PlexAPI.Failure.status(503)
        }
        previousEpisode = current
        current = items.first == "episode-2" ? 2 : 1
        paused = false
        if provider == .plex, scenario == .delayedPlayback || scenario == .veryDelayedPlayback {
            playbackVisibleAt = ContinuousClock.now + .seconds(scenario == .delayedPlayback ? 4 : 16)
            return .plexQueue(1)
        }
        return .sent
    }

    func confirmedPlayback(queueID: Int, on session: String) async throws -> PlexPlaybackSnapshot? {
        guard queueID == 1, let current else { return nil }
        return PlexPlaybackSnapshot(itemID: episode(current).id, positionTicks: 42 * .ticksPerSecond)
    }

    func send(_ command: WatchPlaybackControl, to session: WatchPlayer, seekTicks: Int64?) async throws {
        if command == .playPause { paused.toggle() }
    }
}
#endif
