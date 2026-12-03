import Foundation
import Testing
@testable import JoystickCore

@Suite("Plex Watch integration")
struct PlexAPITests {
    @Test func serverAddressKeepsPlexRequestsLocal() {
        #expect(PlexAPI.localURL(" 192.168.1.10 ")?.absoluteString == "http://192.168.1.10:32400")
        #expect(PlexAPI.localURL("http://[fd00::1]")?.port == 32400)
        #expect(PlexAPI.localURL("https://192.168.1.10:443")?.port == 443)
        for address in ["https://plex.tv", "https://fd-control.example", "https://plex.local",
                        "https://192-168-1-10.example.plex.direct",
                        "https://203-0-113-5.example.plex.direct", "http://192.168.1.10/?X-Plex-Token=token",
                        "http://192.168.1.10@plex.tv", "http://192.168.1000.10", "http://[::ffff:8.8.8.8]",
                        "file:///tmp/plex"] {
            #expect(PlexAPI.localURL(address) == nil)
        }
    }

    @Test func changedServerNeverReceivesACredential() async throws {
        let calls = RequestLog()
        let api = mockAPI(identity: "replacement-server", calls: calls) { _ in (500, "") }
        await #expect(throws: PlexAPI.Failure.differentServer) { _ = try await api.views(user: "") }
        let requests = await calls.requests
        #expect(requests.map { $0.url?.path } == ["/identity"])
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "X-Plex-Token") == nil })
    }

    @Test func readsLibrariesResumeAndSelectedPlayer() async throws {
        let api = mockAPI { request in
            switch request.url?.path {
            case "/library/sections":
                return (200, #"{"MediaContainer":{"Directory":[{"key":"1","title":"Movies","type":"movie"},{"key":"2","title":"Music","type":"artist"}]}}"#)
            case "/hubs/continueWatching":
                return (200, """
                    {"MediaContainer":{"Hub":[
                      {"hubIdentifier":"home.continue","Metadata":[
                        {"ratingKey":"42","type":"episode","title":"Episode","grandparentRatingKey":9,"grandparentTitle":"Series","viewOffset":12000,"duration":24000,"parentIndex":2,"index":3},
                        {"ratingKey":"42","type":"episode","title":"Episode"}]},
                      {"hubIdentifier":"home.movies.recent","Metadata":[{"ratingKey":"55","type":"movie","title":"Recently added"}]}
                    ]}}
                    """)
            case "/status/sessions":
                return (200, #"{"MediaContainer":{"Metadata":[{"ratingKey":42,"type":"movie","title":"Movie","Player":{"machineIdentifier":"living","state":"paused","local":true}}]}}"#)
            case "/clients":
                return (200, """
                    <MediaContainer><Server machineIdentifier="living" name="Living Room" address="192.168.1.2" protocolCapabilities="timeline,playback"/>
                    <Server machineIdentifier="other" name="Other" protocolCapabilities="navigation"/></MediaContainer>
                    """)
            default: return (404, "")
            }
        }
        let libraries = try await api.views(user: "")
        #expect(libraries.map(\.id) == ["section:1"])
        let resume = try await api.resume(user: "")
        #expect(resume.map(\.id) == ["42"])
        let item = try #require(resume.first)
        #expect(item.seriesID == "9")
        #expect(item.progress == 0.5)
        #expect(item.label == "S2 · E3 · Episode")
        let players = try await api.sessions(user: "")
        #expect(players.map(\.id) == ["living"])
        #expect(players.first?.nowPlaying?.id == "42")
        #expect(players.first?.playState?.isPaused == true)
        #expect(players.first?.isAt("192.168.1.2") == true)
    }

    @Test func sendsResumeThroughTheSelectedPlayerWithATemporaryToken() async throws {
        let calls = RequestLog()
        let api = mockAPI(calls: calls) { request in
            switch request.url?.path {
            case "/playQueues": return (200, #"{"MediaContainer":{"playQueueID":123,"playQueueSelectedMetadataItemID":42}}"#)
            case "/security/token": return (200, #"{"MediaContainer":{"token":"short-lived"}}"#)
            case "/player/playback/playMedia": return (200, #"<Response code="200"/>"#)
            default: return (404, "")
            }
        }
        let receipt = try await api.play(["42"], on: "bedroom", command: .now, startTicks: 120_000_000)
        #expect(receipt == .plexQueue(123))
        let all = await calls.requests
        #expect(all.map { $0.url?.path } == ["/identity", "/playQueues", "/identity", "/security/token", "/identity", "/player/playback/playMedia"])
        #expect(all.filter { $0.url?.path == "/identity" }.allSatisfy { $0.value(forHTTPHeaderField: "X-Plex-Token") == nil })
        #expect(all.allSatisfy { $0.url?.host() == "192.168.1.10" })
        let sent = try #require(all.last)
        let url = try #require(sent.url)
        let params = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(sent.value(forHTTPHeaderField: "X-Plex-Target-Client-Identifier") == "bedroom")
        #expect(params.first { $0.name == "token" }?.value == "short-lived")
        #expect(params.first { $0.name == "offset" }?.value == "12000")
        #expect(sent.url?.absoluteString.contains("setup-token") == false)
    }

    @Test(arguments: [nil as Int?, 500, 502, 504])
    func aLostPlayReplyIsVerifiedAgainstTheNewQueueWithoutResending(status: Int?) async throws {
        let calls = RequestLog()
        let api = mockAPI(calls: calls, headers: { _ in ["X-Plex-Client-Identifier": "bedroom"] }) { request in
            switch request.url?.path {
            case "/playQueues": return (200, #"{"MediaContainer":{"playQueueID":123}}"#)
            case "/security/token": return (200, #"{"MediaContainer":{"token":"short-lived"}}"#)
            case "/player/playback/playMedia":
                if status == 500 { return (500, #"<Response code="2000" status="Player response unavailable"/>"#) }
                if let status { return (status, "") }
                throw URLError(.timedOut)
            case "/player/timeline/poll":
                return (200, #"<MediaContainer><Timeline type="video" state="playing" machineIdentifier="server-id" ratingKey="42" playQueueID="123" time="12000"/></MediaContainer>"#)
            default: return (404, "")
            }
        }
        #expect(try await api.play(["42"], on: "bedroom", command: .now, startTicks: nil) == .plexQueue(123))
        let confirmed = try await api.confirmedPlayback(queueID: 123, on: "bedroom")
        let playback = try #require(confirmed)
        #expect(playback.itemID == "42")
        #expect(playback.positionTicks == 12 * .ticksPerSecond)
        #expect(try await api.confirmedPlayback(queueID: 122, on: "bedroom") == nil)
        let requests = await calls.requests
        #expect(requests.filter { $0.url?.path == "/player/playback/playMedia" }.count == 1)
        #expect(requests.filter { $0.url?.path == "/player/timeline/poll" }.allSatisfy {
            $0.value(forHTTPHeaderField: "X-Plex-Target-Client-Identifier") == "bedroom"
        })
    }

    @Test func playbackPreparationCannotSendPlayAfterTheDeadline() async throws {
        let calls = RequestLog()
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(40)
        let api = mockAPI(calls: calls) { request in
            switch request.url?.path {
            case "/playQueues": return (200, #"{"MediaContainer":{"playQueueID":123}}"#)
            case "/security/token":
                try await clock.sleep(until: deadline + .milliseconds(10))
                return (200, #"{"MediaContainer":{"token":"short-lived"}}"#)
            default: return (200, "")
            }
        }

        let failure = await #expect(throws: URLError.self) {
            try await api.play(["42"], on: "bedroom", command: .now, startTicks: nil, deadline: deadline)
        }
        #expect(failure?.code == .timedOut)
        let paths = await calls.requests.compactMap { $0.url?.path }
        #expect(paths.contains("/security/token"))
        #expect(!paths.contains("/player/playback/playMedia"))
    }

    @Test(arguments: [nil as String?, "living-room", "bedroom"])
    func confirmsPlaybackOnlyFromTheSelectedReceiver(identifier: String?) async throws {
        let api = mockAPI(headers: { _ in identifier.map { ["X-Plex-Client-Identifier": $0] } ?? [:] }) { _ in
            (200, #"<MediaContainer><Timeline type="video" state="playing" machineIdentifier="server-id" playQueueID="123"/></MediaContainer>"#)
        }
        #expect((try await api.confirmedPlayback(queueID: 123, on: "bedroom") != nil) == (identifier == "bedroom"))
    }

    @Test func pausedQueueConfirmsPlayback() async throws {
        let api = mockAPI(headers: { _ in ["X-Plex-Client-Identifier": "bedroom"] }) { _ in
            (200, #"<MediaContainer><Timeline type="video" state="paused" machineIdentifier="server-id" key="/library/metadata/42" containerKey="/playQueues/123?window=100" time="2000"/></MediaContainer>"#)
        }
        let confirmed = try await api.confirmedPlayback(queueID: 123, on: "bedroom")
        let snapshot = try #require(confirmed)
        #expect(snapshot.itemID == "42")
        #expect(snapshot.state.isPaused == true)
        #expect(snapshot.positionTicks == 2 * .ticksPerSecond)
    }

    @Test func timelineSuppliesCurrentControlsAndRejectsAnOldTitle() throws {
        let decoder = JSONDecoder()
        func player(item: String) throws -> WatchPlayer {
            try decoder.decode(WatchPlayer.self, from: Data("""
                {"Id":"living","NowPlayingItem":{"Id":"\(item)","Name":"Episode","Type":"Episode"},
                 "PlayState":{"PositionTicks":4500000000,"IsPaused":false}}
                """.utf8))
        }
        let active = PlexPlaybackSnapshot(queueID: 123, itemID: "42", state: .paused, positionTicks: 2 * .ticksPerSecond)
        let result = active.playbackSession(try player(item: "42"), confirmedQueue: 123) { $0.id == "42" }
        #expect(result?.playState?.isPaused == true)
        #expect(result?.playState?.positionTicks == 2 * .ticksPerSecond)
        #expect(try active.playbackSession(player(item: "41"), confirmedQueue: 123) { _ in true } == nil)

        let unnamed = PlexPlaybackSnapshot(queueID: 123, itemID: nil, state: .playing, positionTicks: 0)
        let current = try player(item: "42")
        #expect(unnamed.playbackSession(current, confirmedQueue: 123) { $0.id == "42" }?.playState?.positionTicks == 0)
        #expect(unnamed.playbackSession(current, confirmedQueue: 456) { _ in true } == nil)
    }

    @Test func connectionRequiresPlaybackPermissionEvenWhenLibraryReadsSucceed() async throws {
        let calls = RequestLog()
        let api = mockAPI(calls: calls) { request in
            switch request.url?.path {
            case "/": return (200, #"{"MediaContainer":{"machineIdentifier":"server-id"}}"#)
            case "/library/sections": return (200, #"{"MediaContainer":{"Directory":[]}}"#)
            case "/security/token": return (403, "")
            default: return (404, "")
            }
        }
        await #expect(throws: PlexAPI.Failure.status(403)) { _ = try await api.identity() }
        #expect(await calls.requests.contains { $0.url?.path == "/library/sections" })
        #expect(await calls.requests.contains { $0.url?.path == "/security/token" })
    }

    @Test func ownerLookupUsesTheAuthenticatedPlexAccount() async throws {
        let api = mockAPI { request in
            guard request.url?.path == "/myplex/account",
                  request.value(forHTTPHeaderField: "X-Plex-Token") == "setup-token" else { return (403, "") }
            return (200, #"{"MyPlex":{"username":"PlexOwner","signInState":"ok"}}"#)
        }
        #expect(await api.verifiedOwner() == "plexowner")
    }

    @Test func nextEpisodeComesFromOnDeckAndRetainsItsPosition() async throws {
        let api = mockAPI { request in
            guard request.url?.path == "/library/metadata/9", request.url?.query() == "includeOnDeck=1" else { return (404, "") }
            return (200, """
                {"MediaContainer":{"Metadata":[{"ratingKey":"9","type":"show","title":"Series","viewedLeafCount":1,
                "OnDeck":{"Metadata":[{"ratingKey":"43","type":"episode","title":"Third episode","viewOffset":12000}]}}]}}
                """)
        }
        let next = try await api.nextUp(user: "", series: "9")
        #expect(next?.id == "43")
        #expect(next?.resumeTicks == 120_000_000)
    }

    @Test(arguments: [true, false])
    func missingOnDeckContinuesAfterASkippedPilot(isResumable: Bool) async throws {
        let api = mockAPI { request in
            switch request.url?.path {
            case "/library/metadata/9":
                return (200, #"{"MediaContainer":{"Metadata":[{"ratingKey":"9","type":"show","title":"Series","viewedLeafCount":1,"leafCount":3}]}}"#)
            case "/library/metadata/9/allLeaves":
                return (200, """
                    {"MediaContainer":{"Metadata":[
                        {"ratingKey":"41","type":"episode","title":"Skipped pilot"},
                        {"ratingKey":"42","type":"episode","title":"Watched episode","viewCount":1},
                        {"ratingKey":"43","type":"episode","title":"Next episode","viewOffset":\(isResumable ? 12000 : 0)}
                    ]}}
                    """)
            default: return (404, "")
            }
        }
        let next = try await api.nextUp(user: "", series: "9")
        #expect(next?.id == "43")
        #expect(next?.resumeTicks == (isResumable ? 120_000_000 : nil))
    }

    @Test func seasonCompletionUsesEpisodeCounts() async throws {
        let api = mockAPI { _ in
            (200, """
                {"MediaContainer":{"Metadata":[
                    {"ratingKey":"21","type":"season","title":"First","leafCount":20,"viewedLeafCount":20},
                    {"ratingKey":"22","type":"season","title":"Second","leafCount":20,"viewedLeafCount":2}
                ]}}
                """)
        }
        let seasons = try await api.seasons(user: "", series: "9")
        #expect(seasons.map { $0.userData?.played } == [true, false])
    }

    @Test func searchesBeyondTheFirstLibraryPage() async throws {
        let api = mockAPI { request in
            guard let url = request.url, url.path == "/library/sections/1/all",
                  let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  query.contains(.init(name: "title", value: "Moon")) else { return (400, "") }
            switch query.first(where: { $0.name == "X-Plex-Container-Start" })?.value {
            case "0":
                return (200, #"{"MediaContainer":{"offset":0,"totalSize":2,"Metadata":[{"ratingKey":"11","title":"Moon","type":"movie"}]}}"#)
            case "1":
                return (200, #"{"MediaContainer":{"offset":1,"totalSize":2,"Metadata":[{"ratingKey":"12","title":"Moonrise","type":"movie"}]}}"#)
            default:
                return (400, "")
            }
        }
        let items = try await api.items(user: "", parent: "section:1", search: "Moon")
        #expect(items.map(\.id) == ["11", "12"])
    }

    @Test(arguments: [404, 500])
    func stalePlexPlayerIsDistinctFromARejectedServerToken(status: Int) async throws {
        let api = mockAPI { _ in (status, #"<Response code="404" status="Player unavailable"/>"#) }
        let player = WatchPlayer(id: "player", deviceID: nil, deviceName: nil, client: nil, remoteEndPoint: nil,
                                 remoteControl: true, nowPlaying: nil, playState: nil)
        do {
            try await api.send(.stop, to: player, seekTicks: nil)
            Issue.record("Expected missing player")
        } catch {
            #expect(JellyfinPlaybackAttempt.missingPlayer(error))
            #expect(!JellyfinPlaybackAttempt.missingPlayer(PlexAPI.Failure.status(403)))
        }
    }

    @Test func readsPaginationHeadersWhenJSONHasNoTotal() async throws {
        let api = mockAPI(headers: { ["X-Plex-Container-Total-Size": "2", "X-Plex-Container-Start": Self.offset(in: $0)] }) { request in
            let offset = Self.offset(in: request)
            return (200, """
                {"MediaContainer":{"Metadata":[{"ratingKey":"\(offset == "0" ? "11" : "12")","title":"Moon","type":"movie"}]}}
                """)
        }
        let items = try await api.items(user: "", parent: "section:1", search: nil)
        #expect(items.map(\.id) == ["11", "12"])
    }

    @Test func unknownSeekPositionDoesNotSendACommand() async throws {
        let calls = RequestLog()
        let api = mockAPI(calls: calls) { _ in (500, "") }
        let player = WatchPlayer(id: "player", deviceID: nil, deviceName: nil, client: nil, remoteEndPoint: nil,
                                 remoteControl: true, nowPlaying: nil, playState: nil)
        try await api.send(.seek, to: player, seekTicks: nil)
        #expect(await calls.requests.isEmpty)
    }

    @Test func readsAllPagesWithoutATotalAndStopsAtAnEmptyPage() async throws {
        let api = mockAPI(headers: { ["X-Plex-Container-Start": Self.offset(in: $0)] }) { request in
            switch Self.offset(in: request) {
            case "0":
                return (200, #"{"MediaContainer":{"Metadata":[{"ratingKey":"11","title":"Moon","type":"movie"}]}}"#)
            case "1":
                return (200, #"{"MediaContainer":{"Metadata":[{"ratingKey":"12","title":"Moonrise","type":"movie"}]}}"#)
            case "2":
                return (200, #"{"MediaContainer":{"size":0}}"#)
            default: return (400, "")
            }
        }
        let items = try await api.items(user: "", parent: "section:1", search: nil)
        #expect(items.map(\.id) == ["11", "12"])
    }

    private static func offset(in request: URLRequest) -> String {
        guard let url = request.url else { return "" }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "X-Plex-Container-Start" }?.value ?? ""
    }

    private func mockAPI(identity: String = "server-id", calls: RequestLog? = nil,
                         headers: @escaping @Sendable (URLRequest) -> [String: String] = { _ in [:] },
                         _ reply: @escaping @Sendable (URLRequest) async throws -> (Int, String)) -> PlexAPI {
        PlexAPI(baseURL: URL(string: "http://192.168.1.10:32400")!, deviceID: "controller", token: "setup-token",
                serverID: "server-id", transport: { request in
            await calls?.append(request)
            let (status, body) = request.url?.path == "/identity"
                ? (200, #"{"MediaContainer":{"machineIdentifier":"\#(identity)"}}"#)
                : try await reply(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers(request))!)
        })
    }

    private actor RequestLog {
        var requests: [URLRequest] = []
        func append(_ request: URLRequest) { requests.append(request) }
    }
}
