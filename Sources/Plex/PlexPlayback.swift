import Foundation

enum PlexPlaybackRead: Equatable, Sendable {
    case active(PlexPlaybackSnapshot)
    case stopped(queueID: Int?)
    case differentServer
    case unavailable

    var activeSnapshot: PlexPlaybackSnapshot? {
        if case .active(let snapshot) = self { return snapshot }
        return nil
    }

    func confirmed(queueID: Int) -> PlexPlaybackSnapshot? {
        guard let snapshot = activeSnapshot, snapshot.queueID == queueID else { return nil }
        return snapshot
    }
}

struct PlexPlaybackSnapshot: Equatable, Sendable {
    let queueID: Int?
    let itemID: String?
    let isPaused: Bool
    let positionTicks: Int64?

    func conflicts(with other: Self) -> Bool {
        if let queueID, let otherQueue = other.queueID, queueID != otherQueue { return true }
        if let itemID, let otherItem = other.itemID, itemID != otherItem { return true }
        return false
    }
}

enum PlexTransportCommand: Equatable, Sendable {
    case pause, resume, stop, next
    case seek(Int64)
}

/// Receiver observations authorize commands. The server listing only supplies display metadata.
struct PlexPlayback {
    struct Controls: Sendable {
        let playerID: String
        let generation: Int
        let snapshot: PlexPlaybackSnapshot

        func verifiedItem(in listing: WatchItem?) -> WatchItem? {
            guard let itemID = snapshot.itemID, listing?.id == itemID else { return nil }
            return listing
        }

        var positionTicks: Int64? { snapshot.itemID == nil ? nil : snapshot.positionTicks }

        fileprivate func matches(_ read: PlexPlaybackSnapshot) -> Bool {
            (snapshot.queueID == nil || snapshot.queueID == read.queueID) &&
            (snapshot.itemID == nil || snapshot.itemID == read.itemID)
        }
    }

    private enum Activity {
        case active(ContinuousClock.Instant)
        case inactive
    }

    private static let unavailableActivityGrace: Duration = .seconds(15)
    private var playerID: String?
    private var latestRead = PlexPlaybackRead.unavailable
    private var lastConfirmedActivity: Activity?
    private var latestStart: ContinuousClock.Instant?
    private var resetAt: ContinuousClock.Instant?
    private var knownQueueID: Int?
    private var knownItemID: String?
    private var generation = 0
    private var startingPlayerID: String?

    mutating func forgetObservation(at now: ContinuousClock.Instant) {
        playerID = nil
        latestRead = .unavailable
        lastConfirmedActivity = nil
        latestStart = nil
        resetAt = now
        knownQueueID = nil
        knownItemID = nil
        generation += 1
    }

    mutating func beginPlay(on player: String, at now: ContinuousClock.Instant) {
        startingPlayerID = player
        if playerID == player { forgetObservation(at: now) }
    }

    mutating func endPlay() {
        startingPlayerID = nil
    }

    mutating func observe(_ read: PlexPlaybackRead, on player: String, started: ContinuousClock.Instant) {
        guard startingPlayerID != player, resetAt.map({ started >= $0 }) ?? true else { return }
        if let latestStart, started < latestStart {
            if player == playerID, latestRead.activeSnapshot != nil {
                checkOutOfOrderIdentity(read)
            }
            return
        }
        latestStart = started
        if player != playerID {
            playerID = player
            lastConfirmedActivity = nil
            knownQueueID = nil
            knownItemID = nil
            generation += 1
        }
        switch read {
        case .active(let snapshot):
            lastConfirmedActivity = .active(started)
            if let newQueue = snapshot.queueID, let knownQueueID, newQueue != knownQueueID {
                generation += 1
                knownItemID = nil
            } else if let newItem = snapshot.itemID, let knownItemID, newItem != knownItemID {
                generation += 1
            }
            knownQueueID = snapshot.queueID ?? knownQueueID
            knownItemID = snapshot.itemID ?? knownItemID
        case .stopped, .differentServer:
            lastConfirmedActivity = .inactive
            generation += 1
            knownQueueID = nil
            knownItemID = nil
        case .unavailable:
            break
        }
        latestRead = read
    }

    private mutating func checkOutOfOrderIdentity(_ read: PlexPlaybackRead) {
        // An older request can still reveal a conflict before a pending command is sent.
        switch read {
        case .active(let snapshot):
            if conflictsWithKnownIdentity(snapshot) {
                generation += 1
            } else {
                knownQueueID = knownQueueID ?? snapshot.queueID
                knownItemID = knownItemID ?? snapshot.itemID
            }
        case .stopped, .differentServer:
            generation += 1
        case .unavailable:
            break
        }
    }

    private func conflictsWithKnownIdentity(_ snapshot: PlexPlaybackSnapshot) -> Bool {
        if let knownQueueID, let queueID = snapshot.queueID, knownQueueID != queueID { return true }
        if let knownItemID, let itemID = snapshot.itemID, knownItemID != itemID { return true }
        return false
    }

    func controls(on player: String) -> Controls? {
        guard startingPlayerID != player, playerID == player, let snapshot = latestRead.activeSnapshot else { return nil }
        return Controls(playerID: player, generation: generation, snapshot: snapshot)
    }

    /// Allow a brief gap in timeline reads before falling back to the server listing.
    func confirmedActivity(on player: String, listedAsPlaying: Bool, at now: ContinuousClock.Instant = .now) -> Bool? {
        guard playerID == player, startingPlayerID != player else { return nil }
        switch lastConfirmedActivity {
        case .active(let confirmedAt):
            guard latestRead != .unavailable || listedAsPlaying || now - confirmedAt < Self.unavailableActivityGrace else {
                return nil
            }
            return true
        case .inactive:
            return false
        case nil:
            return nil
        }
    }

    func isUpdating(on player: String) -> Bool {
        startingPlayerID == player || playerID != player || latestRead == .unavailable
    }

    func permits(_ presented: Controls, checked: PlexPlaybackRead) -> Bool {
        guard let fresh = checked.activeSnapshot, let current = controls(on: presented.playerID) else { return false }
        // A sparse poll may update the display while a conflicting command check is in flight.
        guard !conflictsWithKnownIdentity(fresh) else { return false }
        return current.generation == presented.generation &&
            presented.matches(fresh) && presented.matches(current.snapshot) && !fresh.conflicts(with: current.snapshot)
    }

    func command(_ action: WatchPlaybackControl, seekBy seconds: Int64?, for presented: Controls,
                 checked: PlexPlaybackRead) -> PlexTransportCommand? {
        guard permits(presented, checked: checked), let current = controls(on: presented.playerID) else { return nil }
        switch action {
        case .playPause:
            let wantsPause = !presented.snapshot.isPaused
            guard current.snapshot.isPaused != wantsPause else { return nil }
            return wantsPause ? .pause : .resume
        case .stop: return .stop
        case .next: return .next
        case .seek:
            guard let position = current.positionTicks, let seconds else { return nil }
            let (offset, overflow) = position.addingReportingOverflow(seconds * .ticksPerSecond)
            let ticks = overflow ? (seconds > 0 ? Int64.max : 0) : max(0, offset)
            return .seek(ticks)
        }
    }
}
