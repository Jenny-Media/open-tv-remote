#if DEBUG
import Foundation

/// An offline library for exercising the same browser and playback paths as a connected server.
actor WatchLayoutFixture: WatchQueuePlaybackAPI, WatchSessionPlaybackAPI {
    enum Scenario: String {
        case jellyfinSessionRenews, jellyfinNoPlayer, jellyfinSlowStartup, jellyfinAcceptedWithoutPlayback
        case jellyfinNextUpRetry, jellyfinLostReceipt, jellyfinLostRestart, jellyfinRejectedRokuPlayer
        case jellyfinIdleReceiverRejectsPlay, jellyfinAlternateDisappears, jellyfinAlternateDisappearsWhileChoosing
        case plexIdle, delayedPlayback, veryDelayedPlayback, pausedReplay, switchPlayers, plexTargetChanges, staleSession
        case itemlessTimeline, itemlessAdvanceBeforeListing, slowPlexListingAfterPause
        case multipleSeasons
    }

    let token: String? = "demo"
    let provider: WatchProvider
    private let scenario: Scenario?
    private var current: Int?
    private var paused = false
    private var playbackVisibleAt: ContinuousClock.Instant?
    private var previousEpisode: Int?
    private var otherPlexPlayerIsPlaying = false
    private var otherEpisode = 1
    private var jellyfinSessionRenewed = false
    private var nextUpFailedOnce = false
    private var jellyfinAlternateExpiresAt: ContinuousClock.Instant?
    private var libraryReads = 0
    private var sessionReads = 0

    init(provider: WatchProvider, scenario: Scenario? = nil) {
        self.provider = provider
        self.scenario = scenario
        let plexIsIdle = provider == .plex && (scenario == .plexIdle || scenario == .delayedPlayback)
        let jellyfinIsIdle = provider == .jellyfin && (scenario == .jellyfinIdleReceiverRejectsPlay
            || scenario == .jellyfinSlowStartup || scenario == .jellyfinNextUpRetry)
        current = plexIsIdle || jellyfinIsIdle ? nil : 1
    }

    private var show: String { provider == .plex ? "Northbound" : "Signal Fires" }

    private func episode(_ number: Int) -> WatchItem {
        let names = ["Low Tide", "Last Light", "Onward"]
        return item("episode-\(number)", names[number - 1], type: "Episode", episode: number)
    }

    private func item(_ id: String, _ name: String, type: String, episode: Int? = nil) -> WatchItem {
        WatchItem(id: id, name: name, type: type, collectionType: type == "CollectionFolder" ? "tvshows" : nil,
                  seriesName: episode == nil ? nil : show, seriesID: episode == nil ? nil : "show",
                  seasonNumber: episode.map { $0 == 3 ? 2 : 1 }, episodeNumber: episode, year: nil, overview: nil,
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
    func nextUp(user: String, series: String) async throws -> WatchItem? {
        guard provider == .jellyfin, scenario == .jellyfinNextUpRetry else { return episode(2) }
        if nextUpFailedOnce { return nil }
        nextUpFailedOnce = true
        throw JellyfinAPI.Failure.status(503)
    }
    func items(user: String, parent: String, search: String?) async throws -> [WatchItem] {
        if provider == .jellyfin && scenario == .jellyfinSessionRenews { jellyfinSessionRenewed = true }
        if provider == .jellyfin, jellyfinAlternateExpiresAt == nil {
            if scenario == .jellyfinAlternateDisappears { jellyfinAlternateExpiresAt = .now }
            if scenario == .jellyfinAlternateDisappearsWhileChoosing {
                // Allow a full polling interval to reopen the player list after entering the library.
                jellyfinAlternateExpiresAt = .now + .seconds(5)
            }
        }
        let items = [item("show", show, type: "Series"), item("movie", "After the Rain", type: "Movie")]
        guard let search else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    func seasons(user: String, series: String) async throws -> [WatchItem] {
        let first = item("season", "Season 1", type: "Season")
        return scenario == .multipleSeasons ? [first, item("second", "Season 2", type: "Season")] : [first]
    }
    func episodes(user: String, series: String, season: String) async throws -> [WatchItem] {
        season == "second" ? [episode(3)] : [episode(1), episode(2)]
    }

    func sessions(user: String) async throws -> [WatchPlayer] {
        if provider == .jellyfin, scenario == .jellyfinNoPlayer { return [] }
        if provider == .jellyfin, scenario == .jellyfinNextUpRetry, await DemoMode.jellyfinOpenedAt == nil { return [] }
        if provider == .jellyfin, scenario == .jellyfinSlowStartup {
            // A cold start can outlast a single server request.
            guard let opened = await DemoMode.jellyfinOpenedAt, ContinuousClock.now >= opened + .seconds(9) else { return [] }
        }
        if provider == .plex, scenario == .slowPlexListingAfterPause, paused {
            try await Task.sleep(for: .seconds(12))
        }
        if scenario == .staleSession {
            guard provider == .plex else { return [] }
            sessionReads += 1
            if sessionReads > 1 && !paused {
                try await Task.sleep(for: .seconds(3))
                paused = true
            }
        }
        let isVisible = playbackVisibleAt.map { ContinuousClock.now >= $0 } ?? true
        let item = (isVisible ? current : previousEpisode).map(episode)
        let id = jellyfinSessionRenewed ? "demo-jellyfin-renewed" : "demo-\(provider.rawValue)"
        let rejectedRoku = provider == .jellyfin && scenario == .jellyfinRejectedRokuPlayer
        var players = [WatchPlayer(id: id, deviceID: provider.rawValue, deviceName: "Living Room TV",
                            client: provider.name, remoteEndPoint: rejectedRoku ? "127.0.0.1" : "192.168.1.20", remoteControl: true,
                            nowPlaying: item, playState: item.map { _ in
                                .init(positionTicks: 42 * .ticksPerSecond, isPaused: paused)
                            }, userID: provider == .jellyfin ? "66666666-1111-1111-1111-111111111111" : nil)]
        if rejectedRoku {
            players.append(WatchPlayer(id: "demo-jellyfin-alternate", deviceID: provider.rawValue, deviceName: "Bedroom TV",
                                       client: provider.name, remoteEndPoint: "192.168.1.31", remoteControl: true,
                                       nowPlaying: episode(1), playState: nil, userID: players[0].userID))
        }
        if provider == .jellyfin,
           scenario == .jellyfinAlternateDisappears || scenario == .jellyfinAlternateDisappearsWhileChoosing,
           jellyfinAlternateExpiresAt.map({ .now < $0 }) ?? true {
            players.append(WatchPlayer(id: "demo-jellyfin-bedroom", deviceID: "bedroom", deviceName: "Bedroom TV",
                                       client: provider.name, remoteEndPoint: "192.168.1.31", remoteControl: true,
                                       nowPlaying: episode(1), playState: nil, userID: players[0].userID))
        }
        if provider == .plex && (scenario == .plexTargetChanges || scenario == .switchPlayers) {
            let otherIsPlaying = otherPlexPlayerIsPlaying || scenario == .switchPlayers
            players.append(WatchPlayer(id: "demo-plex-other", deviceID: "plex-other", deviceName: "Other Plex Player",
                                       client: provider.name, remoteEndPoint: "192.168.1.20", remoteControl: true,
                                       nowPlaying: otherIsPlaying ? episode(scenario == .switchPlayers ? otherEpisode : 2) : nil,
                                       playState: otherIsPlaying ? .init(positionTicks: 0, isPaused: false) : nil))
        }
        return players
    }

    func play(_ items: [String], command: WatchPlayCommand, startTicks: Int64?,
              resolveSession: JellyfinPlaySession) async throws -> WatchPlayReceipt {
        guard let session = await resolveSession() else { throw CancellationError() }
        try Task.checkCancellation()
        // This fixture models a cold start that is interrupted by a second launch.
        if scenario == .jellyfinSlowStartup, await DemoMode.jellyfinLaunchCount != 1 {
            throw JellyfinAPI.Failure.status(404)
        }
        if scenario == .jellyfinAcceptedWithoutPlayback { return .sent }
        if scenario == .jellyfinLostRestart { throw JellyfinAPI.Failure.unreachable }
        if scenario == .jellyfinIdleReceiverRejectsPlay { throw JellyfinAPI.Failure.status(404) }
        if scenario == .jellyfinRejectedRokuPlayer, session == "demo-jellyfin" {
            throw JellyfinAPI.Failure.status(404)
        }
        let receipt = try await play(items, on: session, command: command, startTicks: startTicks,
                                     deadline: nil, beginDispatch: nil)
        if scenario == .jellyfinLostReceipt { throw JellyfinAPI.Failure.unreachable }
        return receipt
    }

    func play(_ items: [String], on session: String, command: WatchPlayCommand, startTicks: Int64?,
              deadline: ContinuousClock.Instant?, beginDispatch: WatchPlayDispatch?) async throws -> WatchPlayReceipt {
        if let beginDispatch, !(await beginDispatch()) { throw CancellationError() }
        try Task.checkCancellation()
        if items.first == "movie" {
            if provider == .plex && scenario == .plexTargetChanges {
                current = nil
                otherPlexPlayerIsPlaying = true
            }
            throw PlexAPI.Failure.status(503)
        }
        if provider == .plex, scenario == .switchPlayers, session == "demo-plex-other" {
            otherEpisode = items.first == "episode-2" ? 2 : 1
            return .plexQueue(2)
        }
        previousEpisode = current
        current = items.first == "episode-2" ? 2 : 1
        paused = provider == .plex && scenario == .pausedReplay
        if provider == .plex, scenario == .switchPlayers {
            playbackVisibleAt = ContinuousClock.now + .seconds(35)
            return .plexQueue(1)
        }
        if provider == .plex, scenario == .itemlessAdvanceBeforeListing {
            current = 3
            return .plexQueue(1)
        }
        if provider == .plex, scenario == .itemlessTimeline { return .plexQueue(1) }
        if paused { return .plexQueue(1) }
        if provider == .plex, scenario == .delayedPlayback || scenario == .veryDelayedPlayback {
            playbackVisibleAt = ContinuousClock.now + .seconds(scenario == .delayedPlayback ? 4 : 16)
            return .plexQueue(1)
        }
        return provider == .plex ? .plexQueue(1) : .sent
    }

    func videoPlayback(on session: String) async throws -> PlexPlaybackRead {
        if session == "demo-plex-other" {
            let number = scenario == .switchPlayers ? otherEpisode : otherPlexPlayerIsPlaying ? 2 : nil
            guard let number else { return .stopped(queueID: 2) }
            return .active(.init(queueID: 2, itemID: episode(number).id, isPaused: false, positionTicks: 0))
        }
        guard let current else { return .stopped(queueID: 1) }
        let isItemless = scenario == .itemlessTimeline || scenario == .itemlessAdvanceBeforeListing
        return .active(.init(queueID: 1, itemID: isItemless ? nil : episode(current).id, isPaused: paused,
                             positionTicks: (scenario == .pausedReplay && paused ? 2 : 42) * .ticksPerSecond))
    }

    func send(_ command: WatchPlaybackControl, to session: WatchPlayer, seekTicks: Int64?) async throws {
        if command == .playPause { paused.toggle() }
        if command == .stop { current = nil }
    }

    func send(_ command: PlexTransportCommand, to player: String,
              isCurrent: @escaping @MainActor @Sendable () -> Bool) async throws {
        guard await isCurrent() else { return }
        if command == .pause { paused = true }
        if command == .resume { paused = false }
        if command == .next, scenario == .itemlessTimeline {
            current = 2
            paused = true
        }
    }
}
#endif
