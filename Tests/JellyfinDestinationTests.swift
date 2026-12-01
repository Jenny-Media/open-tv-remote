import Foundation
import Testing
@testable import JoystickCore

@Suite("Jellyfin playback destinations")
struct JellyfinDestinationTests {
    let livingRoom = "192.0.2.10"
    let bedroom = "192.0.2.20"

    private func client(_ id: String, host: String, device: String? = nil, playing: Bool = false) -> JellyfinSession {
        let movie = JellyfinItem(id: "movie", name: "Movie", type: "Movie", collectionType: nil,
                                 seriesName: nil, seriesID: nil, seasonNumber: nil, episodeNumber: nil, year: nil,
                                 overview: nil, runTimeTicks: nil, imageTags: nil, userData: nil)
        return JellyfinSession(id: id, deviceID: device, deviceName: id, client: nil, remoteEndPoint: host,
                               remoteControl: true, nowPlaying: playing ? movie : nil, playState: nil)
    }

    @Test func automaticSelectionNeverAdoptsAnotherRoomsOnlyClient() {
        let onlySession = client("Bedroom", host: bedroom)
        let selectedTV = JellyfinDestination(tvHost: livingRoom, selectedClient: nil)
        #expect(selectedTV.session(in: [onlySession]) == nil)
        #expect(selectedTV.shouldOpenApp(for: nil))

        let noTV = JellyfinDestination(tvHost: nil, selectedClient: nil)
        #expect(noTV.session(in: [onlySession]) == nil)
        #expect(!noTV.shouldOpenApp(for: nil))
    }

    @Test func chosenRoomWinsAndNeverOpensTheOtherTV() {
        let local = client("Living Room", host: livingRoom, playing: true)
        let chosen = client("Bedroom", host: bedroom, device: "bedroom-client")
        let target = JellyfinDestination(tvHost: livingRoom, selectedClient: chosen.destinationID)
        #expect(target.session(in: [local, chosen]) == chosen)
        #expect(!target.shouldOpenApp(for: chosen))
        #expect(target.session(in: [local]) == nil)
        #expect(!target.shouldOpenApp(for: nil))
        let renewed = client("Bedroom new session", host: bedroom, device: "bedroom-client")
        #expect(target.session(in: [local, renewed]) == renewed)
    }

    @Test func explicitSessionWorksWithoutATVOrPersistentClientID() {
        let chosen = client("Browser", host: bedroom)
        let target = JellyfinDestination(tvHost: nil, selectedClient: chosen.destinationID)
        #expect(target.session(in: [chosen]) == chosen)
        #expect(!target.shouldOpenApp(for: chosen))
    }

    @Test func sameRoomOpensOnlyWhenIdleAndPrefersThePlayingSession() {
        let idle = client("Idle", host: livingRoom)
        let playing = client("Playing", host: "::ffff:" + livingRoom, playing: true)
        let auto = JellyfinDestination(tvHost: livingRoom, selectedClient: nil)
        #expect(auto.session(in: [idle, playing]) == playing)
        #expect(auto.shouldOpenApp(for: idle))
        #expect(!auto.shouldOpenApp(for: playing))
        let explicit = JellyfinDestination(tvHost: livingRoom, selectedClient: idle.destinationID)
        #expect(explicit.session(in: [idle, playing]) == idle)
        #expect(explicit.shouldOpenApp(for: idle))
    }
}
