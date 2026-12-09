#if DEBUG
import Foundation

/// An offline library for exercising the same browser and playback paths as a connected server.
actor WatchLayoutFixture: WatchQueuePlaybackAPI, WatchSessionPlaybackAPI {
    enum Scenario: String {
        case jellyfinSessionRenews
        case plexIdle, delayedPlayback, veryDelayedPlayback, pausedReplay, switchPlayers, plexTargetChanges, staleSession
        case itemlessTimeline, itemlessAdvanceBeforeListing, slowPlexListingAfterPause
        case jellyfinAcceptedWithoutPlayback, jellyfinLostRestart, jellyfinDelayedPlayback
        case jellyfinLostReceipt, jellyfinDifferentAccount, jellyfinRestartedItem
        case jellyfinShortRestart, jellyfinRestartBeforeReceipt, jellyfinSiblingAppears
        case jellyfinTitleRevertsBeforeReceipt, jellyfinSlowPlayback, jellyfinRejectedWithUnrelatedPlayback
        case jellyfinRejectedRokuPlayer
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
    private var jellyfinRestartedAt: ContinuousClock.Instant?
    private var jellyfinReportedRestart = false
    private var jellyfinReportedAdvance = false
    private var libraryReads = 0
    private var sessionReads = 0

    init(provider: WatchProvider, scenario: Scenario? = nil) {
        self.provider = provider
        self.scenario = scenario
        let plexIsIdle = provider == .plex && (scenario == .plexIdle || scenario == .delayedPlayback)
        let jellyfinIsIdle = provider == .jellyfin && scenario == .jellyfinRejectedWithUnrelatedPlayback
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
        if provider == .jellyfin && scenario == .jellyfinSessionRenews { jellyfinSessionRenewed = true }
        let items = [item("show", show, type: "Series"), item("movie", "After the Rain", type: "Movie")]
        guard let search else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    func seasons(user: String, series: String) async throws -> [WatchItem] { [item("season", "Season 1", type: "Season")] }
    func episodes(user: String, series: String, season: String) async throws -> [WatchItem] { [episode(1), episode(2)] }

    func sessions(user: String) async throws -> [WatchPlayer] {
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
        if provider == .jellyfin, scenario == .jellyfinTitleRevertsBeforeReceipt, previousEpisode != nil {
            sessionReads += 1
            if sessionReads == 2 { current = previousEpisode }
        }
        let isVisible = playbackVisibleAt.map { ContinuousClock.now >= $0 } ?? true
        let item = (isVisible ? current : previousEpisode).map(episode)
        let id = jellyfinSessionRenewed ? "demo-jellyfin-renewed" : "demo-\(provider.rawValue)"
        let restartCase = scenario == .jellyfinRestartedItem || scenario == .jellyfinShortRestart
        let restarted = provider == .jellyfin && restartCase && previousEpisode == current
        let positionTicks: Int64
        if provider == .jellyfin && scenario == .jellyfinRestartBeforeReceipt {
            if jellyfinRestartedAt != nil, !jellyfinReportedRestart {
                jellyfinReportedRestart = true
                positionTicks = 0
            } else if let jellyfinRestartedAt,
                      ContinuousClock.now - jellyfinRestartedAt >= .seconds(4) {
                jellyfinReportedAdvance = true
                positionTicks = 4 * .ticksPerSecond
            } else {
                positionTicks = jellyfinReportedRestart ? .ticksPerSecond : 4 * .ticksPerSecond
            }
        } else if scenario == .jellyfinShortRestart {
            positionTicks = restarted ? 32 * .ticksPerSecond / 10 : 4 * .ticksPerSecond
        } else {
            positionTicks = restarted ? 0 : 42 * .ticksPerSecond
        }
        let changedAccount = provider == .jellyfin && scenario == .jellyfinDifferentAccount && previousEpisode != nil
        let userID = changedAccount ? "77777777111111111111111111111111" : "66666666111111111111111111111111"
        let endpoint = provider == .jellyfin && scenario == .jellyfinRejectedRokuPlayer ? "127.0.0.1" : "192.168.1.20"
        var players = [WatchPlayer(id: id, deviceID: provider.rawValue, deviceName: "Living Room TV",
                            client: provider.name, remoteEndPoint: endpoint, remoteControl: true,
                            nowPlaying: item, playState: item.map { _ in
                                .init(positionTicks: positionTicks, isPaused: paused)
                            }, userID: provider == .jellyfin ? userID : nil)]
        if provider == .jellyfin, scenario == .jellyfinSiblingAppears, previousEpisode != nil {
            players.insert(WatchPlayer(id: "demo-jellyfin-other", deviceID: "jellyfin-other", deviceName: "Other Jellyfin Player",
                                       client: provider.name, remoteEndPoint: "192.168.1.20", remoteControl: true,
                                       nowPlaying: episode(3), playState: .init(positionTicks: 30 * .ticksPerSecond, isPaused: false),
                                       userID: userID), at: 0)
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
        return try await play(items, on: session, command: command, startTicks: startTicks,
                              deadline: nil, beginDispatch: nil)
    }

    func play(_ items: [String], on session: String, command: WatchPlayCommand, startTicks: Int64?,
              deadline: ContinuousClock.Instant?, beginDispatch: WatchPlayDispatch?) async throws -> WatchPlayReceipt {
        if let beginDispatch, !(await beginDispatch()) { throw CancellationError() }
        try Task.checkCancellation()
        if provider == .jellyfin {
            if scenario == .jellyfinAcceptedWithoutPlayback { return .sent }
            if scenario == .jellyfinLostRestart { throw JellyfinAPI.Failure.unreachable }
            if scenario == .jellyfinRejectedWithUnrelatedPlayback {
                current = 3
                try await Task.sleep(for: .seconds(3))
                throw JellyfinAPI.Failure.status(404)
            }
            if scenario == .jellyfinRejectedRokuPlayer { throw JellyfinAPI.Failure.status(404) }
        }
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
        if provider == .jellyfin && scenario == .jellyfinTitleRevertsBeforeReceipt {
            sessionReads = 0
            let deadline = ContinuousClock.now + .seconds(12)
            while sessionReads < 2 && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            return .sent
        }
        if provider == .jellyfin && scenario == .jellyfinRestartBeforeReceipt {
            jellyfinRestartedAt = .now
            jellyfinReportedRestart = false
            jellyfinReportedAdvance = false
            let deadline = ContinuousClock.now + .seconds(14)
            while !jellyfinReportedAdvance && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            return .sent
        }
        if provider == .jellyfin && scenario == .jellyfinLostReceipt {
            throw JellyfinAPI.Failure.unreachable
        }
        paused = provider == .plex && scenario == .pausedReplay
        if provider == .jellyfin && (scenario == .jellyfinDelayedPlayback || scenario == .jellyfinSlowPlayback) {
            playbackVisibleAt = ContinuousClock.now + .seconds(scenario == .jellyfinSlowPlayback ? 23 : 6)
            return .sent
        }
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
    }

    func send(_ command: PlexTransportCommand, to player: String,
              isCurrent: @escaping @MainActor @Sendable () -> Bool) async throws {
        guard await isCurrent() else { return }
        if command == .pause { paused = true }
        if command == .resume { paused = false }
        if command == .stop { current = nil }
        if command == .next, scenario == .itemlessTimeline {
            current = 2
            paused = true
        }
    }
}
#endif
