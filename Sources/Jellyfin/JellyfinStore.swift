import Foundation
import Observation
import Security

/// Optional Jellyfin integration: off until the user turns it on, then signs in to one server
/// and plays things on the Jellyfin app running on the TV.
@MainActor
@Observable
final class JellyfinStore {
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

            init(_ item: JellyfinItem) {
                id = item.id
                name = item.name
                type = item.type
                collectionType = item.collectionType
            }

            var jellyfin: JellyfinItem {
                JellyfinItem(id: id, name: name, type: type, collectionType: collectionType, seriesName: nil, seriesID: nil,
                             seasonNumber: nil, episodeNumber: nil, year: nil, overview: nil, runTimeTicks: nil,
                             imageTags: ["Primary": ""], userData: nil)
            }
        }
    }

    struct Found: Identifiable, Hashable {
        var id: String { info.id }
        let url: URL
        let info: JellyfinServerInfo
    }

    enum PlayStatus: Equatable {
        case idle
        case openingApp
        case starting(String, shuffled: Bool)
        case sent(String, shuffled: Bool)
        case failed(String)
    }

    var isEnabled = UserDefaults.standard.bool(forKey: Keys.enabled) {
        didSet {
            CloudSettings.set(isEnabled, forKey: Keys.enabled)
            if !isEnabled {
                cancelSignIn()
                cancelPlayback()
            }
        }
    }

    private(set) var server: Server? = Keys.loadServer() {
        didSet {
            if server != oldValue {
                cancelPlayback()
                sessions = []
            }
        }
    }
    private(set) var found: [Found] = []
    private(set) var isScanning = false
    private(set) var quickConnectCode: String?
    private(set) var passwordOnly = false
    private(set) var signInError: String?
    private(set) var sessions: [JellyfinSession] = []
    private(set) var playStatus: PlayStatus = .idle
    private var attempt: Task<Void, Never>?
    typealias Launch = @MainActor (TVApp, @escaping @MainActor () -> Bool) -> Bool
    @ObservationIgnored private var launchID: UUID?
    private var selectedTargets = JellyfinTargetPreferences() {
        didSet { if selectedTargets != oldValue { selectedTargets.save() } }
    }
    /// Rows on the remote screen.
    private(set) var resume: [JellyfinItem] = []
    private(set) var libraries: [JellyfinItem] = []

    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var pending: URL?

    var isReady: Bool { isEnabled && api?.token != nil }

    var api: JellyfinAPI? {
        guard let server else { return nil }
        return JellyfinAPI(baseURL: server.url, deviceID: Keys.deviceID, token: Keychain.token(for: server.id))
    }

    // MARK: Finding a server

    /// Jellyfin answers its public info endpoint without signing in, so a quick sweep of the
    /// subnet finds servers. (Its UDP broadcast discovery needs an entitlement on iOS.)
    func scan() {
        guard !isScanning else { return }
        isScanning = true
        found = []
        Task {
            let hosts = LocalNetwork.subnetHosts()
            for chunk in stride(from: 0, to: hosts.count, by: 64).map({ Array(hosts[$0..<min($0 + 64, hosts.count)]) }) {
                let results = await withTaskGroup(of: Found?.self) { group in
                    for host in chunk {
                        group.addTask {
                            guard await PortProbe.isOpen(host, 8096, timeout: 0.6),
                                  let url = URL(string: "http://\(host):8096"),
                                  let info = await JellyfinAPI.publicInfo(url) else { return nil }
                            return Found(url: url, info: info)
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

    /// Starts Quick Connect: the user approves our code from a Jellyfin app they're already signed in to.
    func signIn(to url: URL) {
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
        quickConnectCode = nil
        passwordOnly = false
        pending = nil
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
        if let server { Keychain.setToken(nil, for: server.id) }
        server = nil
        Keys.saveServer(nil)
        resume = []
        libraries = []
    }

    // MARK: Home rows

    func refreshHome() async {
        guard let api, let server else { return }
        async let r = api.resume(user: server.userID)
        async let v = api.views(user: server.userID)
        if let r = try? await r { resume = r }
        if let v = try? await v { libraries = v }
    }

    // MARK: Playing on the TV

    func refreshSessions() async {
        guard let api, let server, let fresh = try? await api.sessions(user: server.userID),
              !Task.isCancelled, self.server == server else { return }
        sessions = fresh
        selectedTargets.observe(fresh, server: server.id, user: server.userID)
    }

    func destination(for tv: TVDevice?) -> JellyfinDestination {
        let choice = server.flatMap { selectedTargets[$0.id, $0.userID, tv?.id] }
        return JellyfinDestination(tvHost: tv?.host, selectedClient: choice?.clientID,
                                   selectedOnTV: choice?.onSelectedTV == true)
    }

    func target(for tv: TVDevice?) -> JellyfinSession? {
        destination(for: tv).session(in: sessions)
    }

    func choose(_ session: JellyfinSession?, for tv: TVDevice?) {
        guard let server else { return }
        let choice = session.map { session in
            JellyfinTargetPreferences.Choice(clientID: session.destinationID, onSelectedTV: tv.map { session.isAt($0.host) } ?? false)
        }
        guard selectedTargets[server.id, server.userID, tv?.id] != choice else { return }
        cancelPlayback()
        selectedTargets[server.id, server.userID, tv?.id] = choice
    }

    func reconcileTVs(removing removed: Set<String> = [], moving moves: [String: String] = [:]) {
        guard !removed.isEmpty || !moves.isEmpty else { return }
        selectedTargets.reconcileTVs(removing: removed, moving: moves)
    }

    func cancelPlayback() {
        launchID = nil
        attempt?.cancel()
        attempt = nil
        playStatus = .idle
    }

    /// Plays an item on the TV's Jellyfin app, opening the app first if it isn't running.
    func play(_ item: JellyfinItem, resume: Bool, on tv: TVDevice?, launch: @escaping Launch) {
        perform(item.name, on: tv, launch: launch, playing: { $0.id == item.id }) { api, session in
            try await api.play([item.id], on: session, startTicks: resume ? item.resumeTicks : nil)
        }
    }

    /// Plays the next unwatched episode of a series, resuming it if it was started.
    func playNext(in series: JellyfinItem, on tv: TVDevice?, launch: @escaping Launch) {
        guard let api, let user = server?.userID else { return }
        cancelPlayback()
        attempt = Task {
            let next = try? await api.nextUp(user: user, series: series.id)
            guard !Task.isCancelled else { return }
            guard let next else {
                // Everything watched (or never started): start from the first episode.
                perform(series.name, on: tv, launch: launch, playing: { $0.seriesID == series.id }) { api, session in
                    try await api.play([series.id], on: session)
                }
                return
            }
            play(next, resume: true, on: tv, launch: launch)
        }
    }

    func shuffle(_ series: JellyfinItem, on tv: TVDevice?, launch: @escaping Launch) {
        perform(series.name, on: tv, launch: launch, shuffled: true, playing: { $0.seriesID == series.id }) { api, session in
            try await api.play([series.id], on: session, command: .shuffle)
        }
    }

    /// Runs `command` against the TV's Jellyfin session until the TV reports `playing`.
    ///
    /// The app only takes play commands while it's in front, and the server keeps listing it for a
    /// while after it's backgrounded, so a listed session proves nothing. Opening the app while it's
    /// playing drops it back to its home screen, so only open it when nothing is playing.
    private func perform(_ name: String, on tv: TVDevice?, launch: @escaping Launch,
                         shuffled: Bool = false,
                         playing: @escaping (JellyfinItem) -> Bool,
                         command: @escaping (JellyfinAPI, String) async throws -> Void) {
        guard let api else { return }
        cancelPlayback()
        let id = UUID()
        launchID = id
        let isCurrent: @MainActor () -> Bool = { [weak self] in self?.launchID == id }
        attempt = Task {
            defer { if launchID == id { launchID = nil } }
            await refreshSessions()
            guard !Task.isCancelled else { return }
            var destination = destination(for: tv)
            let session = destination.session(in: sessions)
            let preparation = destination.prepare(for: session, on: tv) { tv in
                guard let app = Self.launchApp(for: tv.brand) else { return nil }
                return launch(app, isCurrent)
            }
            switch preparation {
            case .ready:
                break
            case .openingApp:
                playStatus = .openingApp
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
            case .needsPairing(let name):
                playStatus = .failed(String(localized: "\(name) isn't paired with this device. Pair it from the remote, or open Jellyfin on the TV yourself."))
                return
            case .needsSession:
                playStatus = .failed(String(localized: "Open Jellyfin on the device you want to use, then choose it on the Watch tab."))
                return
            }
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(45)
            var lastSent: ContinuousClock.Instant?
            var lastError: Error?
            while clock.now < deadline, !Task.isCancelled {
                await refreshSessions()
                guard !Task.isCancelled else { return }
                if let session = destination.session(in: sessions) {
                    // Keep retries on the client that received the first command.
                    destination.selectedClient = session.destinationID
                    if lastSent != nil, let item = session.nowPlaying, playing(item) {
                        launchID = nil
                        playStatus = .sent(name, shuffled: shuffled)
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        await refreshHome()
                        return
                    }
                    if lastSent.map({ clock.now - $0 > .seconds(8) }) ?? true {
                        do {
                            try await command(api, session.id)
                            lastError = nil
                        } catch {
                            lastError = error
                        }
                        guard !Task.isCancelled else { return }
                        lastSent = clock.now
                        playStatus = .starting(name, shuffled: shuffled)
                    }
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
            guard !Task.isCancelled else { return }
            if let lastError {
                playStatus = .failed(lastError.localizedDescription)
            } else if lastSent == nil {
                playStatus = .failed(String(localized: "Jellyfin didn't show up on the TV. Make sure it's installed and signed in."))
            } else if shuffled {
                playStatus = .failed(String(localized: "Shuffle failed for \(name). Open Jellyfin on the TV, then try again."))
            } else {
                playStatus = .failed(String(localized: "Jellyfin on the TV didn't start \(name). Open Jellyfin on the TV, then try again."))
            }
        }
    }

    // MARK: Pins

    /// Shows, movies and libraries pinned to the top of the Watch page, for this server.
    var pins: [JellyfinItem] {
        allPins.filter { $0.server == server?.id }.map(\.item.jellyfin)
    }

    func isPinned(_ item: JellyfinItem) -> Bool {
        allPins.contains { $0.server == server?.id && $0.item.id == item.id }
    }

    func togglePin(_ item: JellyfinItem) {
        guard let server else { return }
        if isPinned(item) {
            allPins.removeAll { $0.server == server.id && $0.item.id == item.id }
        } else {
            allPins.append(Pin(server: server.id, item: Pin.Item(item)))
        }
    }

    func movePins(from source: IndexSet, to destination: Int) {
        var mine = allPins.filter { $0.server == server?.id }
        mine.move(fromOffsets: source, toOffset: destination)
        allPins = allPins.filter { $0.server != server?.id } + mine
    }

    func removePins(at offsets: IndexSet) {
        let ids = offsets.map { pins[$0].id }
        allPins.removeAll { $0.server == server?.id && ids.contains($0.item.id) }
    }

    private var allPins: [Pin] = Keys.loadPins() {
        didSet { Keys.savePins(allPins) }
    }

    func send(_ command: JellyfinAPI.PlayState, to session: JellyfinSession, seekBy seconds: Int64? = nil) {
        guard let api else { return }
        Task {
            var ticks: Int64?
            if let seconds {
                let position = session.playState?.positionTicks ?? 0
                ticks = max(0, position + seconds * .ticksPerSecond)
            }
            try? await api.send(command, to: session.id, seekTicks: ticks)
            try? await Task.sleep(for: .milliseconds(600))
            await refreshSessions()
        }
    }

    func clearStatus() { playStatus = .idle }

    /// Picks up settings changed on the user's other devices.
    func settingsChanged(_ keys: [String]) {
        if keys.contains(Keys.enabled) { isEnabled = UserDefaults.standard.bool(forKey: Keys.enabled) }
        if keys.contains(Keys.pinsKey) { allPins = Keys.loadPins() }
        if keys.contains(Keys.server) {
            let previous = server
            server = Keys.loadServer()
            if server != previous {
                resume = []
                libraries = []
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

    static func loadPins() -> [JellyfinStore.Pin] {
        UserDefaults.standard.data(forKey: pinsKey).flatMap { try? JSONDecoder().decode([JellyfinStore.Pin].self, from: $0) } ?? []
    }

    static func savePins(_ pins: [JellyfinStore.Pin]) {
        CloudSettings.set(CloudSettings.encode(pins), forKey: pinsKey)
    }

    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: deviceKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: deviceKey)
        return id
    }

    static func loadServer() -> JellyfinStore.Server? {
        UserDefaults.standard.data(forKey: server).flatMap { try? JSONDecoder().decode(JellyfinStore.Server.self, from: $0) }
    }

    static func saveServer(_ value: JellyfinStore.Server?) {
        CloudSettings.set(value.flatMap { CloudSettings.encode($0) }, forKey: server)
    }
}

/// The sign-in token, kept in iCloud Keychain so the user's other devices are signed in too.
private enum Keychain {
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
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
