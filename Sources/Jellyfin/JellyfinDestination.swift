import Foundation

/// A picker choice belongs to a Jellyfin client. Automatic selection belongs to the selected TV.
struct JellyfinDestination {
    let tvHost: String?
    let selectedClient: String?
    var selectedOnTV: Bool? = false
    var requiresLocalSessionForLocalChoice = false
    var selectedSessionID: String?
    var distinctSessionIDs: Set<String> = []
    var verifiedExternalEndpoint: String?

    var targetsSelectedTV: Bool {
        tvHost != nil && (selectedClient == nil || selectedOnTV == true)
    }

    func session(in sessions: [WatchPlayer]) -> WatchPlayer? {
        if let selectedClient {
            let chosen = sessions.filter { $0.destinationID == selectedClient }
            if let selectedSessionID, let exact = chosen.first(where: { $0.id == selectedSessionID }) {
                return exact
            }
            guard requiresLocalSessionForLocalChoice, let tvHost else { return chosen.first }
            guard let selectedOnTV else { return selectedSessionID == nil && chosen.count == 1 ? chosen.first : nil }
            if selectedOnTV {
                let local = chosen.filter { $0.isAt(tvHost) && !distinctSessionIDs.contains($0.id) }
                return selectedSessionID == nil || local.count == 1 ? local.first : nil
            }
            let external = chosen.filter {
                guard let endpoint = $0.remoteEndPoint, !endpoint.isEmpty, !$0.isAt(tvHost),
                      !distinctSessionIDs.contains($0.id) else { return false }
                if selectedSessionID == nil { return true }
                guard let verifiedExternalEndpoint else { return false }
                return WatchPlayer.address(endpoint, matches: verifiedExternalEndpoint)
                    || WatchPlayer.address(verifiedExternalEndpoint, matches: endpoint)
            }
            return external.count == 1 ? external.first : nil
        }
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

struct RokuPlayback {
    let tv: TVDevice
    private let provider: WatchProvider
    var didDispatch = false
    private var revoked = false
    private var lastKnownOnTV: Bool?
    private var supersededOnTV = false
    private var binding: WatchSessionBinding?
    private var observedSessionID: String?
    private(set) var dispatchedPlayer: WatchPlayer?
    private(set) var dispatchedLocalBinding: WatchSessionBinding?
    private(set) var unlocatedDeliveryWasInterrupted = false

    // After Open, a pending command can continue only when it is bound elsewhere.
    var canDispatch: Bool { !revoked && (!supersededOnTV || lastKnownOnTV == false) }
    var shouldCancelUnsent: Bool { revoked && !didDispatch }
    var canOpenNativeApp: Bool { !supersededOnTV }
    private var isBoundLocally: Bool { binding != nil && lastKnownOnTV == true }

    init(tv: TVDevice, provider: WatchProvider = .jellyfin, lastKnownOnTV: Bool? = nil) {
        self.tv = tv
        self.provider = provider
        self.lastKnownOnTV = lastKnownOnTV
    }

    mutating func bind(to session: WatchPlayer) {
        if let binding {
            if !binding.matches(session) { lastKnownOnTV = nil }
        } else if let observedSessionID, observedSessionID != session.id {
            lastKnownOnTV = nil
        }
        binding = WatchSessionBinding(session)
        if let isOnTV = location(of: session) { lastKnownOnTV = isOnTV }
        if supersededOnTV && lastKnownOnTV == true { revoked = true }
    }

    mutating func markDispatched(to player: WatchPlayer, savedLocalSelection: Bool = false) {
        didDispatch = true
        dispatchedPlayer = player
        let endpointIsMissing = player.remoteEndPoint?.isEmpty != false
        dispatchedLocalBinding = player.isAt(tv.host) || (endpointIsMissing && savedLocalSelection)
            ? WatchSessionBinding(player, inferredEndpoint: tv.host) : nil
        unlocatedDeliveryWasInterrupted = false
    }

    mutating func supersede(on tv: TVDevice, destination: JellyfinDestination, sessions: [WatchPlayer]) {
        guard self.tv.id == tv.id else { return }
        // The selected player may not have appeared in a listing yet.
        supersededOnTV = true
        observe(destination: destination, sessions: sessions)
    }

    mutating func observe(destination: JellyfinDestination, sessions: [WatchPlayer],
                          trackDeliveryContinuity: Bool = false) {
        if trackDeliveryContinuity, didDispatch, let binding,
           !sessions.contains(where: binding.matchesObservedAddress) {
            if isBoundLocally { revoked = true }
            if binding.endpoint == nil { unlocatedDeliveryWasInterrupted = true }
        }
        if binding == nil, let candidate = destination.session(in: sessions) {
            if let observedSessionID, observedSessionID != candidate.id || location(of: candidate) == nil {
                lastKnownOnTV = nil
            }
            observedSessionID = candidate.id
        }
        if let binding, lastKnownOnTV == false,
           !sessions.contains(where: binding.matchesObservedAddress) {
            lastKnownOnTV = nil
        }
        if let isOnTV = observedLocation(for: destination, in: sessions) {
            lastKnownOnTV = isOnTV
        }
        if supersededOnTV && targets(tv, destination: destination, sessions: sessions) {
            revoked = true
        }
    }

    func targets(_ tv: TVDevice, destination: JellyfinDestination, sessions: [WatchPlayer]) -> Bool {
        guard self.tv.id == tv.id else { return false }
        // A listing can omit the player's address while a request is preparing.
        return observedLocation(for: destination, in: sessions)
            ?? lastKnownOnTV ?? destination.targetsSelectedTV
    }

    private func observedLocation(for destination: JellyfinDestination, in sessions: [WatchPlayer]) -> Bool? {
        guard let binding else { return destination.session(in: sessions).flatMap(location) }
        let receiverRows = sessions.filter(binding.identifies)
        if receiverRows.contains(where: { $0.isAt(tv.host) }) { return true }
        // Plex dispatches to the machine identifier through the server.
        if provider == .plex { return receiverRows.first.flatMap(location) }
        return receiverRows.first(where: binding.matches).flatMap(location)
    }

    private func location(of session: WatchPlayer) -> Bool? {
        guard session.remoteEndPoint?.isEmpty == false else { return nil }
        return session.isAt(tv.host)
    }
}

/// Stable picker identity can be shared by more than one live server session.
struct WatchSessionBinding: Hashable, Sendable {
    let sessionID: String
    let clientID: String
    let endpoint: String?

    init(_ player: WatchPlayer, inferredEndpoint: String? = nil) {
        sessionID = player.id
        clientID = player.destinationID
        endpoint = player.remoteEndPoint.flatMap { $0.isEmpty ? nil : $0 } ?? inferredEndpoint
    }

    func identifies(_ player: WatchPlayer) -> Bool {
        sessionID == player.id && clientID == player.destinationID
    }

    func matches(_ player: WatchPlayer) -> Bool {
        guard identifies(player) else { return false }
        guard let endpoint, let other = player.remoteEndPoint, !other.isEmpty else { return true }
        return WatchPlayer.address(endpoint, matches: other) || WatchPlayer.address(other, matches: endpoint)
    }

    func matchesObservedAddress(_ player: WatchPlayer) -> Bool {
        matches(player) && (endpoint == nil || player.remoteEndPoint?.isEmpty == false)
    }
}

struct JellyfinPlaybackAttempt {
    enum Action: Equatable {
        case wait, confirmed
        case send(WatchPlayer)
    }

    private enum Rejection { case awaitingDisappearance, canRetry, exhausted }

    var destination: JellyfinDestination
    private let keepsSessionBinding: Bool
    private var rejections: [String: Rejection] = [:]
    private var lastDelivery: (binding: WatchSessionBinding, time: ContinuousClock.Instant)?
    private var deliveryError: Error?

    var hasDeliveryToConfirm: Bool { lastDelivery != nil }
    var deliveredBinding: WatchSessionBinding? { lastDelivery?.binding }

    init(destination: JellyfinDestination, keepsSessionBinding: Bool = false) {
        self.destination = destination
        self.keepsSessionBinding = keepsSessionBinding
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
                       canDispatch: Bool = true, confirmingIn observedSessions: [WatchPlayer]? = nil,
                       playing: (WatchItem) -> Bool) -> Action {
        if keepsSessionBinding, let lastDelivery {
            if refreshed, (observedSessions ?? sessions).contains(where: { session in
                lastDelivery.binding.matchesObservedAddress(session) && session.nowPlaying.map(playing) == true
            }) {
                return .confirmed
            }
            // Without an original address, a later listing cannot establish a safe retry.
            if lastDelivery.binding.endpoint == nil { return .wait }
        }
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
            guard rejection == nil || rejection == .canRetry else { return false }
            guard let lastDelivery else { return true }
            return keepsSessionBinding ? lastDelivery.binding.matchesObservedAddress(session)
                : lastDelivery.binding.clientID == session.destinationID
        }
        guard let session = destination.session(in: candidates) else { return .wait }
        if let lastDelivery {
            if !keepsSessionBinding, let item = session.nowPlaying, playing(item) { return .confirmed }
            if now - lastDelivery.time <= .seconds(8) { return .wait }
        }
        return canDispatch ? .send(session) : .wait
    }

    mutating func record(_ error: Error?, for session: WatchPlayer, at now: ContinuousClock.Instant) {
        if Self.missingPlayer(error) {
            deliveryError = nil
            rejections[session.id] = rejections[session.id] == nil ? .awaitingDisappearance : .exhausted
        } else {
            // A lost response can still mean the player received Play (or Shuffle).
            deliveryError = error
            lastDelivery = (WatchSessionBinding(session), now)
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
        var sessionID: String?
        var verifiedExternalEndpoint: String?
        var coListedSessionIDs: Set<String>?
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

    func accountChoices(server: String, user: String) -> [String: Choice] {
        let account = server + "/" + user
        return choices.compactMapValues { $0[account] }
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

    mutating func observe(_ sessions: [WatchPlayer], server: String, user: String,
                          excludingTVIDs: Set<String> = []) {
        let account = server + "/" + user
        for (tvID, accounts) in choices where !excludingTVIDs.contains(tvID) {
            // A confirmed Jellyfin session on this Roku can also correct a choice made before its address changed.
            let learnsRokuLocation = storageKey == Self.key && tvID.hasPrefix(TVBrand.roku.rawValue + "@")
            guard let choice = accounts[account],
                  choice.onSelectedTV == nil || (learnsRokuLocation && choice.onSelectedTV == false),
                  let at = tvID.firstIndex(of: "@") else { continue }
            let host = String(tvID[tvID.index(after: at)...])
            let matching = sessions.filter {
                $0.destinationID == choice.clientID && (choice.sessionID == nil || $0.id == choice.sessionID)
            }
            if learnsRokuLocation, choice.onSelectedTV == false, choice.sessionID == nil {
                let external = matching.filter { $0.remoteEndPoint?.isEmpty == false && !$0.isAt(host) }
                if external.count == 1, let player = external.first {
                    choices[tvID]?[account] = Choice(clientID: choice.clientID, onSelectedTV: false, sessionID: player.id,
                                                     verifiedExternalEndpoint: player.remoteEndPoint)
                }
                // The remaining Roku row can share this client ID without being the saved receiver.
                continue
            }
            guard matching.first?.isAt(host) == true else { continue }
            if learnsRokuLocation, choice.sessionID == nil,
               matching.contains(where: { $0.remoteEndPoint?.isEmpty == false && !$0.isAt(host) }) {
                continue
            }
            choices[tvID]?[account] = Choice(clientID: choice.clientID, onSelectedTV: true, sessionID: choice.sessionID,
                                             coListedSessionIDs: choice.coListedSessionIDs)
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
