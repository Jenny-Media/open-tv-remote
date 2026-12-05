import Foundation
import Testing
@testable import JoystickCore

@Suite("Jellyfin playback destinations")
struct JellyfinDestinationTests {
    let livingRoom = "192.0.2.10"
    let bedroom = "192.0.2.20"

    private func client(_ id: String, host: String, device: String? = nil, playing: Bool = false) -> WatchPlayer {
        let movie = WatchItem(id: "movie", name: "Movie", type: "Movie", collectionType: nil,
                                 seriesName: nil, seriesID: nil, seasonNumber: nil, episodeNumber: nil, year: nil,
                                 overview: nil, runTimeTicks: nil, imageTags: nil, userData: nil)
        return WatchPlayer(id: id, deviceID: device, deviceName: id, client: nil, remoteEndPoint: host,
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

    @Test func selectedTVGuidanceFollowsThePlaybackDestination() {
        let automatic = JellyfinDestination(tvHost: livingRoom, selectedClient: nil)
        let local = JellyfinDestination(tvHost: livingRoom, selectedClient: "device:living", selectedOnTV: true)
        let remote = JellyfinDestination(tvHost: livingRoom, selectedClient: "device:bedroom")
        let noTV = JellyfinDestination(tvHost: nil, selectedClient: nil)

        #expect(automatic.targetsSelectedTV)
        #expect(local.targetsSelectedTV)
        #expect(!remote.targetsSelectedTV)
        #expect(!noTV.targetsSelectedTV)

        let roku = String(localized: "Couldn't start playback on Roku. Open Jellyfin on your Roku and choose the video there.")
        let noPlayer = String(localized: "No Jellyfin player is available. Open Jellyfin on the device you want to use and make sure you're signed in.")
        let choose = String(localized: "Choose a Jellyfin player on the Watch tab.")
        let lookupFailed = String(localized: "Couldn't check for Jellyfin players. Check your server connection and try again.")
        #expect(automatic.unavailablePlayerMessage(on: .roku, refreshed: true, hasOtherPlayers: false) == roku)
        #expect(local.unavailablePlayerMessage(on: .roku, refreshed: true, hasOtherPlayers: false) == roku)
        #expect(local.unavailablePlayerMessage(on: .roku, refreshed: true, hasOtherPlayers: true) == roku + " " + choose)
        #expect(remote.unavailablePlayerMessage(on: .roku, refreshed: true, hasOtherPlayers: true) == choose)
        #expect(automatic.unavailablePlayerMessage(on: .lg, refreshed: true, hasOtherPlayers: false) == noPlayer)
        #expect(noTV.unavailablePlayerMessage(on: nil, refreshed: true, hasOtherPlayers: true) == choose)
        #expect(local.unavailablePlayerMessage(on: .roku, refreshed: false, hasOtherPlayers: true) == lookupFailed)
        #expect(automatic.unavailablePlayerMessage(on: .lg, refreshed: false, hasOtherPlayers: false) == lookupFailed)
    }

    @Test func staleRokuSessionUsesPlaybackGuidance() {
        let stale = client("Roku", host: livingRoom)
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom, selectedClient: nil))
        attempt.record(JellyfinAPI.Failure.status(404), for: stale, at: .now)
        let roku = String(localized: "Couldn't start playback on Roku. Open Jellyfin on your Roku and choose the video there.")
        #expect(attempt.failureMessage(on: .roku, sessions: [stale], refreshed: true) == roku)
        #expect(attempt.failureMessage(on: .roku, sessions: [stale], refreshed: false) == roku)
    }

    @Test func rokuJellyfinUsesOnlyAdvertisedPlayers() {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let alternative = client("Bedroom", host: bedroom, device: "bedroom")
        let idleRokuPlayer = client("Roku player", host: livingRoom, device: "roku")
        let auto = JellyfinDestination(tvHost: roku.host, selectedClient: nil)
        let explicitLocal = JellyfinDestination(tvHost: roku.host, selectedClient: idleRokuPlayer.destinationID,
                                                selectedOnTV: true)
        let explicitRemote = JellyfinDestination(tvHost: roku.host, selectedClient: alternative.destinationID)
        let rejectLaunch: (TVDevice) -> Bool? = { _ in Issue.record("Opened Jellyfin on Roku during playback"); return true }

        for destination in [auto, explicitLocal] {
            let missing = destination.session(in: [alternative])
            #expect(destination.needsManualRokuPlayback(on: .roku, session: missing))
            #expect(destination.prepare(for: missing, on: roku, openApp: rejectLaunch) == .needsSession)
            let compatible = destination.session(in: [alternative, idleRokuPlayer])
            #expect(compatible == idleRokuPlayer)
            #expect(!destination.needsManualRokuPlayback(on: .roku, session: compatible))
            #expect(destination.prepare(for: compatible, on: roku, openApp: rejectLaunch) == .ready)
        }
        let remote = explicitRemote.session(in: [alternative])
        #expect(remote == alternative)
        #expect(!explicitRemote.needsManualRokuPlayback(on: .roku, session: remote))
        #expect(explicitRemote.prepare(for: remote, on: roku, openApp: rejectLaunch) == .ready)
        #expect(auto.prepare(for: nil, on: roku, provider: .plex) { _ in true } == .openingApp)
    }

    @Test func rejectedRetryKeepsUnconfirmedPlaybackGuidance() {
        let player = client("Roku", host: livingRoom)
        let start = ContinuousClock.now
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom, selectedClient: nil))
        attempt.record(nil, for: player, at: start)
        attempt.record(JellyfinAPI.Failure.status(404), for: player, at: start + .seconds(9))
        let unconfirmed = String(localized: "Couldn't confirm playback. Check your selected Jellyfin player before trying again.")
        #expect(attempt.failureMessage(on: .roku, sessions: [player], refreshed: true) == unconfirmed)
    }

    @Test func otherPlaybackErrorsKeepTheirOwnMessage() {
        let player = client("Roku", host: livingRoom)
        let failure = JellyfinAPI.Failure.status(401)
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom, selectedClient: nil))
        attempt.record(failure, for: player, at: .now)
        #expect(attempt.failureMessage(on: .roku, sessions: [player], refreshed: true) == failure.localizedDescription)
    }

    @Test func missingAutomaticSessionRetriesOnlyOnTheSelectedTV() {
        let stale = client("Expired", host: livingRoom)
        let replaced = client("New", host: livingRoom, playing: true)
        let elsewhere = client("Bedroom", host: bedroom, playing: true)
        let start = ContinuousClock.now
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom, selectedClient: nil))
        let playing: (WatchItem) -> Bool = { $0.id == "movie" }
        #expect(attempt.next(in: [elsewhere, stale], refreshed: true, at: start, playing: playing) == .send(stale))
        attempt.record(JellyfinAPI.Failure.status(404), for: stale, at: start)

        let poll = start + .seconds(2)
        #expect(attempt.next(in: [stale, elsewhere], refreshed: true, at: poll, playing: playing) == .wait)
        let sessions = [stale, elsewhere, replaced]
        #expect(attempt.next(in: sessions, refreshed: false, at: poll, playing: playing) == .wait)
        // Even a matching NowPlayingItem cannot confirm a POST rejected by the server.
        #expect(attempt.next(in: sessions, refreshed: true, at: poll, playing: playing) == .send(replaced))
        attempt.record(nil, for: replaced, at: poll)
        #expect(attempt.next(in: sessions, refreshed: true, at: poll, playing: playing) == .confirmed)
    }

    @Test func missingExplicitSessionWaitsForTheChosenClient() {
        let stale = client("Expired", host: bedroom, device: "chosen")
        let other = client("Living room", host: livingRoom)
        let renewed = client("New", host: bedroom, device: "chosen")
        let start = ContinuousClock.now
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom, selectedClient: stale.destinationID))
        #expect(attempt.next(in: [other, stale], refreshed: true, at: start) { _ in false } == .send(stale))
        attempt.record(JellyfinAPI.Failure.status(404), for: stale, at: start)
        #expect(attempt.next(in: [stale, other], refreshed: true, at: start) { _ in false } == .wait)
        #expect(attempt.next(in: [stale, other, renewed], refreshed: true, at: start) { _ in false } == .send(renewed))
    }

    @Test(arguments: [false, true])
    func sameSessionIDGetsOneRetryAfterDisappearingAndReturning(explicit: Bool) {
        let player = client("Stable session", host: explicit ? bedroom : livingRoom, device: "chosen")
        let other = client("Other player", host: explicit ? livingRoom : bedroom)
        let sessions = [other, player]
        let start = ContinuousClock.now
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom,
            selectedClient: explicit ? player.destinationID : nil))

        #expect(attempt.next(in: sessions, refreshed: true, at: start) { _ in false } == .send(player))
        attempt.record(JellyfinAPI.Failure.status(404), for: player, at: start)
        #expect(attempt.next(in: [other], refreshed: false, at: start) { _ in false } == .wait)
        #expect(attempt.next(in: sessions, refreshed: true, at: start) { _ in false } == .wait)
        #expect(attempt.next(in: [other], refreshed: true, at: start) { _ in false } == .wait)
        #expect(attempt.next(in: sessions, refreshed: false, at: start) { _ in false } == .wait)
        #expect(attempt.next(in: sessions, refreshed: true, at: start) { _ in false } == .send(player))

        attempt.record(JellyfinAPI.Failure.status(404), for: player, at: start)
        #expect(attempt.next(in: [other], refreshed: true, at: start) { _ in false } == .wait)
        #expect(attempt.next(in: sessions, refreshed: true, at: start) { _ in false } == .wait)
    }

    @Test(arguments: [nil, .unreachable, .status(500)] as [JellyfinAPI.Failure?])
    func possibleDeliveryKeepsTheClientAndResendInterval(_ response: JellyfinAPI.Failure?) {
        let first = client("Original", host: livingRoom, device: "player")
        let other = client("Other", host: livingRoom, playing: true)
        let elsewhere = client("Moved", host: bedroom, device: "player")
        let renewed = client("Renewed", host: livingRoom, device: "player")
        let start = ContinuousClock.now
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom, selectedClient: nil))
        attempt.record(response, for: first, at: start)
        #expect(attempt.next(in: [other, first], refreshed: true, at: start + .seconds(2)) { _ in true } == .wait)
        let later = start + .seconds(9)
        #expect(attempt.next(in: [other, elsewhere], refreshed: true, at: later) { _ in true } == .wait)
        #expect(attempt.next(in: [other, first], refreshed: true, at: later) { _ in true } == .send(first))
        attempt.record(JellyfinAPI.Failure.status(404), for: first, at: later)
        #expect(attempt.next(in: [first, other], refreshed: true, at: later) { _ in true } == .wait)
        #expect(attempt.next(in: [first, other, renewed], refreshed: true, at: later) { _ in true } == .send(renewed))
    }

    @Test func plexReopenAllowsOneRetryForAPlayerThatNeverDisappears() {
        let player = client("Plex", host: livingRoom)
        let now = ContinuousClock.now
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom, selectedClient: nil))

        attempt.record(PlexAPI.Failure.playerUnavailable, for: player, at: now)
        #expect(attempt.awaitsDisappearance(of: player.id))
        #expect(attempt.next(in: [player], refreshed: true, at: now) { _ in false } == .wait)

        attempt.allowRetryAfterReopen(for: player.id)
        #expect(attempt.next(in: [player], refreshed: false, at: now) { _ in false } == .wait)
        #expect(attempt.next(in: [player], refreshed: true, at: now) { _ in false } == .send(player))

        attempt.record(PlexAPI.Failure.playerUnavailable, for: player, at: now)
        attempt.allowRetryAfterReopen(for: player.id)
        #expect(attempt.next(in: [player], refreshed: true, at: now) { _ in false } == .wait)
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

    @Test func previouslyChosenTVCanOpenAfterItsSessionExpires() {
        let tv = TVDevice(name: "Living Room", brand: .lg, host: livingRoom)
        let prior = client("Old", host: livingRoom, device: "webos")
        let chosen = JellyfinDestination(tvHost: tv.host, selectedClient: prior.destinationID, selectedOnTV: true)
        #expect(chosen.prepare(for: nil, on: tv) { $0.id == tv.id } == .openingApp)
        #expect(chosen.prepare(for: nil, on: tv) { _ in false } == .couldNotOpen(tv.name, needsPairing: true))
        var pairedTV = tv
        pairedTV.token = "test-token"
        #expect(chosen.prepare(for: nil, on: pairedTV) { _ in false } == .couldNotOpen(tv.name, needsPairing: false))
        let other = client("Browser", host: livingRoom, device: "other")
        #expect(chosen.session(in: [other]) == nil)
        let reopened = client("New", host: livingRoom, device: "webos")
        #expect(chosen.session(in: [other, reopened]) == reopened)

        let remote = JellyfinDestination(tvHost: tv.host, selectedClient: prior.destinationID)
        #expect(remote.prepare(for: nil, on: tv) { _ in Issue.record("Opened another TV"); return true } == .needsSession)
    }

    @Test func idleAdvertisedPlayerWorksWhenNativeLaunchIsUnavailable() {
        let tv = TVDevice(name: "Living Room", brand: .lg, host: livingRoom)
        let idle = client("Living Room", host: livingRoom, device: "webos")
        let chosen = JellyfinDestination(tvHost: tv.host, selectedClient: idle.destinationID, selectedOnTV: true)
        #expect(chosen.prepare(for: idle, on: tv) { _ in false } == .ready)
        #expect(chosen.prepare(for: idle, on: tv) { _ in nil } == .ready)
        let elsewhere = client("Living Room", host: bedroom, device: "webos")
        #expect(chosen.prepare(for: elsewhere, on: tv) { _ in Issue.record("Opened another TV"); return true } == .ready)
    }

    @Test func explicitChoicesSurviveRelaunchRelocationAndForgetAcrossAccounts() {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let tv = TVDevice(name: "Living Room", brand: .lg, host: livingRoom)
        let newID = "lg@192.0.2.30"
        let local = JellyfinTargetPreferences.Choice(clientID: "device:local", onSelectedTV: true)
        let remote = JellyfinTargetPreferences.Choice(clientID: "device:remote", onSelectedTV: false)
        var prefs = JellyfinTargetPreferences(defaults: defaults)
        prefs["server", "a", tv.id] = remote
        prefs["server", "b", tv.id] = local
        prefs["second", "a", tv.id] = local
        prefs["server", "a", nil] = local
        prefs["server", "a", "unrelated"] = remote
        prefs["stale", "a", newID] = remote
        prefs.save(to: defaults)

        prefs = JellyfinTargetPreferences(defaults: defaults)
        prefs.reconcileTVs(TVDeviceChanges(removed: [tv.id], moves: [tv.id: newID]))
        #expect(prefs["server", "a", newID] == remote)
        #expect(prefs["server", "b", newID] == local)
        #expect(prefs["second", "a", newID] == local)
        #expect(prefs["stale", "a", newID] == nil)
        #expect(prefs["server", "a", tv.id] == nil)
        prefs.reconcileTVs(TVDeviceChanges(removed: [newID]))
        prefs.save(to: defaults)
        let restored = JellyfinTargetPreferences(defaults: defaults)
        #expect(restored["server", "a", newID] == nil)
        #expect(restored["server", "b", newID] == nil)
        #expect(restored["second", "a", newID] == nil)
        #expect(restored["server", "a", nil] == local)
        #expect(restored["server", "a", "unrelated"] == remote)
    }

    @Test @MainActor func cloudMovesAnUnselectedTVAndRemovesAForgottenTV() {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let selected = TVDevice(name: "Living Room", brand: .lg, host: livingRoom)
        let other = TVDevice(name: "Bedroom", brand: .roku, host: bedroom,
                             rokuIdentity: .init(serialNumber: "BEDROOM", deviceID: nil))
        let forgotten = TVDevice(name: "Den", brand: .androidTV, host: "192.0.2.35")
        var moved = other
        moved.host = "192.0.2.30"
        let local = [selected, other, forgotten]
        let choice = JellyfinTargetPreferences.Choice(clientID: "device:chosen", onSelectedTV: false)
        var prefs = JellyfinTargetPreferences(defaults: defaults)
        prefs["server", "user", other.id] = choice
        prefs["server", "user", forgotten.id] = choice
        _ = TVDeviceSync.merge([selected, moved], preserving: local, modes: RemoteModePreferences(defaults: defaults)) {
            prefs.reconcileTVs($0)
        }
        #expect(prefs["server", "user", moved.id] == choice)
        #expect(prefs["server", "user", other.id] == nil)
        #expect(prefs["server", "user", forgotten.id] == nil)
        #expect(prefs["server", "user", selected.id] == nil)
    }

    @Test @MainActor func hardwareSwapsAndReplacementsReconcileEveryPlayerChoice() {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let modes = RemoteModePreferences(defaults: defaults)
        let a = TVDevice(name: "Samsung TV", brand: .samsung, host: livingRoom, macAddress: "02:00:00:00:00:01")
        let b = TVDevice(name: a.name, brand: a.brand, host: bedroom, macAddress: "02:00:00:00:00:02")
        var newA = a
        newA.host = b.host
        var newB = b
        newB.host = a.host
        let aPlayer = JellyfinTargetPreferences.Choice(clientID: "device:a", onSelectedTV: true)
        let bPlayer = JellyfinTargetPreferences.Choice(clientID: "device:b", onSelectedTV: false)
        for discovery in [false, true] {
            var prefs = JellyfinTargetPreferences(defaults: defaults)
            prefs["server", "user", a.id] = aPlayer
            prefs["server", "user", b.id] = bPlayer
            let shared = [newA, newB]
            if discovery {
                _ = TVDeviceSync.recover(a, at: newA, saved: [a, b], discovered: shared, modes: modes) {
                    prefs.reconcileTVs($0)
                }
            } else {
                _ = TVDeviceSync.merge(shared, preserving: [a, b], modes: modes) { prefs.reconcileTVs($0) }
            }
            #expect(prefs["server", "user", newA.id] == aPlayer)
            #expect(prefs["server", "user", newB.id] == bPlayer)
            var replacement = newA
            replacement.macAddress = "02:00:00:00:00:03"
            _ = TVDeviceSync.merge([replacement, newB], preserving: shared, modes: modes) { prefs.reconcileTVs($0) }
            #expect(prefs["server", "user", replacement.id] == nil)
            #expect(prefs["server", "user", newB.id] == bPlayer)
        }
    }

    @Test @MainActor func verifiedDuplicateConsolidationKeepsChoicesForBothAccounts() {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = TVDevice(name: "Samsung TV", brand: .samsung, host: livingRoom, token: "paired", macAddress: "02:00:00:00:00:01")
        var duplicate = a.withoutCredentials
        duplicate.host = bedroom
        let oldChoice = JellyfinTargetPreferences.Choice(clientID: "device:a", onSelectedTV: true)
        let newChoice = JellyfinTargetPreferences.Choice(clientID: "device:b", onSelectedTV: false)
        var prefs = JellyfinTargetPreferences(defaults: defaults)
        prefs["server", "account1", a.id] = oldChoice
        prefs["server", "account1", duplicate.id] = newChoice
        prefs["server", "account2", duplicate.id] = newChoice
        _ = TVDeviceSync.merge([duplicate], preserving: [a, duplicate], modes: RemoteModePreferences(defaults: defaults)) {
            prefs.reconcileTVs($0)
        }
        #expect(prefs["server", "account1", duplicate.id] == oldChoice)
        #expect(prefs["server", "account2", duplicate.id] == newChoice)
        #expect(prefs["server", "account1", a.id] == nil)
    }

    @Test func oldExplicitChoicesLearnTheirLocationOnlyFromTheirOwnClient() {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = "https://example.invalid/jellyfin"
        let tv = TVDevice(name: "Living Room", brand: .lg, host: livingRoom)
        let local = client("Live", host: livingRoom, device: "player")
        defaults.set([server + "/account/" + tv.id: local.destinationID], forKey: "jellyfin.explicitTargets.v2")
        defaults.set([tv.id: "inferred"], forKey: "jellyfin.targets.v1")
        var prefs = JellyfinTargetPreferences(defaults: defaults)
        #expect(prefs[server, "account", tv.id]?.clientID == local.destinationID)
        #expect(prefs[server, "account", tv.id]?.onSelectedTV == nil)
        prefs.observe([local], server: server, user: "other")
        prefs.observe([client("Other", host: livingRoom)], server: server, user: "account")
        #expect(prefs[server, "account", tv.id]?.onSelectedTV == nil)
        prefs.observe([local], server: server, user: "account")
        #expect(prefs[server, "account", tv.id]?.onSelectedTV == true)
        let moved = TVDevice(name: tv.name, brand: tv.brand, host: "192.0.2.30")
        prefs.reconcileTVs(TVDeviceChanges(moves: [tv.id: moved.id]))
        prefs.observe([local], server: server, user: "account") // Old address remains listed until expiry.
        prefs.observe([], server: server, user: "account")
        let saved = prefs[server, "account", moved.id]
        let restored = JellyfinDestination(tvHost: moved.host, selectedClient: saved?.clientID, selectedOnTV: saved?.onSelectedTV == true)
        #expect(saved?.clientID == local.destinationID)
        #expect(restored.prepare(for: nil, on: moved) { $0.id == moved.id } == .openingApp)
        prefs[server, "account", moved.id] = nil
        prefs.save(to: defaults)
        let cleared = JellyfinTargetPreferences(defaults: defaults)
        #expect(cleared[server, "account", moved.id] == nil)
        #expect(cleared[server, "account", tv.id] == nil)
    }
}
