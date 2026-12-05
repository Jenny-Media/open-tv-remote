import Foundation

/// A picker choice belongs to a Jellyfin client. Automatic selection belongs to the selected TV.
struct JellyfinDestination {
    let tvHost: String?
    let selectedClient: String?
    var selectedOnTV = false

    var targetsSelectedTV: Bool {
        tvHost != nil && (selectedClient == nil || selectedOnTV)
    }

    func session(in sessions: [WatchPlayer]) -> WatchPlayer? {
        if let selectedClient { return sessions.first { $0.destinationID == selectedClient } }
        guard let tvHost else { return nil }
        let local = sessions.filter { $0.isAt(tvHost) }
        return local.first(where: { $0.nowPlaying != nil }) ?? local.first
    }

    func shouldOpenApp(for session: WatchPlayer?) -> Bool {
        guard let tvHost, session?.nowPlaying == nil else { return false }
        if let session { return session.isAt(tvHost) }
        return targetsSelectedTV
    }

    func needsManualRokuPlayback(on brand: TVBrand?, session: WatchPlayer?) -> Bool {
        brand == .roku && targetsSelectedTV && session == nil
    }

    func unavailablePlayerMessage(on brand: TVBrand?, refreshed: Bool, hasOtherPlayers: Bool,
                                  provider: WatchProvider = .jellyfin) -> String {
        if provider == .plex {
            if !refreshed { return String(localized: "Couldn't check for Plex players. Check your server connection and try again.") }
            if hasOtherPlayers { return String(localized: "Choose a Plex player on the Watch tab.") }
            return String(localized: "No Plex player is available. Open Plex on the device you want to use and enable its remote control setting if available.")
        }
        guard refreshed else {
            return String(localized: "Couldn't check for Jellyfin players. Check your server connection and try again.")
        }
        let choosePlayer = String(localized: "Choose a Jellyfin player on the Watch tab.")
        if brand == .roku, targetsSelectedTV {
            let roku = String(localized: "Couldn't start playback on Roku. Open Jellyfin on your Roku and choose the video there.")
            return hasOtherPlayers ? roku + " " + choosePlayer : roku
        }
        if hasOtherPlayers { return choosePlayer }
        return String(localized: "No Jellyfin player is available. Open Jellyfin on the device you want to use and make sure you're signed in.")
    }

    enum Preparation: Equatable {
        case ready, openingApp, needsSession
        case couldNotOpen(String, needsPairing: Bool)
    }

    /// A foreground player can accept Jellyfin commands even if the TV cannot launch apps.
    func prepare(for session: WatchPlayer?, on tv: TVDevice?, provider: WatchProvider = .jellyfin,
                 openApp: (TVDevice) -> Bool?) -> Preparation {
        if provider == .jellyfin && tv?.brand == .roku {
            // The official Roku app does not register a remotely controllable session.
            return session == nil ? .needsSession : .ready
        }
        if shouldOpenApp(for: session), let tv, let opened = openApp(tv) {
            if opened { return .openingApp }
            if session == nil { return .couldNotOpen(tv.name, needsPairing: !tv.hasCredentials) }
        }
        return session == nil ? .needsSession : .ready
    }
}

struct JellyfinPlaybackAttempt {
    enum Action: Equatable {
        case wait, confirmed
        case send(WatchPlayer)
    }

    private enum Rejection { case awaitingDisappearance, canRetry, exhausted }

    let destination: JellyfinDestination
    private var rejections: [String: Rejection] = [:]
    private var lastDelivery: (client: String, time: ContinuousClock.Instant)?
    private var deliveryError: Error?

    init(destination: JellyfinDestination) {
        self.destination = destination
    }

    func failureMessage(on brand: TVBrand?, sessions: [WatchPlayer], refreshed: Bool,
                        provider: WatchProvider = .jellyfin) -> String {
        if let deliveryError { return deliveryError.localizedDescription }
        if lastDelivery != nil {
            return provider == .plex
                ? String(localized: "Couldn't confirm playback. Check your selected Plex player before trying again.")
                : String(localized: "Couldn't confirm playback. Check your selected Jellyfin player before trying again.")
        }
        return destination.unavailablePlayerMessage(on: brand, refreshed: refreshed || !rejections.isEmpty,
            hasOtherPlayers: refreshed && sessions.contains { rejections[$0.id] == nil }, provider: provider)
    }

    mutating func next(in sessions: [WatchPlayer], refreshed: Bool, at now: ContinuousClock.Instant,
                       playing: (WatchItem) -> Bool) -> Action {
        if !rejections.isEmpty {
            guard refreshed else { return .wait }
            // Jellyfin can reuse the same session ID when a player reconnects.
            let listedIDs = Set(sessions.map(\.id))
            for (id, state) in rejections where state == .awaitingDisappearance && !listedIDs.contains(id) {
                rejections[id] = .canRetry
            }
        }
        let candidates = sessions.filter { session in
            let rejection = rejections[session.id]
            return (rejection == nil || rejection == .canRetry)
                && (lastDelivery == nil || lastDelivery?.client == session.destinationID)
        }
        guard let session = destination.session(in: candidates) else { return .wait }
        if let lastDelivery {
            if let item = session.nowPlaying, playing(item) { return .confirmed }
            if now - lastDelivery.time <= .seconds(8) { return .wait }
        }
        return .send(session)
    }

    mutating func record(_ error: Error?, for session: WatchPlayer, at now: ContinuousClock.Instant) {
        if Self.missingPlayer(error) {
            deliveryError = nil
            rejections[session.id] = rejections[session.id] == nil ? .awaitingDisappearance : .exhausted
        } else {
            // A lost response can still mean the player received Play (or Shuffle).
            deliveryError = error
            lastDelivery = (session.destinationID, now)
        }
    }

    func awaitsDisappearance(of playerID: String) -> Bool {
        rejections[playerID] == .awaitingDisappearance
    }

    mutating func allowRetryAfterReopen(for playerID: String) {
        if awaitsDisappearance(of: playerID) { rejections[playerID] = .canRetry }
    }

    static func missingPlayer(_ error: Error?) -> Bool {
        if case .status(404) = error as? JellyfinAPI.Failure { return true }
        if case .playerUnavailable = error as? PlexAPI.Failure { return true }
        return false
    }
}

extension WatchPlayer {
    var destinationID: String { deviceID.map { "device:" + $0 } ?? "session:" + id }
}

/// Each TV has independent choices for the Jellyfin accounts used on this remote.
struct JellyfinTargetPreferences: Equatable {
    struct Choice: Codable, Equatable {
        let clientID: String
        let onSelectedTV: Bool?
    }

    private var choices: [String: [String: Choice]]
    private static let key = "jellyfin.explicitTargets.v3"
    private let storageKey: String

    init(defaults: UserDefaults = .standard, provider: WatchProvider = .jellyfin) {
        storageKey = provider == .jellyfin ? Self.key : "plex.explicitTargets.v1"
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([String: [String: Choice]].self, from: data) {
            choices = saved
            return
        }
        choices = [:]
        guard provider == .jellyfin else { return }
        // v2 held explicit client IDs but did not record whether that client was on the TV.
        // v1 also held inferred destinations and cannot establish a picker choice.
        let legacy = defaults.dictionary(forKey: "jellyfin.explicitTargets.v2") as? [String: String] ?? [:]
        for (key, clientID) in legacy {
            guard let slash = key.lastIndex(of: "/") else { continue }
            let account = String(key[..<slash])
            let tvID = String(key[key.index(after: slash)...])
            choices[tvID, default: [:]][account] = Choice(clientID: clientID, onSelectedTV: nil)
        }
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(choices), forKey: storageKey)
    }

    subscript(server: String, user: String, tvID: String?) -> Choice? {
        get { choices[tvID ?? ""]?[server + "/" + user] }
        set {
            let key = tvID ?? ""
            choices[key, default: [:]][server + "/" + user] = newValue
            if choices[key]?.isEmpty == true { choices.removeValue(forKey: key) }
        }
    }

    /// Keep the destination account's explicit choice and fill in any missing choices.
    mutating func migrateAccounts(from sources: [String], to destination: String) {
        for (tvID, var accounts) in choices {
            for source in sources {
                if let choice = accounts.removeValue(forKey: source), accounts[destination] == nil {
                    accounts[destination] = choice
                }
            }
            choices[tvID] = accounts
        }
    }

    mutating func observe(_ sessions: [WatchPlayer], server: String, user: String) {
        let account = server + "/" + user
        for (tvID, accounts) in choices {
            // Only enrich an older choice. A backgrounded TV can keep reporting its pre-move address.
            guard let choice = accounts[account], choice.onSelectedTV == nil,
                  let at = tvID.firstIndex(of: "@"),
                  let session = sessions.first(where: { $0.destinationID == choice.clientID }),
                  session.isAt(String(tvID[tvID.index(after: at)...])) else { continue }
            choices[tvID]?[account] = Choice(clientID: choice.clientID, onSelectedTV: true)
        }
    }

    /// Read all moves from the same snapshot so an address reused in the same sync cannot inherit a choice.
    mutating func reconcileTVs(_ changes: TVDeviceChanges) {
        let prior = choices
        for id in changes.removed.union(changes.moves.keys).union(changes.moves.values) { choices.removeValue(forKey: id) }
        for (old, new) in changes.moves {
            if changes.duplicates.contains(new), let existing = prior[new] {
                choices[new] = existing.merging(prior[old] ?? [:]) { _, source in source }
            } else {
                choices[new] = prior[old]
            }
        }
    }
}
