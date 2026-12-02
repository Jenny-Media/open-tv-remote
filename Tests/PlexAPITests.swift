import Foundation
import Testing
@testable import JoystickCore

@Suite("Plex Watch integration")
struct PlexAPITests {
    @Test func serverAddressKeepsPlexRequestsLocal() {
        #expect(PlexAPI.localURL(" 192.168.1.10 ")?.absoluteString == "http://192.168.1.10:32400")
        #expect(PlexAPI.localURL("https://192-168-1-10.example.plex.direct:32400")?.scheme == "https")
        #expect(PlexAPI.localURL("http://[fd00::1]")?.port == 32400)
        #expect(PlexAPI.localURL("https://plex.local:443")?.port == 443)
        for address in ["https://plex.tv", "https://fd-control.example", "http://192-168-1-10.example.plex.direct",
                        "https://203-0-113-5.example.plex.direct", "http://192.168.1.10/?X-Plex-Token=token",
                        "http://192.168.1.10@plex.tv", "http://192.168.1000.10", "file:///tmp/plex"] {
            #expect(PlexAPI.localURL(address) == nil)
        }
    }

    @Test func readsLibrariesResumeAndSelectedPlayer() async throws {
        let api = mockAPI { request in
            switch request.url?.path {
            case "/library/sections":
                return (200, #"{"MediaContainer":{"Directory":[{"key":"1","title":"Movies","type":"movie"},{"key":"2","title":"Music","type":"artist"}]}}"#)
            case "/hubs/continueWatching":
                return (200, #"{"MediaContainer":{"Hub":[{"Metadata":[{"ratingKey":"42","type":"episode","title":"Episode","grandparentRatingKey":9,"grandparentTitle":"Series","viewOffset":12000,"duration":24000,"parentIndex":2,"index":3}]}]}}"#)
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
        let item = try #require(try await api.resume(user: "").first)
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
        let api = mockAPI { request in
            await calls.append(request)
            switch request.url?.path {
            case "/playQueues": return (200, #"{"MediaContainer":{"playQueueID":123,"playQueueSelectedMetadataItemID":42}}"#)
            case "/security/token": return (200, #"{"MediaContainer":{"token":"short-lived"}}"#)
            case "/player/playback/playMedia": return (200, #"<Response code="200"/>"#)
            default: return (404, "")
            }
        }
        try await api.play(["42"], on: "bedroom", command: .now, startTicks: 120_000_000)
        let all = await calls.requests
        #expect(all.map { $0.url?.path } == ["/playQueues", "/security/token", "/player/playback/playMedia"])
        #expect(all.map(\.httpMethod) == ["POST", "POST", "GET"])
        #expect(all.allSatisfy { $0.url?.host() == "192.168.1.10" })
        let sent = try #require(all.last)
        let url = try #require(sent.url)
        let params = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(sent.value(forHTTPHeaderField: "X-Plex-Target-Client-Identifier") == "bedroom")
        #expect(params.first { $0.name == "token" }?.value == "short-lived")
        #expect(params.first { $0.name == "offset" }?.value == "12000")
        #expect(sent.url?.absoluteString.contains("setup-token") == false)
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

    @Test func stalePlexPlayerIsDistinctFromARejectedServerToken() async throws {
        let api = mockAPI { _ in (404, "") }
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

    private func mockAPI(_ reply: @escaping @Sendable (URLRequest) async -> (Int, String)) -> PlexAPI {
        PlexAPI(baseURL: URL(string: "http://192.168.1.10:32400")!, deviceID: "controller", token: "setup-token",
                serverID: "server-id", transport: { request in
            let (status, body) = await reply(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        })
    }

    private actor RequestLog {
        var requests: [URLRequest] = []
        func append(_ request: URLRequest) { requests.append(request) }
    }
}
