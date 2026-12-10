import CryptoKit
import Foundation
import Observation
import Security

/// One optional media library and its connected playback destinations.
@MainActor
@Observable
final class WatchLibraryStore {
    let provider: WatchProvider

    struct Server: Codable, Hashable {
        var url: URL
        var name: String
        var id: String
        var userID: String
        var userName: String
    }

    /// Just enough of an item to draw and open it without asking the server first.
    struct Pin: Codable, Hashable {
        var server: String
        var item: Item

        struct Item: Codable, Hashable {
            var id: String
            var name: String
            var type: String
            var collectionType: String?
            var artwork: [String: String]?

            init(_ item: WatchItem, keepArtwork: Bool) {
                id = item.id
                name = item.name
                type = item.type
                collectionType = item.collectionType
                artwork = keepArtwork ? item.imageTags : nil
            }

            var watchItem: WatchItem {
                WatchItem(id: id, name: name, type: type, collectionType: collectionType, seriesName: nil, seriesID: nil,
                             seasonNumber: nil, episodeNumber: nil, year: nil, overview: nil, runTimeTicks: nil,
                             imageTags: artwork ?? ["Primary": ""], userData: nil)
            }
        }
    }

    struct Found: Identifiable, Hashable {
        let id: String
        let url: URL
        let name: String
    }

    enum PlayStatus: Equatable {
        case idle
        case openingApp
        case starting(String, shuffled: Bool)
        case sent(String, shuffled: Bool)
        case requestSent
        case failed(String)
    }

    var isEnabled: Bool {
        didSet {
            if !usesDemoLibrary {
                if provider == .jellyfin { CloudSettings.set(isEnabled, forKey: Keys.enabled) }
                else { UserDefaults.standard.set(isEnabled, forKey: Keys.plexEnabled) }
            }
            if !isEnabled {
                cancelSignIn()
                cancelPlayback()
                onPlaybackStateChanged?()
            }
        }
    }

    private(set) var server: Server? {
        didSet {
            if server != oldValue {
                cancelPlayback()
                clearContents()
            }
        }
    }
    private(set) var found: [Found] = []
    private(set) var isScanning = false
    private(set) var quickConnectCode: String?
    private(set) var passwordOnly = false
    private(set) var signInError: String?
    private(set) var isSigningIn = false
    private(set) var sessions: [WatchPlayer] = []
    private(set) var watchSessionsCurrent = false
    private var hasSessionListing = false
    @ObservationIgnored private var watchSessionPollers = 0
    @ObservationIgnored private var latestSessionRefresh: ContinuousClock.Instant?
    private struct PlayerAddress {
        let endpoint: String
        let listedAt: ContinuousClock.Instant
        let previousEndpoint: String?
        var continuouslyListed = true
    }
    private struct RokuMove {
        let at: ContinuousClock.Instant
        let manualDestination: JellyfinDestination?
        let localClient: String?
        let localSessionID: String?
        let returningSessionID: String?
        let previousHosts: Set<String>
        let followedSessions: [String: String]
        var awaitingListing = true
        var previousOccupants: Set<String>

        func isPreviousAddress(_ endpoint: String) -> Bool {
            previousHosts.contains { WatchPlayer.address(endpoint, matches: $0) }
        }

        func isDifferentSelection(_ sessionID: String, selectedSessionID: String?) -> Bool {
            guard let localSessionID, selectedSessionID == sessionID else { return false }
            return localSessionID != sessionID
        }
    }
    private var playerAddresses: [String: [String: PlayerAddress]] = [:]
    private var rokuMoves: [String: RokuMove] = [:]
    private struct VacatedRokuAddress {
        let at: ContinuousClock.Instant
        var sessionIDs: Set<String>
    }
    private var vacatedRokuAddresses: [String: VacatedRokuAddress] = [:]
    private struct RokuJellyfinRejection {
        let at: ContinuousClock.Instant
        let itemID: String?
        let positionTicks: Int64?
        let isPaused: Bool?
    }
    private var rejectedRokuJellyfinSessions: [WatchSessionBinding: RokuJellyfinRejection] = [:]
    private(set) var playStatus: PlayStatus = .idle
    private(set) var playbackFeedbackTarget: String?
    private var plexPlayback = PlexPlayback()
    private(set) var plexSelectionRevision = 0
    private struct PlexTransport {
        let id: UUID
        let task: Task<Void, Never>
        let destination: JellyfinDestination?
        var roku: RokuPlayback?
    }
    private var plexTransport: PlexTransport?
    private var attempt: Task<Void, Never>?
    @ObservationIgnored private var rokuPlayback: RokuPlayback?
    private struct PendingJellyfinPlayback {
        enum Delivery { case waiting, accepted, uncertain }

        var observation: JellyfinPlaybackObservation?
        let tv: TVDevice?
        var delivery: Delivery = .waiting
        var observedPlayback = false
    }
    @ObservationIgnored private var pendingJellyfinPlayback: PendingJellyfinPlayback?
    private var confirmedJellyfinReceiver: (tv: TVDevice, receiver: JellyfinPlaybackObservation)?
    typealias Launch = @MainActor (TVAppLaunch) -> Bool
    @ObservationIgnored private var launchID: UUID?
    private var selectedTargets: JellyfinTargetPreferences {
        didSet {
            #if DEBUG
            guard layoutFixture == nil else { return }
            #endif
            if selectedTargets != oldValue { selectedTargets.save() }
        }
    }
    /// Rows on the remote screen.
    private(set) var resume: [WatchItem] = []
    private(set) var libraries: [WatchItem] = []
    private(set) var homeError: String?
    private(set) var resumeError: String?
    private(set) var credentialRevision = 0
    @ObservationIgnored var onPlaybackRequest: (() -> Void)?
    @ObservationIgnored var onPlaybackTargetActivated: (() -> Void)?
    @ObservationIgnored var onPlaybackStateChanged: (() -> Void)?

    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var pending: URL?
    private var plexConnection: PlexConnection?
    private var pendingPlexConnectionUpdate: (@MainActor () -> Void)?
    #if DEBUG
    private let layoutFixture: WatchLayoutFixture?
    #endif

    var needsPlexConnectionConfirmation: Bool { pendingPlexConnectionUpdate != nil }

    init(provider: WatchProvider = .jellyfin) {
        self.provider = provider
        selectedTargets = JellyfinTargetPreferences(provider: provider)
        #if DEBUG
        if DemoMode.isEnabled && UserDefaults.standard.bool(forKey: "demoWatchLibrary") {
            let scenario = UserDefaults.standard.string(forKey: "demoWatchScenario")
                .flatMap(WatchLayoutFixture.Scenario.init(rawValue:))
            layoutFixture = WatchLayoutFixture(provider: provider, scenario: scenario)
            isEnabled = true
            server = Server(url: URL(string: "http://127.0.0.1")!, name: provider.name,
                            id: "demo-watch-\(provider.rawValue)", userID: "demo", userName: "Demo")
            allPins = []
            return
        }
        layoutFixture = nil
        #endif
        isEnabled = UserDefaults.standard.bool(forKey: provider == .jellyfin ? Keys.enabled : Keys.plexEnabled)
        let connection = provider == .plex ? Keychain.plexConnection() : nil
        plexConnection = connection
        server = provider == .plex ? connection?.server ?? Keys.legacyPlexServer() : Keys.loadServer()
        allPins = Keys.loadPins(provider)
    }

    var isReady: Bool { isEnabled && api?.token != nil }

    var usesDemoLibrary: Bool {
        #if DEBUG
        layoutFixture != nil
        #else
        false
        #endif
    }

    var api: (any WatchLibraryAPI)? {
        guard let server else { return nil }
        #if DEBUG
        if let layoutFixture { return layoutFixture }
        #endif
        if provider == .plex {
            guard let plexConnection else { return nil }
            return PlexAPI(baseURL: plexConnection.server.url, deviceID: Keys.deviceID, token: plexConnection.token,
                           serverID: plexConnection.server.id)
        }
        return JellyfinAPI(baseURL: server.url, deviceID: Keys.deviceID, token: Keychain.token(for: server.id))
    }

    // MARK: Finding a server

    /// Sweep the local subnet for the provider's public server identity.
    func scan() {
        guard !usesDemoLibrary, !isScanning else { return }
        isScanning = true
        found = []
        Task {
            let provider = self.provider
            let deviceID = Keys.deviceID
            let port: UInt16 = provider == .jellyfin ? 8096 : 32400
            let hosts = LocalNetwork.subnetHosts()
            for chunk in stride(from: 0, to: hosts.count, by: 64).map({ Array(hosts[$0..<min($0 + 64, hosts.count)]) }) {
                guard isEnabled else { break }
                let results = await withTaskGroup(of: Found?.self) { group in
                    for host in chunk {
                        group.addTask {
                            guard await PortProbe.isOpen(host, port, timeout: 0.6),
                                  let url = URL(string: "http://\(host):\(port)") else { return nil }
                            if provider == .plex {
                                let api = PlexAPI(baseURL: url, deviceID: deviceID, token: nil)
                                guard let info = try? await api.publicIdentity() else { return nil }
                                return Found(id: info.machineIdentifier, url: url, name: info.friendlyName ?? host)
                            }
                            guard let info = await JellyfinAPI.publicInfo(url) else { return nil }
                            return Found(id: info.id, url: url, name: info.serverName)
                        }
                    }
                    var out: [Found] = []
                    for await result in group { if let result { out.append(result) } }
                    return out
                }
                // A server with both Wi-Fi and Ethernet answers twice; keep one.
                for result in results where !found.contains(where: { $0.id == result.id }) {
                    found.append(result)
                }
            }
            isScanning = false
        }
    }

    // MARK: Signing in

    func connectPlex(to url: URL, token: String, updating existing: Server? = nil) {
        guard !usesDemoLibrary, provider == .plex, let url = PlexAPI.localURL(url.absoluteString), !token.isEmpty else { return }
        if let existing, existing != server { return }
        cancelSignIn()
        let previousServer = server
        let previousToken = plexConnection?.token
        isSigningIn = true
        signInTask = Task { [self] in
            defer { if !Task.isCancelled { isSigningIn = false } }
            do {
                let probe = PlexAPI(baseURL: url, deviceID: Keys.deviceID, token: nil)
                let discovered = try await probe.publicIdentity()
                if let existing, existing.id != discovered.machineIdentifier { throw PlexAPI.Failure.differentServer }
                let api = PlexAPI(baseURL: url, deviceID: Keys.deviceID, token: token, serverID: discovered.machineIdentifier)
                async let ownerLookup = api.verifiedOwner()
                let info = try await api.identity()
                let owner = await ownerLookup.map { Self.plexScope($0, kind: "owner") }
                let prior = previousServer.flatMap { $0.id == info.machineIdentifier ? $0 : nil }
                let tokenScope = Self.plexScope(token, kind: "token")
                let sameToken = prior != nil && (previousToken == token || prior?.userID == tokenScope)
                var previousOwner = prior.flatMap { $0.userName.isEmpty ? nil : $0.userName }
                // A saved credential may only be checked at the address it was saved for.
                if let prior, !sameToken, let owner, previousOwner != owner, let previousToken {
                    let previous = PlexAPI(baseURL: prior.url, deviceID: Keys.deviceID, token: previousToken, serverID: prior.id)
                    previousOwner = await previous.verifiedOwner().map { Self.plexScope($0, kind: "owner") } ?? previousOwner
                }
                let savedOwner = Keys.plexTokenOwner(for: tokenScope, server: info.machineIdentifier)
                let verifiedOwner = owner ?? (sameToken ? previousOwner : nil) ?? savedOwner
                let connected = Server(url: url, name: info.friendlyName ?? "Plex", id: info.machineIdentifier,
                                       userID: verifiedOwner ?? tokenScope, userName: verifiedOwner ?? "")
                let connection = PlexConnection(server: connected, token: token)
                try Task.checkCancellation()
                guard previousServer == server else { return }

                // An unchanged credential still identifies the account after its display name changes.
                let sameAccount = sameToken || (previousOwner != nil && (previousOwner == verifiedOwner || previousOwner == savedOwner))
                let scopes = [sameAccount ? prior?.userID : nil, savedOwner, tokenScope]
                let save: @MainActor () -> Void = { [weak self] in
                    guard let self, self.server == previousServer else { return }
                    self.savePlexConnection(connection, tokenScope: tokenScope, preferenceScopes: scopes)
                }
                if existing != nil, !sameAccount {
                    pendingPlexConnectionUpdate = save
                } else {
                    save()
                }
            } catch {
                guard !Task.isCancelled else { return }
                signInError = error.localizedDescription
            }
        }
    }

    func confirmPlexConnectionUpdate() {
        let save = pendingPlexConnectionUpdate
        pendingPlexConnectionUpdate = nil
        save?()
    }

    private func savePlexConnection(_ connection: PlexConnection, tokenScope: String, preferenceScopes: [String?]) {
        guard Keychain.savePlexConnection(connection) else {
            signInError = String(localized: "Couldn't save your Plex token.")
            return
        }
        let connected = connection.server
        if !connected.userName.isEmpty {
            let earlierScope = Keys.legacyPlexPreferenceScope(for: connected.userName, server: connected.id)
            migratePlexPreferences(from: [earlierScope] + preferenceScopes, to: connected)
            Keys.rememberPlexTokenOwner(connected.userName, for: tokenScope, server: connected.id,
                                       replacing: Set(preferenceScopes.compactMap { $0 }))
        }
        plexConnection = connection
        credentialRevision += 1
        if server == connected {
            cancelPlayback()
            clearContents()
        }
        server = connected
        Keys.clearLegacyPlexServer()
    }

    private static func plexScope(_ value: String, kind: String) -> String {
        kind + ":" + SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Starts Quick Connect: the user approves our code from a Jellyfin app they're already signed in to.
    func signIn(to url: URL) {
        guard !usesDemoLibrary else { return }
        cancelSignIn()
        pending = url
        signInError = nil
        signInTask = Task {
            let api = JellyfinAPI(baseURL: url, deviceID: Keys.deviceID)
            guard await api.quickConnectEnabled() else {
                passwordOnly = true
                return
            }
            do {
                var state = try await api.initiateQuickConnect()
                quickConnectCode = state.code
                for _ in 0..<150 where !Task.isCancelled && !state.authenticated {
                    try await Task.sleep(for: .seconds(2))
                    state = try await api.quickConnectState(secret: state.secret)
                }
                guard state.authenticated else {
                    if !Task.isCancelled { signInError = String(localized: "The code expired. Try again.") }
                    quickConnectCode = nil
                    return
                }
                finish(try await api.authenticate(quickConnectSecret: state.secret), url: url)
            } catch is CancellationError {
            } catch {
                signInError = error.localizedDescription
                quickConnectCode = nil
            }
        }
    }

    func signIn(to url: URL, username: String, password: String) {
        guard !usesDemoLibrary else { return }
        signInError = nil
        signInTask?.cancel()
        signInTask = Task {
            do {
                let api = JellyfinAPI(baseURL: url, deviceID: Keys.deviceID)
                finish(try await api.authenticate(username: username, password: password), url: url)
            } catch {
                signInError = error.localizedDescription
            }
        }
    }

    func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        pendingPlexConnectionUpdate = nil
        if provider == .plex { signInError = nil }
        quickConnectCode = nil
        passwordOnly = false
        pending = nil
        isSigningIn = false
    }

    var signingInTo: URL? { pending }

    private func finish(_ auth: JellyfinAuth, url: URL) {
        Task {
            let info = await JellyfinAPI.publicInfo(url)
            let id = info?.id ?? url.absoluteString
            Keychain.setToken(auth.accessToken, for: id)
            server = Server(url: url, name: info?.serverName ?? url.host() ?? "Jellyfin", id: id,
                            userID: auth.user.id, userName: auth.user.name)
            Keys.saveServer(server)
            cancelSignIn()
        }
    }

    func signOut() {
        if usesDemoLibrary {
            cancelSignIn()
            server = nil
            return
        }
        if provider == .plex {
            cancelSignIn()
            if let connection = plexConnection, !connection.server.userName.isEmpty {
                let tokenScope = Self.plexScope(connection.token, kind: "token")
                Keys.rememberPlexTokenOwner(connection.server.userName, for: tokenScope, server: connection.server.id)
            }
            guard Keychain.savePlexConnection(nil) else {
                signInError = String(localized: "Couldn't disconnect from Plex.")
                return
            }
            plexConnection = nil
            credentialRevision += 1
            Keys.clearLegacyPlexServer()
        } else if let server {
            Keychain.setToken(nil, for: server.id)
        }
        server = nil
        if provider == .jellyfin { Keys.saveServer(nil) }
    }

    // MARK: Home rows

    private func clearContents() {
        sessions = []
        hasSessionListing = false
        latestSessionRefresh = nil
        pendingJellyfinPlayback = nil
        playerAddresses = [:]
        rokuMoves = [:]
        vacatedRokuAddresses = [:]
        rejectedRokuJellyfinSessions = [:]
        confirmedJellyfinReceiver = nil
        invalidatePlexPlayback()
        resume = []
        libraries = []
        homeError = nil
        resumeError = nil
        onPlaybackStateChanged?()
    }

    func refreshHome() async {
        guard let api, let server else { return }
        let revision = credentialRevision
        async let r = api.resume(user: server.userID)
        async let v = api.views(user: server.userID)
        do {
            let newResume = try await r
            guard !Task.isCancelled, self.server == server, revision == credentialRevision else { return }
            resume = newResume
            resumeError = nil
        } catch {
            guard !Task.isCancelled, self.server == server, revision == credentialRevision else { return }
            if provider == .plex {
                resume = []
                resumeError = String(localized: "Couldn't load Continue Watching.")
            }
        }
        do {
            let newLibraries = try await v
            guard !Task.isCancelled, self.server == server, revision == credentialRevision else { return }
            libraries = newLibraries
            homeError = nil
        } catch {
            guard provider == .plex, !Task.isCancelled, self.server == server, revision == credentialRevision else { return }
            homeError = error.localizedDescription
        }
    }

    // MARK: Playing on the TV

    func pollWatchSessions(selectedPlexPlayer: @escaping @MainActor () -> String?) async {
        watchSessionPollers += 1
        watchSessionsCurrent = false
        defer {
            watchSessionPollers -= 1
            if watchSessionPollers == 0 {
                watchSessionsCurrent = false
                plexPlayback.forgetObservation(at: .now)
            }
        }
        while !Task.isCancelled {
            let refreshed = await refreshSessions()
            guard !Task.isCancelled else { return }
            watchSessionsCurrent = refreshed
            if refreshed, let player = selectedPlexPlayer() {
                await refreshPlexPlayback(on: player) { selectedPlexPlayer() == player }
            }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
        }
    }

    @discardableResult
    func refreshSessions() async -> Bool {
        let revision = credentialRevision
        let started = ContinuousClock.now
        guard let api, let server, let fresh = try? await api.sessions(user: server.userID),
              !Task.isCancelled, self.server == server, revision == credentialRevision else { return false }
        if let latestSessionRefresh, started < latestSessionRefresh { return true }
        latestSessionRefresh = started
        sessions = fresh
        hasSessionListing = true
        recordPlayerAddresses(fresh, server: server, at: started)
        if let confirmed = confirmedJellyfinReceiver {
            let players = locatedSessions(for: confirmed.tv)
            let destination = destination(for: confirmed.tv)
            let player = destination.boundReceiver(in: players, matching: confirmed.receiver.matchesReceiver)
            // Once the automatic controls follow another active player, release the old binding.
            if player == nil || (player?.nowPlaying == nil && destination.selectedClient == nil
                                 && destination.session(in: players)?.nowPlaying != nil) {
                confirmedJellyfinReceiver = nil
            }
        }
        checkJellyfinPlaybackObservation(listedAt: started)
        if !rejectedRokuJellyfinSessions.isEmpty {
            let observed = fresh.map(sessionWithKnownAddress)
            rejectedRokuJellyfinSessions = rejectedRokuJellyfinSessions.filter { binding, rejection in
                if started <= rejection.at { return true }
                guard let receiver = observed.first(where: binding.matches) else { return false }
                // A new item at the verified receiver is evidence of activity after the rejection.
                guard binding.matchesObservedAddress(receiver) else { return true }
                // An idle receiver can reconnect between polls with the same session ID.
                // A later fresh listing makes it eligible for a new tap after a brief cooldown.
                if started - rejection.at >= .seconds(10) { return false }
                guard let item = receiver.nowPlaying else { return true }
                return item.id == rejection.itemID
                    && receiver.playState?.positionTicks == rejection.positionTicks
                    && receiver.playState?.isPaused == rejection.isPaused
            }
        }
        if let destination = plexTransport?.destination, let tv = plexTransport?.roku?.tv {
            plexTransport?.roku?.observe(destination: destination, sessions: locatedSessions(for: tv))
            if plexTransport?.roku?.shouldCancelUnsent == true { cancelPlexTransport() }
        }
        if let tv = rokuPlayback?.tv {
            rokuPlayback?.observe(destination: destination(for: tv), sessions: locatedSessions(for: tv))
            if localRokuJellyfinDestination != nil, needsManualRokuPlayback(for: tv) {
                supersedePlayback(on: tv)
            } else {
                cancelUnsentRokuPlaybackIfSuperseded()
            }
        }
        onPlaybackStateChanged?()
        return true
    }

    private func checkJellyfinPlaybackObservation(listedAt: ContinuousClock.Instant) {
        guard let pending = pendingJellyfinPlayback, let observation = pending.observation else { return }
        if observation.lostUnlocatedReceiver(in: sessions, listedAt: listedAt) {
            // A later row can reuse the session ID without proving where this Play was sent.
            pendingJellyfinPlayback?.observation = nil
            return
        }
        let tv = pending.tv
        guard let player = destination(for: tv).boundReceiver(in: locatedSessions(for: tv),
                                                              matching: observation.matchesRequestedPlayback) else {
            pendingJellyfinPlayback?.observedPlayback = false
            return
        }
        pendingJellyfinPlayback?.observedPlayback = pending.observedPlayback
            || observation.observedPlayback(on: player, listedAt: listedAt)
        activateObservedJellyfinPlayback()
    }

    private func activateObservedJellyfinPlayback() {
        guard let pending = pendingJellyfinPlayback, let observation = pending.observation,
              pending.delivery != .waiting, pending.observedPlayback else { return }
        let tv = pending.tv
        guard destination(for: tv).boundReceiver(in: locatedSessions(for: tv),
                                                 matching: observation.matchesRequestedPlayback) != nil else { return }
        if let tv {
            confirmedJellyfinReceiver = (tv, observation)
        }
        pendingJellyfinPlayback = nil
        if pending.delivery == .uncertain { clearStatus() }
        onPlaybackTargetActivated?()
    }

    private func pollJellyfinPlaybackObservation(isCurrent: @MainActor () -> Bool) async {
        let clock = ContinuousClock()
        // Observe during delivery as well, even when the Watch tab is closed.
        while !Task.isCancelled, isCurrent(), let observation = pendingJellyfinPlayback?.observation,
              clock.now < observation.expiresAt {
            let nextPoll = clock.now + .seconds(1.5)
            do { try await clock.sleep(until: min(nextPoll, observation.expiresAt)) } catch { return }
            guard !Task.isCancelled, isCurrent(), pendingJellyfinPlayback?.observation != nil,
                  clock.now < observation.expiresAt else { return }
            await refreshSessions()
        }
    }

    private func activeConfirmedJellyfinPlayer(in players: [WatchPlayer], destination: JellyfinDestination,
                                               tvID: String?) -> WatchPlayer? {
        guard let confirmed = confirmedJellyfinReceiver, confirmed.tv.id == tvID else { return nil }
        return destination.boundReceiver(in: players) {
            $0.nowPlaying != nil && confirmed.receiver.matchesReceiver($0)
        }
    }

    func destination(for tv: TVDevice?) -> JellyfinDestination {
        destination(host: tv?.host, tvID: tv?.id, preferObservedLocation: tv?.brand == .roku && provider == .jellyfin)
    }

    private func destination(host: String?, tvID: String?, preferObservedLocation: Bool) -> JellyfinDestination {
        let choice = server.flatMap { selectedTargets[$0.id, $0.userID, tvID] }
        let canResolveLocation = preferObservedLocation && (choice?.onSelectedTV != false || choice?.sessionID != nil)
        let observed = canResolveLocation
            ? playerIsOnTV(choice?.clientID, host: host, tvID: tvID, sessionID: choice?.sessionID) : nil
        let selectedOnTV = observed ?? choice?.onSelectedTV
        return JellyfinDestination(tvHost: host, selectedClient: choice?.clientID,
                                   selectedOnTV: selectedOnTV,
                                   requiresUnambiguousLocalSession: preferObservedLocation,
                                   selectedSessionID: choice?.sessionID, selectedReceiver: choice?.receiver,
                                   requiresVerifiedSelection: provider == .jellyfin)
    }

    func target(for tv: TVDevice?) -> WatchPlayer? {
        let destination = destination(for: tv)
        let carriedClient = tv.flatMap { rokuMoves[$0.id]?.localClient }
        if provider == .jellyfin, let tv,
           let confirmed = activeConfirmedJellyfinPlayer(in: locatedSessions(for: tv), destination: destination, tvID: tv.id) {
            return confirmed
        }
        if tv?.brand == .roku && provider == .jellyfin
            || destination.selectedClient == nil || destination.selectedClient == carriedClient {
            return destination.session(in: locatedSessions(for: tv))
        }
        return destination.session(in: selectableSessions(forTVID: tv?.id))
    }

    func needsManualRokuPlayback(for tv: TVDevice?) -> Bool {
        guard provider == .jellyfin, let tv, tv.brand == .roku else { return false }
        return needsManualRokuPlayback(host: tv.host, tvID: tv.id)
    }

    private func needsManualRokuPlayback(host: String, tvID: String) -> Bool {
        guard hasSessionListing else { return false }
        let destination = destination(host: host, tvID: tvID, preferObservedLocation: true)
        if let move = rokuMoves[tvID], move.awaitingListing {
            guard let previous = move.manualDestination else { return false }
            return previous.selectedClient == destination.selectedClient
                && previous.selectedSessionID == destination.selectedSessionID
        }
        return destination.needsManualRokuPlayback(on: .roku, session: rokuJellyfinPlayTarget(destination, tvID: tvID))
    }

    func playbackTargetName(for tv: TVDevice?) -> String? {
        if let name = target(for: tv)?.displayName { return name }
        if provider == .jellyfin, hasSessionListing, let server,
           let choice = selectedTargets[server.id, server.userID, tv?.id] {
            if destination(for: tv).needsPlayerSelection { return String(localized: "Choose another player") }
            if let name = choice.displayName { return String(localized: "\(name) unavailable") }
            return String(localized: "The selected Jellyfin player is unavailable.")
        }
        return destination(for: tv).targetsSelectedTV ? tv?.name : nil
    }

    private func playerIsOnTV(_ clientID: String?, host: String?, tvID: String?, sessionID: String? = nil) -> Bool? {
        guard let clientID, let host else { return nil }
        let move = tvID.flatMap { rokuMoves[$0] }
        if let sessionID, move?.previousOccupants.contains(sessionID) == true { return nil }
        let matchesCarriedSession = sessionID == nil || move?.localSessionID == nil || move?.localSessionID == sessionID
        let carriedLocation: Bool? = move?.localClient == clientID && matchesCarriedSession ? true : nil
        if provider == .jellyfin, sessionID == nil, carriedLocation == true { return true }
        guard let addresses = playerAddresses[clientID] else { return carriedLocation }
        let current = addresses.filter { id, address in
            if let sessionID, sessionID != id { return false }
            if let tvID, vacatedRokuAddresses[tvID]?.sessionIDs.contains(id) == true,
               WatchPlayer.address(address.endpoint, matches: host) { return false }
            guard let move else { return true }
            if move.previousOccupants.contains(id) { return false }
            if move.isPreviousAddress(address.endpoint) {
                return move.isDifferentSelection(id, selectedSessionID: sessionID)
                    && address.continuouslyListed && address.listedAt >= move.at
            }
            // An alternate at an unrelated address is unaffected by this Roku's move.
            return !WatchPlayer.address(address.endpoint, matches: host)
                || (address.continuouslyListed && address.listedAt >= move.at)
        }
        guard !current.isEmpty else { return carriedLocation }
        let locations = Set(current.values.map { WatchPlayer.address($0.endpoint, matches: host) })
        return locations.count == 1 ? locations.first : nil
    }

    private func recordPlayerAddresses(_ fresh: [WatchPlayer], server: Server, at started: ContinuousClock.Instant) {
        let byClient = Dictionary(grouping: fresh, by: \.destinationID)
        let listedClients = Set(byClient.keys)
        let listedSessions = Set(fresh.map(\.id))
        for (tvID, var vacated) in vacatedRokuAddresses {
            let host = String(tvID.dropFirst(TVBrand.roku.rawValue.count + 1))
            if started < vacated.at {
                vacated.sessionIDs.formUnion(fresh.filter { $0.isAt(host) }.map(\.id))
            } else {
                vacated.sessionIDs.formIntersection(listedSessions)
                for player in fresh where player.remoteEndPoint?.isEmpty == false && !player.isAt(host) {
                    vacated.sessionIDs.remove(player.id)
                }
                // The same Roku reclaimed this address. Require a post-move listing with
                // the known receiver's own address before removing its old exclusion.
                if let move = rokuMoves[tvID], started >= move.at, let returning = move.returningSessionID,
                   fresh.contains(where: { $0.id == returning && $0.isAt(host) }) {
                    vacated.sessionIDs.remove(returning)
                }
            }
            vacatedRokuAddresses[tvID] = vacated.sessionIDs.isEmpty ? nil : vacated
        }
        let choices = selectedTargets.accountChoices(server: server.id, user: server.userID)
        let tracked = listedClients.union(choices.values.map(\.clientID))
        let chosenSessions = Set(choices.values.compactMap(\.sessionID))
        playerAddresses = playerAddresses.filter { tracked.contains($0.key) }
        for (client, var addresses) in playerAddresses {
            for id in addresses.keys where !listedSessions.contains(id) { addresses[id]?.continuouslyListed = false }
            playerAddresses[client] = addresses
        }
        for (client, players) in byClient {
            let previous = playerAddresses[client] ?? [:]
            var observed = previous.filter { chosenSessions.contains($0.key) }
            for player in players {
                if let endpoint = player.remoteEndPoint, !endpoint.isEmpty {
                    let prior = previous[player.id].flatMap { $0.continuouslyListed ? $0 : nil }
                    let previousEndpoint = prior?.endpoint == endpoint ? prior?.previousEndpoint : prior?.endpoint
                    observed[player.id] = PlayerAddress(endpoint: endpoint, listedAt: started,
                                                        previousEndpoint: previousEndpoint)
                } else {
                    observed[player.id] = previous[player.id]
                }
            }
            if !observed.isEmpty { playerAddresses[client] = observed }
        }

        var excludedTVs = Set<String>()
        for (tvID, var move) in rokuMoves {
            let host = String(tvID.dropFirst(TVBrand.roku.rawValue.count + 1))
            if started < move.at {
                // This response reached us late but describes occupants before the move.
                for player in fresh where player.id != move.localSessionID
                    && move.followedSessions[player.id] != player.destinationID && player.isAt(host) {
                    move.previousOccupants.insert(player.id)
                }
                rokuMoves[tvID] = move
                excludedTVs.insert(tvID)
                continue
            }
            // A newly fetched listing may still repeat an unchanged row from before the move.
            move.previousOccupants.formIntersection(listedSessions)
            for player in fresh where player.remoteEndPoint?.isEmpty == false && !player.isAt(host) {
                move.previousOccupants.remove(player.id)
            }
            move.awaitingListing = false
            rokuMoves[tvID] = move
            if let choice = selectedTargets[server.id, server.userID, tvID],
               fresh.contains(where: {
                   $0.destinationID == choice.clientID && (choice.sessionID == nil || $0.id == choice.sessionID)
                       && move.previousOccupants.contains($0.id)
               }) {
                excludedTVs.insert(tvID)
            }
        }
        for (tvID, choice) in choices {
            if let vacated = vacatedRokuAddresses[tvID],
               byClient[choice.clientID]?.contains(where: {
                   (choice.sessionID == nil || $0.id == choice.sessionID) && vacated.sessionIDs.contains($0.id)
               }) == true {
                excludedTVs.insert(tvID)
            }
        }
        selectedTargets.observe(fresh, server: server.id, user: server.userID, excludingTVIDs: excludedTVs)
    }

    private func locatedSessions(for tv: TVDevice?) -> [WatchPlayer] {
        locatedSessions(forTVID: tv?.id)
    }

    private func locatedSessions(forTVID tvID: String?) -> [WatchPlayer] {
        var selectable = selectableSessions(forTVID: tvID)
        let hasExplicitSelection = server.flatMap { selectedTargets[$0.id, $0.userID, tvID] } != nil
        if tvID?.hasPrefix(TVBrand.roku.rawValue + "@") == true, hasExplicitSelection {
            // Automatic playback needs the address from the current listing.
            selectable = selectable.map(sessionWithKnownAddress)
        }
        guard let tvID, let move = rokuMoves[tvID] else { return selectable }
        if move.awaitingListing {
            guard provider == .jellyfin, let server,
                  let client = selectedTargets[server.id, server.userID, tvID]?.clientID else { return [] }
            let host = String(tvID.dropFirst(TVBrand.roku.rawValue.count + 1))
            // Moving the Roku does not invalidate a verified, explicitly selected remote player.
            return selectable.filter { player in
                guard player.destinationID == client, let address = playerAddresses[client]?[player.id],
                      address.continuouslyListed else { return false }
                return playerIsOnTV(client, host: host, tvID: tvID, sessionID: player.id) == false
                    && !move.isPreviousAddress(address.endpoint)
            }
        }
        let exactSelection = server.flatMap { selectedTargets[$0.id, $0.userID, tvID]?.sessionID }
        return selectable.compactMap { player in
            if player.destinationID == move.localClient {
                // Preserve the known binding without sending to an endpoint the Roku has left.
                guard let address = playerAddresses[player.destinationID]?[player.id], address.continuouslyListed,
                      address.listedAt >= move.at else { return nil }
                if move.isPreviousAddress(address.endpoint),
                   !move.isDifferentSelection(player.id, selectedSessionID: exactSelection) {
                    return nil
                }
            }
            var player = player
            if move.previousOccupants.contains(player.id) { player.remoteEndPoint = nil }
            return player
        }
    }

    private func canDispatchPlexPlay(to player: WatchPlayer, on tv: TVDevice?) -> Bool {
        guard let tv, tv.brand == .roku, destination(for: tv).selectedClient == nil else { return true }
        return sessions.contains { $0.id == player.id && $0.isAt(tv.host) }
    }

    private func sessionWithKnownAddress(_ player: WatchPlayer) -> WatchPlayer {
        guard player.remoteEndPoint?.isEmpty != false,
              let address = playerAddresses[player.destinationID]?[player.id],
              address.continuouslyListed else { return player }
        var resolved = player
        resolved.remoteEndPoint = address.endpoint
        return resolved
    }

    func availablePlayers(for tv: TVDevice?) -> [WatchPlayer] {
        let players = selectableSessions(forTVID: tv?.id)
        guard provider == .jellyfin, tv?.brand == .roku else { return players }
        return players.filter { !isRejectedRokuJellyfinSession(sessionWithKnownAddress($0)) }
    }

    private func selectableSessions(forTVID tvID: String?) -> [WatchPlayer] {
        guard tvID?.hasPrefix(TVBrand.roku.rawValue + "@") == true else { return sessions }
        return sessions.filter { !isDepartedRokuSession($0, forTVID: tvID) }
    }

    func rokuJellyfinPlayCandidates(for tvID: String) -> [WatchPlayer] {
        locatedSessions(forTVID: tvID).filter { !isRejectedRokuJellyfinSession($0) }
    }

    private func isRejectedRokuJellyfinSession(_ player: WatchPlayer) -> Bool {
        rejectedRokuJellyfinSessions.keys.contains { $0.matches(player) }
    }

    private func rokuJellyfinPlayTarget(_ destination: JellyfinDestination, tvID: String) -> WatchPlayer? {
        let candidates = rokuJellyfinPlayCandidates(for: tvID)
        if let confirmed = activeConfirmedJellyfinPlayer(in: candidates, destination: destination, tvID: tvID) {
            return confirmed
        }
        return destination.session(in: candidates)
    }

    private func jellyfinPlayTarget(for tv: TVDevice?) -> WatchPlayer? {
        guard let tv, tv.brand == .roku else { return target(for: tv) }
        return rokuJellyfinPlayTarget(destination(for: tv), tvID: tv.id)
    }

    private func isDepartedRokuSession(_ player: WatchPlayer, forTVID tvID: String?) -> Bool {
        guard provider == .jellyfin, let tvID else { return false }
        if vacatedRokuAddresses[tvID]?.sessionIDs.contains(player.id) == true { return true }
        guard let move = rokuMoves[tvID] else { return false }
        let wasOnRoku = player.id == move.localSessionID || move.previousHosts.contains { host in
            let previousID = TVBrand.roku.rawValue + "@" + host
            return vacatedRokuAddresses[previousID]?.sessionIDs.contains(player.id) == true
        }
        guard wasOnRoku else { return false }
        // An old listing or an omitted address cannot establish where this receiver is now.
        guard let address = playerAddresses[player.destinationID]?[player.id],
              address.continuouslyListed, address.listedAt >= move.at else { return true }
        return move.isPreviousAddress(address.endpoint)
    }

    struct PlaybackPresentation: Sendable {
        let player: WatchPlayer
        let plex: PlexPlayback.Controls?

        var item: WatchItem? {
            if let plex { return plex.verifiedItem(in: player.nowPlaying) }
            return player.nowPlaying
        }

        var isPaused: Bool { plex?.snapshot.isPaused ?? (player.playState?.isPaused == true) }

        var positionTicks: Int64? {
            if let plex { return item == nil ? nil : plex.positionTicks }
            return player.playState?.positionTicks
        }
    }

    func playbackPresentation(for tv: TVDevice?) -> PlaybackPresentation? {
        guard let player = target(for: tv) else { return nil }
        if provider != .plex {
            return player.nowPlaying == nil ? nil : PlaybackPresentation(player: player, plex: nil)
        }
        guard let controls = plexPlayback.controls(on: player.id) else { return nil }
        return PlaybackPresentation(player: player, plex: controls)
    }

    func hasActivePlayback(for tv: TVDevice?) -> Bool {
        guard let player = target(for: tv) else { return false }
        let listedAsPlaying = player.nowPlaying != nil
        guard provider == .plex else { return listedAsPlaying }
        return plexPlayback.confirmedActivity(on: player.id, listedAsPlaying: listedAsPlaying) ?? listedAsPlaying
    }

    func plexPlayerToRecheck(for tv: TVDevice?) -> String? {
        // A listed title can outlast a stop. Keep polling so TV-side playback can resume.
        guard provider == .plex, let player = target(for: tv), player.nowPlaying != nil,
              plexPlayback.confirmedActivity(on: player.id, listedAsPlaying: true) == false else { return nil }
        return player.id
    }

    var playbackControlsEnabled: Bool { watchSessionsCurrent && plexTransport == nil }

    func isUpdatingPlayback(for tv: TVDevice?) -> Bool {
        guard provider == .plex, let player = target(for: tv) else { return false }
        let expectedActivity = plexPlayback.confirmedActivity(on: player.id, listedAsPlaying: player.nowPlaying != nil)
            ?? (player.nowPlaying != nil || playStatus != .idle)
        return expectedActivity && plexPlayback.isUpdating(on: player.id)
    }

    func refreshPlexPlayback(on player: String, isSelected: @MainActor () -> Bool) async {
        guard let api = api as? any WatchQueuePlaybackAPI else { return }
        let revision = credentialRevision
        let selection = plexSelectionRevision
        let started = ContinuousClock.now
        let read = (try? await api.videoPlayback(on: player)) ?? .unavailable
        guard !Task.isCancelled, isSelected(), credentialRevision == revision,
              plexSelectionRevision == selection else { return }
        observePlexPlayback(read, on: player, started: started)
    }

    private func observePlexPlayback(_ read: PlexPlaybackRead, on player: String, started: ContinuousClock.Instant) {
        plexPlayback.observe(read, on: player, started: started)
        onPlaybackStateChanged?()
    }

    func invalidatePlexPlayback() {
        plexSelectionRevision += 1
        plexPlayback.forgetObservation(at: .now)
        cancelPlexTransport()
    }

    func choose(_ session: WatchPlayer?, for tv: TVDevice?) {
        guard let server else { return }
        if let session, isDepartedRokuSession(session, forTVID: tv?.id) { return }
        let previous = selectedTargets[server.id, server.userID, tv?.id]
        let choice = session.map { session in
            let onSelectedTV: Bool?
            if let tv, tv.brand == .roku {
                let exactSession = provider == .jellyfin ? session.id : nil
                let sameChoice = previous?.clientID == session.destinationID && previous?.sessionID == exactSession
                onSelectedTV = playerIsOnTV(session.destinationID, host: tv.host, tvID: tv.id, sessionID: exactSession)
                    ?? (sameChoice ? previous?.onSelectedTV : nil)
            } else {
                onSelectedTV = tv.map { session.isAt($0.host) } ?? false
            }
            return JellyfinTargetPreferences.Choice(clientID: session.destinationID, onSelectedTV: onSelectedTV,
                                                    sessionID: provider == .jellyfin ? session.id : nil,
                                                    displayName: provider == .jellyfin ? session.displayName : nil,
                                                    receiver: provider == .jellyfin ? session.jellyfinReceiver : nil)
        }
        if confirmedJellyfinReceiver?.tv.id == tv?.id, choice == nil || previous != choice {
            confirmedJellyfinReceiver = nil
        }
        guard previous != choice else { return }
        cancelPlayback()
        if provider == .plex { invalidatePlexPlayback() }
        selectedTargets[server.id, server.userID, tv?.id] = choice
    }

    func reconcileTVs(_ changes: TVDeviceChanges) {
        guard !changes.removed.isEmpty || !changes.moves.isEmpty else { return }
        defer { selectedTargets.reconcileTVs(changes) }
        if let tvID = confirmedJellyfinReceiver?.tv.id,
           changes.removed.contains(tvID) || changes.moves[tvID] != nil {
            confirmedJellyfinReceiver = nil
        }
        // Plex addresses its receiver by machine ID. A fresh listing can identify it at the new address.
        guard provider == .jellyfin else { return }
        let rokuPrefix = TVBrand.roku.rawValue + "@"
        var moves = rokuMoves
        for id in changes.removed.union(changes.moves.keys) {
            moves.removeValue(forKey: id)
        }
        let movedAt = ContinuousClock.now
        for (old, new) in changes.moves where new.hasPrefix(rokuPrefix) {
            let oldHost = String(old.dropFirst(rokuPrefix.count))
            let newHost = String(new.dropFirst(rokuPrefix.count))
            let previous = destination(host: oldHost, tvID: old, preferObservedLocation: true)
            let savedChoice = server.flatMap { selectedTargets[$0.id, $0.userID, old] }
            let manual = needsManualRokuPlayback(host: oldHost, tvID: old) ? previous : nil
            let localClient = previous.targetsSelectedTV ? previous.selectedClient : nil
            let priorMove = rokuMoves[old]
            let returnsToPreviousAddress = priorMove?.isPreviousAddress(newHost) == true
            let localSessionID = previous.targetsSelectedTV
                ? previous.session(in: locatedSessions(forTVID: old))?.id ?? previous.selectedSessionID
                    ?? (returnsToPreviousAddress ? priorMove?.localSessionID : nil)
                : nil
            let returningSessionID = returnsToPreviousAddress ? localSessionID : nil
            var oldOccupants = Set<String>()
            var followedSessions: [String: String] = [:]
            var vacatedSessions = Set<String>()
            for (client, addresses) in playerAddresses {
                for (id, address) in addresses where address.continuouslyListed {
                    if WatchPlayer.address(address.endpoint, matches: oldHost) {
                        vacatedSessions.insert(id)
                    }
                    guard id != localSessionID, WatchPlayer.address(address.endpoint, matches: newHost) else { continue }
                    // The new listing can make a saved local choice look external until the Roku move is verified.
                    let followsSavedChoice = savedChoice?.onSelectedTV == true && savedChoice?.clientID == client
                        && (savedChoice?.sessionID == nil || savedChoice?.sessionID == id)
                    if savedChoice == nil || followsSavedChoice,
                       let previousEndpoint = address.previousEndpoint,
                       WatchPlayer.address(previousEndpoint, matches: oldHost) {
                        followedSessions[id] = client
                    } else {
                        oldOccupants.insert(id)
                    }
                }
            }
            vacatedSessions.formUnion(vacatedRokuAddresses[old]?.sessionIDs ?? [])
            vacatedRokuAddresses[old] = VacatedRokuAddress(at: movedAt, sessionIDs: vacatedSessions)
            var previousHosts = priorMove?.previousHosts ?? []
            previousHosts.insert(oldHost)
            previousHosts.remove(newHost)
            moves[new] = RokuMove(at: movedAt, manualDestination: manual, localClient: localClient,
                                  localSessionID: localSessionID, returningSessionID: returningSessionID,
                                  previousHosts: previousHosts, followedSessions: followedSessions,
                                  previousOccupants: oldOccupants)
        }
        rokuMoves = moves
    }

    func cancelPlayback() {
        cancelPlayAttempt()
        cancelPlexTransport()
    }

    private func cancelPlayAttempt() {
        launchID = nil
        rokuPlayback = nil
        pendingJellyfinPlayback = nil
        attempt?.cancel()
        attempt = nil
        plexPlayback.endPlay()
        clearStatus()
    }

    private func cancelPlexTransport() {
        plexTransport?.task.cancel()
        plexTransport = nil
    }

    private var localRokuJellyfinDestination: JellyfinDestination? {
        guard provider == .jellyfin, let rokuPlayback else { return nil }
        let destination = destination(for: rokuPlayback.tv)
        return destination.targetsSelectedTV ? destination : nil
    }

    func supersedePlayback(on tv: TVDevice) {
        rokuPlayback?.supersede(on: tv, destination: destination(for: tv), sessions: locatedSessions(for: tv))
        cancelUnsentRokuPlaybackIfSuperseded()
        if let destination = plexTransport?.destination {
            plexTransport?.roku?.supersede(on: tv, destination: destination, sessions: locatedSessions(for: tv))
            if plexTransport?.roku?.shouldCancelUnsent == true { cancelPlexTransport() }
        }
    }

    @discardableResult
    private func cancelUnsentRokuPlaybackIfSuperseded() -> Bool {
        guard rokuPlayback?.shouldCancelUnsent == true else { return false }
        cancelPlayAttempt()
        return true
    }

    private func prepareUnsentPlayback(on tv: TVDevice?) -> Bool {
        guard !needsManualRokuPlayback(for: tv) else { return false }
        if let tv, tv.brand == .roku {
            rokuPlayback = makeRokuPlayback(for: tv, destination: destination(for: tv))
        }
        return true
    }

    private func makeRokuPlayback(for tv: TVDevice, destination: JellyfinDestination) -> RokuPlayback {
        var playback = RokuPlayback(tv: tv, provider: provider)
        playback.observe(destination: destination, sessions: locatedSessions(for: tv))
        return playback
    }

    /// Plays an item on the TV, opening the provider's app first if it isn't running.
    func play(_ item: WatchItem, resume: Bool, on tv: TVDevice?, launch: @escaping Launch) {
        onPlaybackRequest?()
        perform(item, resume: resume, on: tv, launch: launch)
    }

    /// Plays the next unwatched episode of a series, resuming it if it was started.
    func playNext(in series: WatchItem, on tv: TVDevice?, launch: @escaping Launch) {
        guard let api, let user = server?.userID else { return }
        onPlaybackRequest?()
        cancelPlayback()
        guard prepareUnsentPlayback(on: tv) else { return }
        attempt = Task {
            let next: WatchItem?
            do {
                next = try await api.nextUp(user: user, series: series.id)
            } catch {
                guard !Task.isCancelled else { return }
                if provider == .plex {
                    rokuPlayback = nil
                    playStatus = .failed(error.localizedDescription)
                    return
                }
                next = nil
            }
            guard !Task.isCancelled else { return }
            guard let next else {
                if provider == .plex {
                    rokuPlayback = nil
                    playStatus = .failed(String(localized: "No next episode is available."))
                    return
                }
                // Everything watched (or never started): start from the first episode.
                perform(series, on: tv, launch: launch, continuingNextEpisode: true)
                return
            }
            perform(next, resume: true, on: tv, launch: launch, continuingNextEpisode: true)
        }
    }

    func shuffle(_ series: WatchItem, on tv: TVDevice?, launch: @escaping Launch) {
        onPlaybackRequest?()
        perform(series, on: tv, launch: launch, shuffled: true)
    }

    private func perform(_ item: WatchItem, resume: Bool = false, on tv: TVDevice?, launch: @escaping Launch,
                         shuffled: Bool = false, continuingNextEpisode: Bool = false) {
        guard let api else { return }
        if !continuingNextEpisode {
            cancelPlayback()
            guard prepareUnsentPlayback(on: tv) else { return }
        }
        let id = UUID()
        launchID = id
        let isCurrent: @MainActor @Sendable () -> Bool = { [weak self] in self?.launchID == id }
        attempt = Task {
            defer {
                if isCurrent() {
                    launchID = nil
                    rokuPlayback = nil
                    plexPlayback.endPlay()
                }
            }
            let command: WatchPlayCommand = shuffled ? .shuffle : .now
            let startTicks = resume ? item.resumeTicks : nil
            if provider == .jellyfin, let api = api as? any WatchSessionPlaybackAPI {
                await sendJellyfinPlay(item, command: command, startTicks: startTicks, on: tv,
                                      launch: launch, api: api, isCurrent: isCurrent)
            } else if let api = api as? any WatchQueuePlaybackAPI {
                await startPlexPlayback(item, command: command, startTicks: startTicks, on: tv,
                                        launch: launch, api: api, isCurrent: isCurrent)
            }
        }
    }

    private func sendJellyfinPlay(_ item: WatchItem, command: WatchPlayCommand, startTicks: Int64?,
                                 on tv: TVDevice?, launch: Launch, api: any WatchSessionPlaybackAPI,
                                 isCurrent: @escaping @MainActor @Sendable () -> Bool) async {
        let clock = ContinuousClock()
        let launchDeadline = clock.now + .seconds(45)
        var playDeadline = launchDeadline
        var refreshed = await refreshSessions()
        guard !Task.isCancelled, isCurrent() else { return }
        if !refreshed, clock.now < launchDeadline {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard !Task.isCancelled, isCurrent() else { return }
            if clock.now < launchDeadline {
                refreshed = await refreshSessions()
                guard !Task.isCancelled, isCurrent() else { return }
            }
        }
        let destination = destination(for: tv)
        let tvName = destination.targetsSelectedTV ? tv?.name : nil
        var receiver = refreshed && clock.now < launchDeadline ? jellyfinPlayTarget(for: tv) : nil
        playbackFeedbackTarget = receiver?.displayName ?? tvName
        if refreshed, clock.now < launchDeadline {
            // A receiver may become active while the native launch waits for the TV connection.
            let playersBeforeOpening = locatedSessions(for: tv)
            var launchDispatchedAt: ContinuousClock.Instant?
            var launchPending = true
            switch destination.prepare(for: receiver, on: tv, openApp: { tv in
                guard let app = Self.launchApp(for: tv.brand) else { return nil }
                return launch(TVAppLaunch(app: app, isCurrent: {
                    isCurrent() && launchPending && clock.now < launchDeadline
                }, onDispatch: {
                    let dispatchedAt = clock.now
                    launchPending = false
                    launchDispatchedAt = dispatchedAt
                    // A launch sent near the cutoff still needs time to settle and list the idle receiver.
                    playDeadline = max(launchDeadline, dispatchedAt + .seconds(12))
                }, onUnsentFailure: {
                    launchPending = false
                }))
            }) {
            case .ready, .needsSession:
                break
            case .openingApp:
                playStatus = .openingApp
                let receiverBeforeOpening = receiver
                receiver = nil
                while clock.now < playDeadline {
                    guard !Task.isCancelled, isCurrent() else { return }
                    if let launchDispatchedAt {
                        let readyAt = launchDispatchedAt + .seconds(4)
                        if clock.now < readyAt {
                            do { try await clock.sleep(until: min(readyAt, playDeadline)) } catch { return }
                            continue
                        }
                    }
                    let dispatchAtListing = launchDispatchedAt
                    refreshed = await refreshSessions()
                    guard !Task.isCancelled, isCurrent() else { return }
                    guard clock.now < playDeadline else { break }
                    // If launch happened during the lookup, settle and fetch a post-launch listing.
                    guard dispatchAtListing == launchDispatchedAt else { continue }
                    let now = clock.now
                    let nextPoll = now + .seconds(1.5)
                    let nextLookupTimeout = nextPoll + .seconds(JellyfinAPI.requestTimeout)
                    if refreshed, let tv {
                        let currentDestination = self.destination(for: tv)
                        let players = locatedSessions(for: tv)
                        let idleFallbackAt = dispatchAtListing.map { $0 + .seconds(8) }
                        receiver = currentDestination.receiverWhileOpening(
                            in: players, previousPlayers: playersBeforeOpening,
                            launchDispatched: dispatchAtListing != nil,
                            allowIdleFallback: idleFallbackAt.map { now >= $0 } ?? false
                        )
                        // Keep the current eligible listing if another lookup could outlast the launch deadline.
                        if receiver == nil, dispatchAtListing == nil, !launchPending || nextLookupTimeout >= launchDeadline {
                            receiver = currentDestination.receiverAfterUnsentLaunch(in: players, original: receiverBeforeOpening)
                        }
                        if receiver == nil, let idleFallbackAt, now < idleFallbackAt, nextLookupTimeout >= playDeadline,
                           let idle = currentDestination.receiverWhileOpening(
                               in: players, previousPlayers: playersBeforeOpening,
                               launchDispatched: true, allowIdleFallback: true
                           ) {
                            // Keep this post-launch listing through the settle period if another lookup could time out.
                            do { try await clock.sleep(until: idleFallbackAt) } catch { return }
                            guard !Task.isCancelled, isCurrent() else { return }
                            guard clock.now < playDeadline else { break }
                            let policy = currentDestination.playbackAddressPolicy(for: idle, on: tv.brand)
                            receiver = self.destination(for: tv).receiverForDispatch(
                                in: locatedSessions(for: tv), originally: idle, addressPolicy: policy
                            )
                        }
                        if receiver != nil {
                            launchPending = false
                            break
                        }
                    }
                    do { try await clock.sleep(until: min(nextPoll, playDeadline)) } catch { return }
                }
            case .couldNotOpen(let name, let needsPairing):
                playStatus = .failed(needsPairing
                    ? String(localized: "\(name) isn't paired with this device. Pair it from the remote, or open Jellyfin on the TV yourself.")
                    : String(localized: "Couldn't open Jellyfin on \(name). Connect to the TV or open Jellyfin directly."))
                return
            }
        }
        guard let receiver else {
            playStatus = .failed(destination.unavailablePlayerMessage(on: tv?.brand, refreshed: refreshed,
                                                                      hasOtherPlayers: !sessions.isEmpty))
            return
        }

        let dispatchDeadline = playDeadline
        let addressPolicy = self.destination(for: tv).playbackAddressPolicy(for: receiver, on: tv?.brand)
        var dispatchedSessionID = receiver.id
        var observationPoll: Task<Void, Never>?
        defer {
            observationPoll?.cancel()
            if isCurrent() { pendingJellyfinPlayback = nil }
        }
        let resolveSession: JellyfinPlaySession = { [weak self] in
            guard let self, isCurrent(), clock.now < dispatchDeadline else { return nil }
            let candidates = if let tv, tv.brand == .roku {
                self.rokuJellyfinPlayCandidates(for: tv.id)
            } else {
                self.locatedSessions(for: tv)
            }
            let currentDestination = self.destination(for: tv)
            guard let current = currentDestination.receiverForDispatch(in: candidates, originally: receiver,
                                                                       addressPolicy: addressPolicy) else { return nil }
            self.rokuPlayback?.bind(to: current)
            guard self.rokuPlayback?.canDispatch != false else { return nil }
            dispatchedSessionID = current.id
            let savedLocal = destination.selectedOnTV == true && destination.selectedSessionID == current.id
            self.rokuPlayback?.markDispatched(to: current, savedLocalSelection: savedLocal)
            let observation = JellyfinPlaybackObservation(
                receiver: current, requested: item, startTicks: startTicks, dispatchedAt: .now,
                addressPolicy: addressPolicy
            )
            self.pendingJellyfinPlayback = PendingJellyfinPlayback(observation: observation, tv: tv)
            observationPoll = Task { await self.pollJellyfinPlaybackObservation(isCurrent: isCurrent) }
            return current.id
        }
        let receiverName = receiver.displayName ?? tvName
        playbackFeedbackTarget = receiverName
        playStatus = .starting(item.name, shuffled: command == .shuffle)
        do {
            _ = try await api.play([item.id], command: command, startTicks: startTicks, resolveSession: resolveSession)
        } catch {
            guard !Task.isCancelled, isCurrent() else { return }
            switch error {
            case is CancellationError:
                playStatus = .failed(destination.unavailablePlayerMessage(on: tv?.brand, refreshed: true,
                                                                          hasOtherPlayers: !sessions.isEmpty))
            case JellyfinAPI.Failure.status(404):
                if let local = rokuPlayback?.dispatchedLocalBinding {
                    let latest = sessions.map(sessionWithKnownAddress).first(where: local.matches) ?? receiver
                    rejectedRokuJellyfinSessions[local] = RokuJellyfinRejection(
                        at: .now, itemID: latest.nowPlaying?.id, positionTicks: latest.playState?.positionTicks,
                        isPaused: latest.playState?.isPaused)
                }
                playStatus = .failed(destination.unavailablePlayerMessage(on: tv?.brand, refreshed: true,
                                                                          hasOtherPlayers: sessions.contains { $0.id != dispatchedSessionID }))
            case JellyfinAPI.Failure.status(let code) where (400..<500).contains(code) && code != 408:
                playStatus = .failed(error.localizedDescription)
            default:
                playStatus = .failed(String(localized: "Couldn't confirm delivery. Check the selected player before trying again."))
                pendingJellyfinPlayback?.delivery = .uncertain
                activateObservedJellyfinPlayback()
                await observationPoll?.value
            }
            return
        }
        guard !Task.isCancelled, isCurrent() else { return }
        rokuPlayback = nil
        playStatus = .requestSent
        pendingJellyfinPlayback?.delivery = .accepted
        activateObservedJellyfinPlayback()
        async let home: Void = refreshHome()
        do { try await Task.sleep(for: .seconds(3)) } catch { return }
        guard !Task.isCancelled, isCurrent() else { return }
        if playStatus == .requestSent { clearStatus() }
        await observationPoll?.value
        guard !Task.isCancelled, isCurrent() else { return }
        if pendingJellyfinPlayback != nil {
            playbackFeedbackTarget = receiverName
            playStatus = .failed(String(localized: "Couldn't confirm playback. Check your selected Jellyfin player before trying again."))
        }
        await home
    }

    private func startPlexPlayback(_ item: WatchItem, command: WatchPlayCommand, startTicks: Int64?,
                                   on tv: TVDevice?, launch: @escaping Launch, api: any WatchQueuePlaybackAPI,
                                   isCurrent: @escaping @MainActor @Sendable () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(45)
        var refreshed = await refreshSessions()
        guard !Task.isCancelled, isCurrent() else { return }
        let destination = destination(for: tv)
        let tvName = destination.targetsSelectedTV ? tv?.name : nil
        guard refreshed, clock.now < deadline else {
            playbackFeedbackTarget = tvName
            playStatus = .failed(destination.unavailablePlayerMessage(on: tv?.brand, refreshed: refreshed,
                                                                      hasOtherPlayers: false, provider: .plex))
            return
        }

        let session = destination.session(in: locatedSessions(for: tv))
        playbackFeedbackTarget = session?.displayName ?? tvName
        var queuedLaunchID: UUID?
        var launchDispatchedAt: ContinuousClock.Instant?
        let openApp: @MainActor (TVDevice) -> Bool? = { tv in
            guard isCurrent(), self.rokuPlayback?.canOpenNativeApp != false, clock.now < deadline,
                  let app = CatalogApp.all.first(where: { $0.id == "plex" })?.tvApp(for: tv.brand) else { return nil }
            let id = UUID()
            queuedLaunchID = id
            let request = TVAppLaunch(app: app, isCurrent: {
                isCurrent() && self.rokuPlayback?.canOpenNativeApp != false && queuedLaunchID == id && clock.now < deadline
            }, onDispatch: {
                queuedLaunchID = nil
                launchDispatchedAt = clock.now
            })
            let accepted = launch(request)
            if !accepted { queuedLaunchID = nil }
            return accepted
        }

        var lastLocalPlayerID = tv.map { session?.isAt($0.host) == true } == true ? session?.id : nil
        if session == nil {
            switch destination.prepare(for: nil, on: tv, provider: .plex, openApp: openApp) {
            case .ready:
                break
            case .openingApp:
                playbackFeedbackTarget = tv?.name
                playStatus = .openingApp
            case .couldNotOpen(let name, _):
                playStatus = .failed(String(localized: "Couldn't open Plex on \(name). Open Plex on the TV or choose another player."))
                return
            case .needsSession:
                playStatus = .failed(destination.unavailablePlayerMessage(on: tv?.brand, refreshed: refreshed,
                                                                          hasOtherPlayers: !sessions.isEmpty, provider: .plex))
                return
            }
        }
        var retry = PlexPlaybackRetry()
        var reopeningPlayer: String?
        while clock.now < deadline, !Task.isCancelled {
            let refreshStartedAt = clock.now
            refreshed = await refreshSessions()
            guard !Task.isCancelled, isCurrent() else { return }
            if clock.now >= deadline { break }
            if let launchDispatchedAt {
                let readyAt = min(launchDispatchedAt + .seconds(4), deadline)
                if refreshStartedAt < readyAt {
                    try? await clock.sleep(until: readyAt)
                    continue
                }
                if let player = reopeningPlayer {
                    retry.allowRetryAfterReopen(for: player)
                    reopeningPlayer = nil
                }
            }
            let candidates = retry.candidates(in: locatedSessions(for: tv), refreshed: refreshed)
            if let player = destination.session(in: candidates), rokuPlayback?.canDispatch != false {
                rokuPlayback?.bind(to: player)
                if cancelUnsentRokuPlaybackIfSuperseded() { return }
                guard rokuPlayback?.canDispatch != false else { break }
                let beginDispatch: WatchPlayDispatch?
                if rokuPlayback == nil {
                    beginDispatch = nil
                } else {
                    beginDispatch = { [weak self] in
                        guard let self, isCurrent(), clock.now < deadline, self.rokuPlayback?.canDispatch == true,
                              self.canDispatchPlexPlay(to: player, on: tv) else { return false }
                        self.rokuPlayback?.didDispatch = true
                        return true
                    }
                }
                queuedLaunchID = nil
                playbackFeedbackTarget = player.displayName ?? tvName
                plexPlayback.beginPlay(on: player.id, at: clock.now)
                playStatus = .starting(item.name, shuffled: command == .shuffle)
                do {
                    let receipt = try await api.play([item.id], on: player.id, command: command, startTicks: startTicks,
                                                     deadline: deadline, beginDispatch: beginDispatch)
                    guard !Task.isCancelled, isCurrent() else { return }
                    if case .plexQueue(let queueID) = receipt {
                        await confirmPlexPlayback(api, queueID: queueID, on: player.id,
                                                  name: item.name, shuffled: command == .shuffle)
                    } else {
                        playStatus = .failed(PlexAPI.Failure.deliveryUnknown.localizedDescription)
                    }
                    return
                } catch is CancellationError {
                    guard !Task.isCancelled, isCurrent() else { return }
                } catch PlexAPI.Failure.playerUnavailable {
                    guard !Task.isCancelled, isCurrent() else { return }
                    plexPlayback.endPlay()
                    retry.reject(player.id)
                    rokuPlayback?.didDispatch = false
                    if cancelUnsentRokuPlaybackIfSuperseded() { return }
                    if let tv, player.isAt(tv.host) {
                        lastLocalPlayerID = player.id
                        if launchDispatchedAt != nil, destination.targetsSelectedTV {
                            retry.allowRetryAfterReopen(for: player.id)
                        }
                    }
                } catch {
                    guard !Task.isCancelled, isCurrent() else { return }
                    playStatus = .failed(error.localizedDescription)
                    return
                }
            } else if refreshed, launchDispatchedAt == nil, queuedLaunchID == nil,
                      let player = lastLocalPlayerID, let tv, destination.targetsSelectedTV {
                let rejected = retry.awaitsDisappearance(of: player)
                let blockingListing = locatedSessions(for: tv).contains { session in
                    let onTV = session.isAt(tv.host)
                    if rejected, session.id == player, onTV { return false }
                    return onTV || session.id == player
                }
                if !blockingListing, openApp(tv) == true {
                    reopeningPlayer = player
                    playbackFeedbackTarget = tv.name
                    playStatus = .openingApp
                }
            }
            try? await clock.sleep(for: .seconds(1.5))
        }
        guard !Task.isCancelled, isCurrent() else { return }
        let candidates = retry.candidates(in: sessions, refreshed: refreshed)
        playStatus = .failed(destination.unavailablePlayerMessage(on: tv?.brand, refreshed: refreshed,
                                                                  hasOtherPlayers: !candidates.isEmpty, provider: .plex))
    }

    private func confirmPlexPlayback(_ api: any WatchQueuePlaybackAPI, queueID: Int, on player: String,
                                     name: String, shuffled: Bool) async {
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline, !Task.isCancelled {
            let read = (try? await api.videoPlayback(on: player)) ?? .unavailable
            guard !Task.isCancelled, ContinuousClock.now < deadline else { break }
            if let snapshot = read.confirmed(queueID: queueID) {
                await didStartPlayback(name, shuffled: shuffled, plex: (player, snapshot))
                return
            }
            if read == .stopped(queueID: queueID) {
                plexPlayback.endPlay()
                observePlexPlayback(read, on: player, started: .now)
                break
            }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        playStatus = .failed(PlexAPI.Failure.deliveryUnknown.localizedDescription)
    }

    private func didStartPlayback(_ name: String, shuffled: Bool,
                                  plex: (player: String, snapshot: PlexPlaybackSnapshot)) async {
        launchID = nil
        rokuPlayback = nil
        plexPlayback.endPlay()
        onPlaybackTargetActivated?()
        observePlexPlayback(.active(plex.snapshot), on: plex.player, started: .now)
        playStatus = .sent(name, shuffled: shuffled)
        await refreshSessions()
        do { try await Task.sleep(for: .seconds(3)) } catch { return }
        if case .sent = playStatus { clearStatus() }
        await refreshHome()
    }

    // MARK: Pins

    /// Shows, movies and libraries pinned to the top of the Watch page, for this server.
    var pins: [WatchItem] { allPins.filter { $0.server == pinScope }.map(\.item.watchItem) }

    private var pinScope: String? {
        guard let server else { return nil }
        return provider == .jellyfin ? server.id : server.id + "/" + server.userID
    }

    func isPinned(_ item: WatchItem) -> Bool {
        allPins.contains { $0.server == pinScope && $0.item.id == item.id }
    }

    func togglePin(_ item: WatchItem) {
        guard let pinScope else { return }
        if isPinned(item) {
            allPins.removeAll { $0.server == pinScope && $0.item.id == item.id }
        } else {
            allPins.append(Pin(server: pinScope, item: Pin.Item(item, keepArtwork: provider == .plex)))
        }
    }

    func movePins(from source: IndexSet, to destination: Int) {
        var mine = allPins.filter { $0.server == pinScope }
        mine.move(fromOffsets: source, toOffset: destination)
        allPins = allPins.filter { $0.server != pinScope } + mine
    }

    func removePins(at offsets: IndexSet) {
        let ids = offsets.map { pins[$0].id }
        allPins.removeAll { $0.server == pinScope && ids.contains($0.item.id) }
    }

    private func migratePlexPreferences(from scopes: [String?], to server: Server) {
        let account = server.id + "/" + server.userID
        var seenAccounts: Set<String> = [account]
        let sources = scopes.compactMap { $0 }.map { server.id + "/" + $0 }
            .filter { seenAccounts.insert($0).inserted }
        guard !sources.isEmpty else { return }

        var pinnedIDs = Set(allPins.filter { $0.server == account }.map(\.item.id))
        let migratedPins = sources.flatMap { source in
            allPins.filter { $0.server == source && pinnedIDs.insert($0.item.id).inserted }
                .map { Pin(server: account, item: $0.item) }
        }
        if allPins.contains(where: { sources.contains($0.server) }) {
            allPins = allPins.filter { !sources.contains($0.server) } + migratedPins
        }
        selectedTargets.migrateAccounts(from: sources, to: account)
    }

    private var allPins: [Pin] {
        didSet {
            #if DEBUG
            guard layoutFixture == nil else { return }
            #endif
            Keys.savePins(allPins, provider: provider)
        }
    }

    func send(_ command: WatchPlaybackControl, to presented: PlaybackPresentation, on tv: TVDevice?,
              seekBy seconds: Int64? = nil,
              isSelected: @escaping @MainActor @Sendable () -> Bool) {
        guard isSelected() else { return }
        if let controls = presented.plex, let api = api as? any WatchQueuePlaybackAPI {
            var roku: RokuPlayback?
            var target: JellyfinDestination?
            if let tv, tv.brand == .roku {
                let destination = JellyfinDestination(tvHost: tv.host, selectedClient: presented.player.destinationID,
                                                      selectedOnTV: self.destination(for: tv).targetsSelectedTV)
                var playback = makeRokuPlayback(for: tv, destination: destination)
                playback.bind(to: presented.player)
                roku = playback
                target = destination
            }
            sendPlex(command, seekBy: seconds, to: controls, api: api, roku: roku, destination: target,
                     isSelected: isSelected)
            return
        }
        guard let api = api as? any WatchSessionPlaybackAPI else { return }
        Task {
            let ticks = seconds.map { seconds in
                let position = presented.positionTicks ?? 0
                let (offset, overflow) = position.addingReportingOverflow(seconds * .ticksPerSecond)
                return overflow ? (seconds > 0 ? Int64.max : 0) : max(0, offset)
            }
            try? await api.send(command, to: presented.player, seekTicks: ticks)
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            await refreshSessions()
        }
    }

    private func sendPlex(_ command: WatchPlaybackControl, seekBy seconds: Int64?, to presented: PlexPlayback.Controls,
                          api: any WatchQueuePlaybackAPI, roku: RokuPlayback?, destination: JellyfinDestination?,
                          isSelected: @escaping @MainActor @Sendable () -> Bool) {
        guard plexTransport == nil else { return }
        let id = UUID()
        let revision = credentialRevision
        let selection = plexSelectionRevision
        let player = presented.playerID
        let isCurrent: @MainActor @Sendable () -> Bool = {
            isSelected() && self.credentialRevision == revision && self.plexSelectionRevision == selection
                && self.plexTransport?.id == id
        }
        let task = Task {
            defer { if plexTransport?.id == id { plexTransport = nil } }
            let started = ContinuousClock.now
            let checked = (try? await api.videoPlayback(on: player)) ?? .unavailable
            guard !Task.isCancelled, isCurrent() else { return }
            observePlexPlayback(checked, on: player, started: started)
            guard let action = plexPlayback.command(command, seekBy: seconds, for: presented, checked: checked) else { return }
            try? await api.send(action, to: player) {
                guard isCurrent(), self.plexPlayback.permits(presented, checked: checked) else { return false }
                if let destination, let tv = self.plexTransport?.roku?.tv {
                    self.plexTransport?.roku?.observe(destination: destination, sessions: self.locatedSessions(for: tv))
                    guard self.plexTransport?.roku?.canDispatch != false else { return false }
                    self.plexTransport?.roku?.didDispatch = true
                }
                return true
            }
            guard isCurrent(), plexTransport?.roku?.shouldCancelUnsent != true else { return }
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            guard isCurrent() else { return }
            async let sessions = refreshSessions()
            await refreshPlexPlayback(on: player, isSelected: isCurrent)
            if plexTransport?.id == id { plexTransport = nil }
            _ = await sessions
        }
        plexTransport = PlexTransport(id: id, task: task, destination: destination, roku: roku)
    }

    func clearStatus() {
        playbackFeedbackTarget = nil
        playStatus = .idle
    }

    /// Picks up settings changed on the user's other devices.
    func settingsChanged(_ keys: [String]) {
        guard !usesDemoLibrary else { return }
        if keys.contains(Keys.enabled) { isEnabled = UserDefaults.standard.bool(forKey: Keys.enabled) }
        if keys.contains(Keys.pinsKey) { allPins = Keys.loadPins() }
        if keys.contains(Keys.server) {
            let previous = server
            server = Keys.loadServer()
            if server != previous {
                Task { await refreshHome() }
            }
        }
    }

    /// How to open the Jellyfin app on each kind of TV, where it has one.
    static func launchApp(for brand: TVBrand) -> TVApp? {
        switch brand {
        case .androidTV: TVApp(name: "Jellyfin", launchID: "market://launch?id=org.jellyfin.androidtv")
        case .roku: TVApp(name: "Jellyfin", launchID: "592369")
        case .lg: TVApp(name: "Jellyfin", launchID: "org.jellyfin.webos")
        case .samsung: nil
        }
    }
}

// MARK: - Storage

@MainActor
private enum Keys {
    static let enabled = CloudSettings.jellyfinEnabled
    static let server = CloudSettings.jellyfinServer
    static let deviceKey = "jellyfin.deviceID"
    static let pinsKey = CloudSettings.jellyfinPins
    static let plexEnabled = "plex.enabled"
    private static let plexServer = "plex.server.v1"
    private static let plexPins = "plex.pins.v1"
    private static let plexPreferenceScopes = "plex.preferenceScopes.v1"
    private static let plexTokenOwners = "plex.tokenOwners.v1"

    static func legacyPlexPreferenceScope(for owner: String, server: String) -> String? {
        let scopes = UserDefaults.standard.dictionary(forKey: plexPreferenceScopes)
        return scopes?[server + "/" + owner] as? String
    }

    // Both the token and owner identifiers are hashes scoped to the authenticated server.
    static func plexTokenOwner(for token: String, server: String) -> String? {
        let owners = UserDefaults.standard.dictionary(forKey: plexTokenOwners)
        return owners?[server + "/" + token] as? String
    }

    static func rememberPlexTokenOwner(_ owner: String, for token: String, server: String, replacing scopes: Set<String> = []) {
        var owners = UserDefaults.standard.dictionary(forKey: plexTokenOwners) ?? [:]
        let prefix = server + "/"
        let key = prefix + token
        let oldScopes = scopes.subtracting([owner])
        var changed = owners[key] as? String != owner
        for (knownToken, value) in owners where knownToken.hasPrefix(prefix) {
            if let knownOwner = value as? String, oldScopes.contains(knownOwner) {
                owners[knownToken] = owner
                changed = true
            }
        }
        guard changed else { return }
        owners[key] = owner
        UserDefaults.standard.set(owners, forKey: plexTokenOwners)
    }

    static func loadPins(_ provider: WatchProvider = .jellyfin) -> [WatchLibraryStore.Pin] {
        UserDefaults.standard.data(forKey: provider == .jellyfin ? pinsKey : plexPins)
            .flatMap { try? JSONDecoder().decode([WatchLibraryStore.Pin].self, from: $0) } ?? []
    }

    static func savePins(_ pins: [WatchLibraryStore.Pin], provider: WatchProvider) {
        let data = CloudSettings.encode(pins)
        if provider == .jellyfin { CloudSettings.set(data, forKey: pinsKey) }
        else { UserDefaults.standard.set(data, forKey: plexPins) }
    }

    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: deviceKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: deviceKey)
        return id
    }

    static func loadServer() -> WatchLibraryStore.Server? {
        loadServer(forKey: server)
    }

    static func saveServer(_ value: WatchLibraryStore.Server?) {
        CloudSettings.set(value.flatMap { CloudSettings.encode($0) }, forKey: server)
    }

    // The old record can prefill the address and preserve account preferences on revalidation.
    static func legacyPlexServer() -> WatchLibraryStore.Server? { loadServer(forKey: plexServer) }
    static func clearLegacyPlexServer() { UserDefaults.standard.removeObject(forKey: plexServer) }

    private static func loadServer(forKey key: String) -> WatchLibraryStore.Server? {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(WatchLibraryStore.Server.self, from: $0) }
    }
}

private struct PlexConnection: Codable {
    let server: WatchLibraryStore.Server
    let token: String
}

/// Provider credentials. Only Jellyfin uses iCloud Keychain.
private enum Keychain {
    private static var plexQuery: [String: Any] {
        ClientIdentity.scoped([kSecClass as String: kSecClassGenericPassword,
                               kSecAttrService as String: "media.jenny.remotelab.plex",
                               kSecAttrAccount as String: "local-server"])
    }

    static func plexConnection() -> PlexConnection? {
        // A legacy raw token is not associated with its separately saved account.
        guard let data = readData(plexQuery) else { return nil }
        return try? JSONDecoder().decode(PlexConnection.self, from: data)
    }

    static func savePlexConnection(_ connection: PlexConnection?) -> Bool {
        let query = plexQuery
        guard let connection else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(connection) else { return false }
        let values = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        var attributes = query
        attributes[kSecValueData as String] = data
        if syncs {
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }
    /// iCloud Keychain needs the data-protection keychain, which unsigned Mac builds can't use.
    private static var syncs: Bool {
        #if os(macOS)
        ClientIdentity.useDataProtectionKeychain
        #else
        true
        #endif
    }

    private static func query(_ server: String, synced: Bool) -> [String: Any] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "com.natebutler.freeremote.jellyfin",
                                kSecAttrAccount as String: server]
        guard synced else { return q }
        var scoped = ClientIdentity.scoped(q)
        scoped[kSecAttrSynchronizable as String] = true
        return scoped
    }

    static func token(for server: String) -> String? {
        if let token = read(query(server, synced: syncs)) { return token }
        // Saved before tokens synced: move it into iCloud Keychain.
        guard syncs, let token = read(query(server, synced: false)) else { return nil }
        setToken(token, for: server)
        return token
    }

    static func setToken(_ token: String?, for server: String) {
        SecItemDelete(query(server, synced: false) as CFDictionary)
        if syncs { SecItemDelete(query(server, synced: true) as CFDictionary) }
        guard let token else { return }
        var q = query(server, synced: syncs)
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    private static func read(_ query: [String: Any]) -> String? {
        readData(query).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func readData(_ query: [String: Any]) -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return data
    }
}
