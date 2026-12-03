import Foundation
import Network
import os

/// Plex Media Server and its Companion proxy. Credentials stay on the configured server.
struct PlexAPI: WatchQueuePlaybackAPI {
    let baseURL: URL
    let deviceID: String
    let token: String?
    var serverID: String = ""
    var transport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil

    struct Identity: Decodable, Sendable {
        let machineIdentifier: String
        let friendlyName: String?
    }

    enum Failure: LocalizedError, Equatable {
        case status(Int), unreachable, invalidResponse, playerUnavailable, differentServer, deliveryUnknown

        var errorDescription: String? {
            switch self {
            case .status(401), .status(403): String(localized: "Plex rejected access. Check your Plex token in Settings.")
            case .status(let code): String(localized: "Plex returned an error (\(code)).")
            case .unreachable: String(localized: "Couldn't reach the Plex server.")
            case .invalidResponse: String(localized: "The Plex server returned an unexpected response.")
            case .playerUnavailable: String(localized: "Open Plex on the device you want to use and try again.")
            case .differentServer: String(localized: "This address belongs to a different Plex server. Check the address in Settings.")
            case .deliveryUnknown: String(localized: "Couldn't confirm playback. Check your selected Plex player before trying again.")
            }
        }
    }

    private static let commandIDs = OSAllocatedUnfairLock(initialState: 0)
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.urlCache = nil
        config.connectionProxyDictionary = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
            "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0,
        ]
        return URLSession(configuration: config, delegate: RejectRedirects(), delegateQueue: nil)
    }()

    /// A literal local address keeps credential-bearing requests independent of DNS resolution.
    static func localURL(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text.contains("://") ? text : "http://" + text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil,
              parts.fragment == nil, parts.query == nil, parts.path.isEmpty || parts.path == "/" else { return nil }
        let ipv4 = IPv4Address(host)?.rawValue
        let isPrivateIPv4 = ipv4.map { ip in
            ip[0] == 10 || (ip[0] == 192 && ip[1] == 168)
                || (ip[0] == 172 && (16...31).contains(ip[1]))
                || (ip[0] == 169 && ip[1] == 254)
        } ?? false
        let ipv6 = IPv6Address(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")))?.rawValue
        let isLocalIPv6 = ipv6.map { $0[0] & 0xFE == 0xFC || ($0[0] == 0xFE && $0[1] & 0xC0 == 0x80) } ?? false
        guard isPrivateIPv4 || isLocalIPv6,
              parts.port.map({ (1...65535).contains($0) }) != false else { return nil }
        parts.scheme = scheme
        if let ipv4 { parts.host = ipv4.map(String.init).joined(separator: ".") }
        parts.path = ""
        parts.port = parts.port ?? 32400
        return parts.url
    }

    private func request(_ path: String, method: String = "GET", query: [URLQueryItem] = [],
                         target: String? = nil, accept: String = "application/json",
                         authenticated: Bool = true, deliveryMayBeUnknown: Bool = false,
                         deadline: ContinuousClock.Instant? = nil) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard let local = Self.localURL(baseURL.absoluteString),
              var parts = URLComponents(url: local, resolvingAgainstBaseURL: false) else { throw Failure.invalidResponse }
        if authenticated {
            guard token != nil, !serverID.isEmpty else { throw Failure.invalidResponse }
            // An address can belong to another machine after a Wi-Fi or DHCP change.
            guard try await publicIdentity().machineIdentifier == serverID else { throw Failure.differentServer }
            try Task.checkCancellation()
        }
        parts.path = path
        parts.queryItems = query.isEmpty ? nil : query
        guard let url = parts.url else { throw Failure.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(authenticated ? token : nil, forHTTPHeaderField: "X-Plex-Token")
        request.setValue(deviceID, forHTTPHeaderField: "X-Plex-Client-Identifier")
        request.setValue(AppBranding.name, forHTTPHeaderField: "X-Plex-Product")
        request.setValue(AppBranding.name, forHTTPHeaderField: "X-Plex-Device-Name")
        request.setValue(target, forHTTPHeaderField: "X-Plex-Target-Client-Identifier")
        // Check after the identity round trip and outside the ambiguous-delivery catch.
        if let deadline, ContinuousClock.now >= deadline { throw URLError(.timedOut) }
        let result: (Data, URLResponse)
        do {
            if let transport { result = try await transport(request) }
            else { result = try await Self.session.data(for: request) }
        } catch {
            try Task.checkCancellation()
            throw deliveryMayBeUnknown ? Failure.deliveryUnknown : Failure.unreachable
        }
        guard let response = result.1 as? HTTPURLResponse else { throw Failure.invalidResponse }
        // Companion responses use both the HTTP status and an optional XML result.
        guard target != nil || (200..<300).contains(response.statusCode) else { throw Failure.status(response.statusCode) }
        return (result.0, response)
    }

    private func container<T: Decodable>(_ path: String, method: String = "GET", query: [URLQueryItem] = []) async throws -> T {
        let (data, _) = try await request(path, method: method, query: query)
        return try Self.decodeContainer(data)
    }

    private static func decodeContainer<T: Decodable>(_ data: Data) throws -> T {
        guard let container = try? JSONDecoder().decode(Envelope<T>.self, from: data).value else { throw Failure.invalidResponse }
        return container
    }

    func identity() async throws -> Identity {
        let identity: Identity = try await container("/")
        guard identity.machineIdentifier == serverID else { throw Failure.differentServer }
        // Fetch a protected endpoint so an unauthenticated server response can't validate a token.
        _ = try await views(user: "")
        _ = try await delegationToken()
        return identity
    }

    /// Plex Media Server exposes its owner only to the owner's token.
    func verifiedOwner() async -> String? {
        struct Account: Decodable {
            let username: String?
            let signInState: String?
        }
        struct Response: Decodable {
            let account: Account
            enum CodingKeys: String, CodingKey { case account = "MyPlex" }
        }
        guard let (data, _) = try? await request("/myplex/account"),
              let account = (try? JSONDecoder().decode(Response.self, from: data))?.account,
              account.signInState == "ok", let username = account.username, !username.isEmpty else { return nil }
        return username.lowercased()
    }

    func publicIdentity() async throws -> Identity {
        let (data, _) = try await request("/identity", authenticated: false)
        let identity: Identity = try Self.decodeContainer(data)
        guard !identity.machineIdentifier.isEmpty else { throw Failure.invalidResponse }
        return identity
    }

    func views(user: String) async throws -> [WatchItem] {
        let library: Records = try await container("/library/sections")
        return (library.directories ?? []).compactMap { $0.item(isLibrary: true) }
    }

    func resume(user: String) async throws -> [WatchItem] {
        let list: Records = try await container("/hubs/continueWatching", query: [.init(name: "count", value: "20")])
        let rows = (list.hubs ?? []).filter { $0.hubIdentifier == "home.continue" }
        let records = rows.isEmpty ? (list.metadata ?? []) : rows.flatMap { $0.metadata ?? [] }
        var seen: Set<String> = []
        return records.compactMap { $0.item() }.filter { $0.isPlayable && seen.insert($0.id).inserted }
    }

    func items(user: String, parent: String, search: String?) async throws -> [WatchItem] {
        let query = search.map { [URLQueryItem(name: "title", value: $0)] } ?? []
        if parent.hasPrefix("section:"), let section = Int(parent.dropFirst("section:".count)), section > 0 {
            return try await titles("/library/sections/\(section)/all", query: query)
        }
        return try await titles(Self.metadataPath(parent) + "/children", query: query)
    }

    func nextUp(user: String, series: String) async throws -> WatchItem? {
        let show: Records = try await container(Self.metadataPath(series), query: [.init(name: "includeOnDeck", value: "1")])
        guard let record = show.metadata?.first(where: { $0.ratingKey?.text == series && $0.type == "show" }) else {
            throw Failure.invalidResponse
        }
        if let episode = record.onDeck?.episodes.first(where: { $0.type == "episode" }) {
            guard let item = episode.item() else { throw Failure.invalidResponse }
            return item
        }
        if let total = record.leafCount, let watched = record.viewedLeafCount, total > 0, watched >= total { return nil }
        let episodes = try await titles(Self.metadataPath(series) + "/allLeaves").filter { $0.type == "Episode" }
        if let resumed = episodes.last(where: { $0.resumeTicks != nil && $0.userData?.played != true }) { return resumed }
        if let watched = episodes.lastIndex(where: { $0.userData?.played == true }) {
            return episodes.dropFirst(watched + 1).first
        }
        return episodes.first
    }

    func seasons(user: String, series: String) async throws -> [WatchItem] {
        try await titles(Self.metadataPath(series) + "/children")
    }

    func episodes(user: String, series: String, season: String) async throws -> [WatchItem] {
        try await titles(Self.metadataPath(season) + "/children")
    }

    private func titles(_ path: String, query: [URLQueryItem] = []) async throws -> [WatchItem] {
        let pageSize = 250
        var offset = 0
        var items: [WatchItem] = []
        var seen: Set<String> = []
        while true {
            let (data, response) = try await request(path, query: query + [
                .init(name: "X-Plex-Container-Start", value: String(offset)),
                .init(name: "X-Plex-Container-Size", value: String(pageSize)),
            ])
            let list: Records = try Self.decodeContainer(data)
            let page = (list.metadata ?? []) + (list.directories ?? [])
            guard !page.isEmpty else { return items }
            let returnedOffset = response.value(forHTTPHeaderField: "X-Plex-Container-Start").flatMap(Int.init) ?? list.offset
            let total = response.value(forHTTPHeaderField: "X-Plex-Container-Total-Size").flatMap(Int.init) ?? list.totalSize
            if let returnedOffset, returnedOffset != offset {
                if returnedOffset == 0, total == nil { return items }
                throw Failure.invalidResponse
            }
            let previousCount = items.count
            for item in page.compactMap({ $0.item() }) where seen.insert(item.id).inserted { items.append(item) }
            let next = offset + page.count
            if let total {
                guard next < total else { return items }
            } else {
                guard returnedOffset != nil || page.count >= pageSize,
                      offset == 0 || items.count != previousCount || returnedOffset != nil else { return items }
            }
            offset = next
        }
    }

    func artwork(_ item: WatchItem, width: Int, wide: Bool) async throws -> Data? {
        let primary = item.imageTags?["Primary"].flatMap { $0.isEmpty ? nil : $0 }
        let fallback = (try? Self.metadataPath(item.id)).map { $0 + "/thumb" }
        let path = (wide ? item.imageTags?["Backdrop"] : nil) ?? primary ?? fallback
        // Only same-server library images. Avoid fetch-by-URL, even if a server suggests one.
        guard let path, path.hasPrefix("/library/"), !path.split(separator: "/").contains(".."),
              !path.contains("?"), !path.contains("#") else { return nil }
        let (data, _) = try await request("/photo/:/transcode", query: [
            .init(name: "url", value: path), .init(name: "width", value: String(width)),
            .init(name: "height", value: String(wide ? width * 9 / 16 : width * 3 / 2)), .init(name: "minSize", value: "1"),
        ], accept: "image/*")
        return data
    }

    func sessions(user: String) async throws -> [WatchPlayer] {
        async let active: Records? = try? container("/status/sessions")
        let (xml, _) = try await request("/clients", accept: "application/xml")
        let clients = CompanionXML()
        guard clients.parse(xml), clients.hasContainer else { throw Failure.invalidResponse }
        let items = await active?.metadata ?? []
        var seen: Set<String> = []
        return clients.players.compactMap { client in
            guard let id = client["machineIdentifier"], id != deviceID,
                  client["protocolCapabilities"]?.split(separator: ",").contains("playback") == true,
                  seen.insert(id).inserted else { return nil }
            let metadata = items.first { $0.player?.machineIdentifier == id && $0.player?.local != false }
            return WatchPlayer(id: id, deviceID: id, deviceName: client["name"] ?? client["title"],
                               client: client["product"], remoteEndPoint: client["address"] ?? client["host"],
                               remoteControl: true, nowPlaying: metadata?.item(),
                               playState: metadata.map { .init(positionTicks: Self.ticks($0.viewOffset),
                                                                isPaused: $0.player?.state == "paused") })
        }
    }

    func play(_ items: [String], on session: String, command: WatchPlayCommand, startTicks: Int64?,
              deadline: ContinuousClock.Instant? = nil) async throws -> WatchPlayReceipt {
        guard let item = items.first, !serverID.isEmpty, let host = baseURL.host() else { throw Failure.invalidResponse }
        let path = try Self.metadataPath(item)
        let queue: Records = try await container("/playQueues", method: "POST", query: [
            .init(name: "type", value: "video"),
            .init(name: "uri", value: "server://\(serverID)/com.plexapp.plugins.library" + path
                  + (command == .shuffle ? "/children" : "")),
            .init(name: "shuffle", value: command == .shuffle ? "1" : "0"),
            .init(name: "continuous", value: "1"),
        ])
        guard let queueID = queue.playQueueID else { throw Failure.invalidResponse }
        let playbackToken = try await delegationToken()
        let selectedKey = queue.playQueueSelectedMetadataItemID.flatMap { try? Self.metadataPath(String($0)) } ?? path
        do {
            _ = try await companion("playback/playMedia", to: session, query: [
                .init(name: "providerIdentifier", value: "com.plexapp.plugins.library"),
                .init(name: "machineIdentifier", value: serverID),
                .init(name: "protocol", value: baseURL.scheme),
                .init(name: "address", value: host),
                .init(name: "port", value: String(baseURL.port ?? 32400)),
                .init(name: "key", value: selectedKey),
                .init(name: "containerKey", value: "/playQueues/\(queueID)?window=100&own=1"),
                .init(name: "token", value: playbackToken),
                .init(name: "offset", value: String((startTicks ?? 0) / 10_000)),
            ], deadline: deadline)
        } catch Failure.deliveryUnknown {
            // The player may have received Play. Check the new queue without sending again.
        }
        return .plexQueue(queueID)
    }

    private func delegationToken() async throws -> String {
        let delegation: Records = try await container("/security/token", method: "POST", query: [
            .init(name: "type", value: "delegation"), .init(name: "scope", value: "all"),
        ])
        guard let token = delegation.token, !token.isEmpty else { throw Failure.invalidResponse }
        return token
    }

    func confirmedPlayback(queueID: Int, on session: String) async throws -> PlexPlaybackSnapshot? {
        let (data, response) = try await companion("timeline/poll", to: session, query: [.init(name: "wait", value: "0")])
        guard response.value(forHTTPHeaderField: "X-Plex-Client-Identifier") == session else { return nil }
        let timeline = CompanionXML()
        guard timeline.parse(data), timeline.hasContainer else { throw Failure.invalidResponse }
        let entry = timeline.videoTimelines.first { entry in
            let reportedQueue = entry["playQueueID"].flatMap(Int.init)
                ?? entry["containerKey"].flatMap { URLComponents(string: $0)?.path }
                    .flatMap { path in path.hasPrefix("/playQueues/") ? Int(path.dropFirst("/playQueues/".count)) : nil }
            return entry["machineIdentifier"] == serverID
                && reportedQueue == queueID && entry["state"] == "playing"
        }
        return entry.map {
            PlexPlaybackSnapshot(itemID: $0["ratingKey"].flatMap(Int.init).map(String.init),
                                 positionTicks: Self.ticks($0["time"].flatMap(Int64.init)))
        }
    }

    func send(_ command: WatchPlaybackControl, to session: WatchPlayer, seekTicks: Int64?) async throws {
        if command == .seek, seekTicks == nil { return }
        let action = switch command {
        case .playPause: session.playState?.isPaused == true ? "play" : "pause"
        case .stop: "stop"
        case .next: "skipNext"
        case .seek: "seekTo"
        }
        _ = try await companion("playback/" + action, to: session.id,
                                query: seekTicks.map { [.init(name: "offset", value: String($0 / 10_000))] } ?? [])
    }

    private func companion(_ action: String, to id: String, query: [URLQueryItem],
                           deadline: ContinuousClock.Instant? = nil) async throws -> (Data, HTTPURLResponse) {
        let commandID = Self.commandIDs.withLock { value in
            value += 1
            return value
        }
        let isPlay = action == "playback/playMedia"
        let (data, response) = try await request("/player/\(action)", query: query + [
            .init(name: "type", value: "video"), .init(name: "commandID", value: String(commandID)),
        ], target: id, accept: "application/xml", deliveryMayBeUnknown: isPlay, deadline: deadline)
        let status = response.statusCode
        let succeeded = (200..<300).contains(status)
        let result = CompanionXML()
        let code = (succeeded || status == 500) && result.parse(data) ? result.result : nil
        if status == 404 || code == 404 { throw Failure.playerUnavailable }
        let reportedStatus = succeeded ? code ?? status : status
        if isPlay, [500, 502, 504].contains(reportedStatus) { throw Failure.deliveryUnknown }
        guard succeeded else { throw Failure.status(status) }
        if let code, !(200..<300).contains(code) { throw Failure.status(code) }
        return (data, response)
    }

    private static func metadataPath(_ id: String) throws -> String {
        guard let number = Int(id), number > 0 else { throw Failure.invalidResponse }
        return "/library/metadata/\(number)"
    }

    fileprivate static func ticks(_ milliseconds: Int64?) -> Int64? {
        milliseconds.flatMap { (0...(Int64.max / 10_000)).contains($0) ? $0 * 10_000 : nil }
    }
}

/// A playing queue reported by the player itself. The server can still describe its previous queue.
struct PlexPlaybackSnapshot: Sendable {
    let itemID: String?
    let positionTicks: Int64?
}

struct PlexPlaybackHandoff {
    let player: WatchPlayer
    let snapshot: PlexPlaybackSnapshot
    let confirmedAt: ContinuousClock.Instant
    let matchesRequestedItem: (WatchItem) -> Bool

    func accepts(_ listed: WatchPlayer, at now: ContinuousClock.Instant) -> Bool {
        guard let item = listed.nowPlaying else { return false }
        let previousItem = player.nowPlaying?.id
        let matches = snapshot.itemID.map { $0 == item.id } ?? matchesRequestedItem(item)
        // Fresh metadata for a third item can come from a later action on the TV itself.
        guard matches else { return item.id != previousItem && !matchesRequestedItem(item) }
        guard item.id == previousItem else { return true }
        guard let state = listed.playState, state.isPaused == false else { return false }
        guard let position = snapshot.positionTicks else { return state != player.playState || state.positionTicks == nil }
        guard let listedPosition = state.positionTicks else { return false }
        if listedPosition == player.playState?.positionTicks && listedPosition != position { return false }
        // Compare replay offsets against the player timeline instead of trusting the same title.
        let elapsed = Double((now - confirmedAt).components.seconds)
        let delta = (Double(listedPosition) - Double(position)) / Double(Int64.ticksPerSecond)
        return delta >= -2 && delta <= elapsed + 2
    }
}

private struct Envelope<Value: Decodable>: Decodable {
    let value: Value
    enum CodingKeys: String, CodingKey { case value = "MediaContainer" }
}

private struct Records: Decodable {
    let directories: [Record]?
    let metadata: [Record]?
    let hubs: [Records]?
    let hubIdentifier: String?
    let playQueueID: Int?
    let playQueueSelectedMetadataItemID: Int?
    let token: String?
    let offset: Int?
    let totalSize: Int?
    enum CodingKeys: String, CodingKey {
        case directories = "Directory", metadata = "Metadata", hubs = "Hub", playQueueID, playQueueSelectedMetadataItemID
        case token, offset, totalSize, hubIdentifier
    }
}

private struct Record: Decodable {
    let key: String?
    let title: String?
    let type: String?
    let year: Int?
    let summary: String?
    let thumb: String?
    let art: String?
    let grandparentTitle: String?
    let grandparentThumb: String?
    let parentIndex: Int?
    let index: Int?
    let viewCount: Int?
    let leafCount: Int?
    let viewedLeafCount: Int?
    let viewOffset: Int64?
    let duration: Int64?
    let ratingKey: Identifier?
    let grandparentRatingKey: Identifier?
    let player: Player?
    let onDeck: OnDeck?

    struct OnDeck: Decodable {
        let episodes: [Record]

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let records = try? value.decode([Record].self) {
                episodes = records
            } else if let records = try? value.decode(Records.self), let metadata = records.metadata {
                episodes = metadata
            } else {
                episodes = [try value.decode(Record.self)]
            }
        }
    }

    struct Identifier: Decodable {
        let text: String
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let text = try? value.decode(String.self) { self.text = text }
            else { text = String(try value.decode(Int.self)) }
        }
    }

    struct Player: Decodable {
        let machineIdentifier: String
        let state: String?
        let local: Bool?
    }

    enum CodingKeys: String, CodingKey {
        case key, title, type, year, summary, thumb, art, grandparentTitle, grandparentThumb, parentIndex,
             index, viewCount, leafCount, viewedLeafCount, viewOffset, duration, ratingKey, grandparentRatingKey
        case player = "Player"
        case onDeck = "OnDeck"
    }

    func item(isLibrary: Bool = false) -> WatchItem? {
        guard let title, let type else { return nil }
        let kind: String
        let id: String
        if isLibrary {
            guard ["movie", "show"].contains(type), let key, let section = Int(key), section > 0 else { return nil }
            kind = "CollectionFolder"
            id = "section:\(section)"
        } else {
            guard let key = ratingKey?.text, let number = Int(key), number > 0 else { return nil }
            id = String(number)
            switch type {
            case "movie": kind = "Movie"
            case "show": kind = "Series"
            case "season": kind = "Season"
            case "episode": kind = "Episode"
            default: return nil
            }
        }
        var images: [String: String] = [:]
        images["Primary"] = thumb ?? grandparentThumb
        images["Backdrop"] = kind == "Episode" ? thumb : art
        let played: Bool
        if (kind == "Series" || kind == "Season"), let leafCount, let viewedLeafCount {
            played = leafCount > 0 && viewedLeafCount >= leafCount
        } else {
            played = (viewCount ?? 0) > 0
        }
        return WatchItem(id: id, name: title, type: kind, collectionType: isLibrary ? type : nil,
                         seriesName: grandparentTitle, seriesID: grandparentRatingKey?.text,
                         seasonNumber: parentIndex, episodeNumber: index, year: year, overview: summary,
                         runTimeTicks: PlexAPI.ticks(duration), imageTags: images,
                         userData: .init(playbackPositionTicks: PlexAPI.ticks(viewOffset), played: played))
    }
}

private final class CompanionXML: NSObject, XMLParserDelegate {
    private(set) var players: [[String: String]] = []
    private(set) var videoTimelines: [[String: String]] = []
    private(set) var result: Int?
    private(set) var hasContainer = false

    func parse(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.delegate = self
        return parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if name == "Server" { players.append(attributes) }
        if name == "Timeline", attributes["type"] == "video" { videoTimelines.append(attributes) }
        if name == "Response" { result = attributes["code"].flatMap(Int.init) }
        if name == "MediaContainer" { hasContainer = true }
    }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
