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
    @ObservationIgnored private var watchSessionPollers = 0
    @ObservationIgnored private var latestSessionRefresh: ContinuousClock.Instant?
    private(set) var playStatus: PlayStatus = .idle
    private(set) var playbackFeedbackTarget: String?
    @ObservationIgnored private var confirmedFeedbackPlayer: String?
    private struct PlexConfirmation {
        let queueID: Int
        let time: ContinuousClock.Instant
        let previousItemID: String?
        let matchesItem: (WatchItem) -> Bool
    }

    private var plexConfirmations: [String: PlexConfirmation] = [:]
    private var plexPlayback: (player: String, snapshot: PlexPlaybackSnapshot?)?
    private(set) var plexSelectionRevision = 0
    @ObservationIgnored private var latestPlexRead: ContinuousClock.Instant?
    private var attempt: Task<Void, Never>?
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
    @ObservationIgnored var onPlaybackStarted: (() -> Void)?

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
        latestSessionRefresh = nil
        plexConfirmations = [:]
        invalidatePlexPlayback()
        resume = []
        libraries = []
        homeError = nil
        resumeError = nil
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
                plexPlayback = nil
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
        reconcilePlexConfirmation()
        selectedTargets.observe(fresh, server: server.id, user: server.userID)
        return true
    }

    func destination(for tv: TVDevice?) -> JellyfinDestination {
        let choice = server.flatMap { selectedTargets[$0.id, $0.userID, tv?.id] }
        return JellyfinDestination(tvHost: tv?.host, selectedClient: choice?.clientID,
                                   selectedOnTV: choice?.onSelectedTV == true)
    }

    func target(for tv: TVDevice?) -> WatchPlayer? {
        destination(for: tv).session(in: sessions)
    }

    func playbackSession(for tv: TVDevice?) -> WatchPlayer? {
        guard let listed = target(for: tv) else { return nil }
        guard provider == .plex else { return listed }
        guard let plexPlayback, plexPlayback.player == listed.id else { return nil }
        return resolvePlexPlayback(listed, using: plexPlayback.snapshot)
    }

    func refreshPlexPlayback(on player: String, isSelected: @MainActor () -> Bool) async {
        guard let api = api as? any WatchQueuePlaybackAPI else { return }
        let revision = credentialRevision
        let selection = plexSelectionRevision
        let watchedServer = server
        let started = ContinuousClock.now
        let snapshot = try? await api.videoPlayback(on: player)
        guard !Task.isCancelled, isSelected(), server == watchedServer, credentialRevision == revision,
              plexSelectionRevision == selection else { return }
        updatePlexPlayback(on: player, snapshot: snapshot, started: started)
    }

    private func resolvePlexPlayback(_ listed: WatchPlayer, using snapshot: PlexPlaybackSnapshot?) -> WatchPlayer? {
        let confirmation = plexConfirmations[listed.id]
        // Older receivers can omit timeline metadata. A server offset is never used for a Plex seek.
        guard let snapshot else {
            guard confirmation == nil, let state = listed.playState else { return nil }
            return listed.withPlayState(.init(positionTicks: nil, isPaused: state.isPaused))
        }
        if snapshot.itemID == nil, let paused = snapshot.state.isPaused, confirmation == nil {
            return listed.withPlayState(.init(positionTicks: nil, isPaused: paused))
        }
        return snapshot.playbackSession(listed, confirmedQueue: confirmation?.queueID,
                                        matchesRequestedItem: confirmation?.matchesItem ?? { _ in false })
    }

    private func updatePlexPlayback(on player: String, snapshot: PlexPlaybackSnapshot?, started: ContinuousClock.Instant) {
        if let confirmation = plexConfirmations[player], started < confirmation.time { return }
        if let latestPlexRead, started < latestPlexRead { return }
        latestPlexRead = started
        plexPlayback = (player, snapshot)
        reconcilePlexConfirmation()
    }

    private func reconcilePlexConfirmation() {
        guard let (player, snapshot) = plexPlayback, let snapshot,
              let confirmation = plexConfirmations[player], let queueID = snapshot.queueID,
              snapshot.state.isPaused != nil else { return }
        if queueID == confirmation.queueID {
            guard let listed = sessions.first(where: { $0.id == player }) else { return }
            // If a receiver skips the requested episode before it is listed, a post-confirmation
            // listing can still establish that the old episode is gone. The fallback has no seek position.
            let listingAdvanced = snapshot.itemID == nil
                && latestSessionRefresh.map { $0 >= confirmation.time } == true
                && listed.nowPlaying.map { $0.id != confirmation.previousItemID } == true
            guard resolvePlexPlayback(listed, using: snapshot) != nil || listingAdvanced else { return }
        }
        plexConfirmations.removeValue(forKey: player)
        if case .sent = playStatus, player == confirmedFeedbackPlayer { clearStatus() }
    }

    func invalidatePlexPlayback() {
        plexSelectionRevision += 1
        plexPlayback = nil
        latestPlexRead = nil
    }

    func choose(_ session: WatchPlayer?, for tv: TVDevice?) {
        guard let server else { return }
        let choice = session.map { session in
            JellyfinTargetPreferences.Choice(clientID: session.destinationID, onSelectedTV: tv.map { session.isAt($0.host) } ?? false)
        }
        guard selectedTargets[server.id, server.userID, tv?.id] != choice else { return }
        cancelPlayback()
        if provider == .plex { invalidatePlexPlayback() }
        selectedTargets[server.id, server.userID, tv?.id] = choice
    }

    func reconcileTVs(_ changes: TVDeviceChanges) {
        guard !changes.removed.isEmpty || !changes.moves.isEmpty else { return }
        selectedTargets.reconcileTVs(changes)
    }

    func cancelPlayback() {
        launchID = nil
        attempt?.cancel()
        attempt = nil
        clearStatus()
    }

    /// Plays an item on the TV, opening the provider's app first if it isn't running.
    func play(_ item: WatchItem, resume: Bool, on tv: TVDevice?, launch: @escaping Launch) {
        onPlaybackRequest?()
        perform(item.name, on: tv, launch: launch, playing: { $0.id == item.id }) { api, session, deadline in
            try await api.play([item.id], on: session, command: .now, startTicks: resume ? item.resumeTicks : nil,
                               deadline: deadline)
        }
    }

    /// Plays the next unwatched episode of a series, resuming it if it was started.
    func playNext(in series: WatchItem, on tv: TVDevice?, launch: @escaping Launch) {
        guard let api, let user = server?.userID else { return }
        onPlaybackRequest?()
        cancelPlayback()
        attempt = Task {
            let next: WatchItem?
            do {
                next = try await api.nextUp(user: user, series: series.id)
            } catch {
                guard !Task.isCancelled else { return }
                if provider == .plex {
                    playStatus = .failed(error.localizedDescription)
                    return
                }
                next = nil
            }
            guard !Task.isCancelled else { return }
            guard let next else {
                if provider == .plex {
                    playStatus = .failed(String(localized: "No next episode is available."))
                    return
                }
                // Everything watched (or never started): start from the first episode.
                perform(series.name, on: tv, launch: launch, playing: { $0.seriesID == series.id }) { api, session, deadline in
                    try await api.play([series.id], on: session, command: .now, startTicks: nil, deadline: deadline)
                }
                return
            }
            play(next, resume: true, on: tv, launch: launch)
        }
    }

    func shuffle(_ series: WatchItem, on tv: TVDevice?, launch: @escaping Launch) {
        onPlaybackRequest?()
        perform(series.name, on: tv, launch: launch, shuffled: true, playing: { $0.seriesID == series.id }) { api, session, deadline in
            try await api.play([series.id], on: session, command: .shuffle, startTicks: nil, deadline: deadline)
        }
    }

    /// Runs `command` against the chosen player and waits for playback confirmation.
    ///
    /// The app only takes play commands while it's in front, and the server keeps listing it for a
    /// while after it's backgrounded, so a listed session proves nothing. Opening the app while it's
    /// playing drops it back to its home screen, so only open it when nothing is playing.
    private func perform(_ name: String, on tv: TVDevice?, launch: @escaping Launch,
                         shuffled: Bool = false,
                         playing: @escaping (WatchItem) -> Bool,
                         command: @escaping (any WatchLibraryAPI, String, ContinuousClock.Instant?) async throws -> WatchPlayReceipt) {
        guard let api else { return }
        cancelPlayback()
        let id = UUID()
        launchID = id
        let isCurrent: @MainActor () -> Bool = { [weak self] in self?.launchID == id }
        attempt = Task {
            defer { if launchID == id { launchID = nil } }
            let clock = ContinuousClock()
            let plexDeadline = provider == .plex ? clock.now + .seconds(45) : nil
            var refreshed = await refreshSessions()
            guard !Task.isCancelled else { return }
            let destination = destination(for: tv)
            if let plexDeadline, !refreshed || clock.now >= plexDeadline {
                if destination.targetsSelectedTV { playbackFeedbackTarget = tv?.name }
                playStatus = .failed(destination.unavailablePlayerMessage(on: tv?.brand, refreshed: refreshed,
                                                                          hasOtherPlayers: false, provider: .plex))
                return
            }
            let session = destination.session(in: sessions)
            let tvName = destination.targetsSelectedTV ? tv?.name : nil
            playbackFeedbackTarget = session?.displayName ?? tvName
            var queuedPlexLaunchID: UUID?
            var plexLaunchDispatchedAt: ContinuousClock.Instant?
            let openApp: @MainActor (TVDevice) -> Bool? = { tv in
                let app = self.provider == .jellyfin ? Self.launchApp(for: tv.brand)
                    : CatalogApp.all.first { $0.id == "plex" }?.tvApp(for: tv.brand)
                guard isCurrent(), let app else { return nil }
                guard let plexDeadline else { return launch(TVAppLaunch(app: app, isCurrent: isCurrent)) }
                guard clock.now < plexDeadline else { return nil }
                let id = UUID()
                queuedPlexLaunchID = id
                let request = TVAppLaunch(app: app, isCurrent: {
                    isCurrent() && queuedPlexLaunchID == id && clock.now < plexDeadline
                }, onDispatch: {
                    queuedPlexLaunchID = nil
                    plexLaunchDispatchedAt = clock.now
                })
                let accepted = launch(request)
                if !accepted { queuedPlexLaunchID = nil }
                return accepted
            }
            let preparation: JellyfinDestination.Preparation = provider == .plex && session != nil ? .ready
                : destination.prepare(for: session, on: tv, openApp: openApp)
            // The first listing can go stale before a Play is sent.
            let listedPlexPlayerIsOnTV = provider == .plex && tv.map { session?.isAt($0.host) == true } == true
            var lastLocalPlexPlayerID = listedPlexPlayerIsOnTV ? session?.id : nil
            switch preparation {
            case .ready:
                break
            case .openingApp:
                playbackFeedbackTarget = tv?.name
                playStatus = .openingApp
                if provider == .jellyfin {
                    do { try await Task.sleep(for: .seconds(4)) } catch { return }
                }
            case .couldNotOpen(let name, let needsPairing):
                playStatus = .failed(provider == .plex
                    ? String(localized: "Couldn't open Plex on \(name). Open Plex on the TV or choose another player.")
                    : needsPairing
                        ? String(localized: "\(name) isn't paired with this device. Pair it from the remote, or open Jellyfin on the TV yourself.")
                        : String(localized: "Couldn't open Jellyfin on \(name). Connect to the TV or open Jellyfin directly."))
                return
            case .needsSession:
                playStatus = .failed(destination.unavailablePlayerMessage(on: tv?.brand, refreshed: refreshed,
                    hasOtherPlayers: !sessions.isEmpty, provider: provider))
                return
            }
            let deadline = plexDeadline ?? clock.now + .seconds(45)
            var playback = JellyfinPlaybackAttempt(destination: destination)
            var reopeningPlexPlayer: String?
            while clock.now < deadline, !Task.isCancelled {
                let refreshStartedAt = clock.now
                refreshed = await refreshSessions()
                guard !Task.isCancelled else { return }
                if let plexDeadline, clock.now >= plexDeadline { break }
                if let dispatchedAt = plexLaunchDispatchedAt {
                    let readyAt = min(dispatchedAt + .seconds(4), deadline)
                    if refreshStartedAt < readyAt {
                        try? await clock.sleep(until: readyAt)
                        continue
                    }
                    if let player = reopeningPlexPlayer {
                        playback.allowRetryAfterReopen(for: player)
                        reopeningPlexPlayer = nil
                    }
                }
                switch playback.next(in: provider == .plex && !refreshed ? [] : sessions,
                                     refreshed: refreshed, at: clock.now, playing: playing) {
                case .wait:
                    if refreshed, plexLaunchDispatchedAt == nil, queuedPlexLaunchID == nil,
                       let player = lastLocalPlexPlayerID, let tv, destination.targetsSelectedTV {
                        let rejected = playback.awaitsDisappearance(of: player)
                        let blockingListing = sessions.contains { session in
                            let onTV = session.isAt(tv.host)
                            if rejected, session.id == player, onTV { return false }
                            return onTV || session.id == player
                        }
                        if !blockingListing, openApp(tv) == true {
                            reopeningPlexPlayer = player
                            playbackFeedbackTarget = tv.name
                            playStatus = .openingApp
                        }
                    }
                case .confirmed:
                    await didStartPlayback(name, shuffled: shuffled)
                    return
                case .send(let session):
                    playbackFeedbackTarget = session.displayName ?? tvName
                    let failure: Error?
                    if provider == .plex {
                        queuedPlexLaunchID = nil
                        playStatus = .starting(name, shuffled: shuffled)
                    }
                    do {
                        let receipt = try await command(api, session.id, plexDeadline)
                        guard !Task.isCancelled else { return }
                        if case .plexQueue(let queueID) = receipt, let playerAPI = api as? any WatchQueuePlaybackAPI {
                            await confirmPlexPlayback(playerAPI, queueID: queueID, on: session, name: name,
                                                      shuffled: shuffled, playing: playing)
                            return
                        }
                        failure = nil
                    } catch {
                        failure = error
                    }
                    guard !Task.isCancelled else { return }
                    if provider == .plex, let failure, !JellyfinPlaybackAttempt.missingPlayer(failure) {
                        playStatus = .failed(failure.localizedDescription)
                        return
                    }
                    playback.record(failure, for: session, at: clock.now)
                    if provider == .plex, JellyfinPlaybackAttempt.missingPlayer(failure),
                       let tv, session.isAt(tv.host) {
                        lastLocalPlexPlayerID = session.id
                        if plexLaunchDispatchedAt != nil, destination.targetsSelectedTV {
                            playback.allowRetryAfterReopen(for: session.id)
                        }
                    }
                    playStatus = .starting(name, shuffled: shuffled)
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
            guard !Task.isCancelled else { return }
            playStatus = .failed(playback.failureMessage(on: tv?.brand, sessions: sessions, refreshed: refreshed, provider: provider))
        }
    }

    private func confirmPlexPlayback(_ api: any WatchQueuePlaybackAPI, queueID: Int, on player: WatchPlayer,
                                     name: String, shuffled: Bool, playing: @escaping (WatchItem) -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline, !Task.isCancelled {
            if let snapshot = try? await api.confirmedPlayback(queueID: queueID, on: player.id) {
                guard !Task.isCancelled else { return }
                let confirmedAt = ContinuousClock.now
                plexConfirmations[player.id] = PlexConfirmation(queueID: queueID, time: confirmedAt,
                                                                 previousItemID: player.nowPlaying?.id, matchesItem: playing)
                if plexPlayback?.player == player.id {
                    updatePlexPlayback(on: player.id, snapshot: snapshot, started: confirmedAt)
                }
                await didStartPlayback(name, shuffled: shuffled, confirmedPlayer: player.id)
                return
            }
            if ContinuousClock.now >= deadline { break }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        playStatus = .failed(PlexAPI.Failure.deliveryUnknown.localizedDescription)
    }

    private func didStartPlayback(_ name: String, shuffled: Bool, confirmedPlayer: String? = nil) async {
        launchID = nil
        onPlaybackStarted?()
        confirmedFeedbackPlayer = confirmedPlayer
        playStatus = .sent(name, shuffled: shuffled)
        if let confirmedPlayer {
            if plexConfirmations[confirmedPlayer] == nil { clearStatus() }
            await refreshSessions()
        }
        let acknowledgmentWindow: Duration = confirmedPlayer == nil ? .seconds(3) : .seconds(10)
        do { try await Task.sleep(for: acknowledgmentWindow) } catch { return }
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

    func send(_ command: WatchPlaybackControl, to presented: WatchPlayer, seekBy seconds: Int64? = nil,
              isSelected: @escaping @MainActor () -> Bool) {
        guard let api, isSelected() else { return }
        let revision = credentialRevision
        let selection = plexSelectionRevision
        let replacesPlexPlayback = provider == .plex && (command == .stop || command == .playPause)
        if replacesPlexPlayback { cancelPlayback() }
        let task = Task {
            var session = presented
            if let plex = api as? any WatchQueuePlaybackAPI, provider == .plex {
                let started = ContinuousClock.now
                let snapshot = try? await plex.videoPlayback(on: presented.id)
                guard !Task.isCancelled, isSelected(), revision == credentialRevision, selection == plexSelectionRevision,
                      let current = sessions.first(where: { $0.id == presented.id }) else { return }
                updatePlexPlayback(on: presented.id, snapshot: snapshot, started: started)
                // A background poll may have published a newer reading for this tap.
                guard let (receiver, latestSnapshot) = plexPlayback, receiver == presented.id,
                      let latestPlexRead,
                      plexConfirmations[receiver].map({ latestPlexRead >= $0.time }) ?? true,
                      let player = resolvePlexPlayback(current, using: latestSnapshot),
                      player.nowPlaying?.id == presented.nowPlaying?.id else { return }
                if let readQueue = snapshot?.queueID, let latestQueue = latestSnapshot?.queueID,
                   readQueue != latestQueue { return }
                if command == .playPause {
                    // Plex derives the command from the presented state. A fresh read can make it redundant.
                    let wantsPaused = presented.playState?.isPaused != true
                    guard player.playState?.isPaused != wantsPaused else { return }
                } else {
                    session = player
                }
            }
            var ticks: Int64?
            if let seconds {
                if provider == .plex, session.playState?.positionTicks == nil { return }
                let position = session.playState?.positionTicks ?? 0
                let (offset, overflow) = position.addingReportingOverflow(seconds * .ticksPerSecond)
                ticks = overflow ? (seconds > 0 ? Int64.max : 0) : max(0, offset)
            }
            try? await api.send(command, to: session, seekTicks: ticks)
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            if let plex = api as? any WatchQueuePlaybackAPI, provider == .plex, isSelected() {
                let started = ContinuousClock.now
                async let refreshed = try? plex.videoPlayback(on: presented.id)
                await refreshSessions()
                let snapshot = await refreshed
                guard !Task.isCancelled, isSelected(), revision == credentialRevision, selection == plexSelectionRevision,
                      plexPlayback?.player == presented.id else { return }
                updatePlexPlayback(on: presented.id, snapshot: snapshot, started: started)
            } else {
                await refreshSessions()
            }
        }
        if replacesPlexPlayback { attempt = task }
    }

    func clearStatus() {
        confirmedFeedbackPlayer = nil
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
