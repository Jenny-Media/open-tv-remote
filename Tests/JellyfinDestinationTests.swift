import Foundation
import Testing
@testable import JoystickCore

@Suite("Jellyfin playback destinations")
struct JellyfinDestinationTests {
    let livingRoom = "192.0.2.10"
    let bedroom = "192.0.2.20"

    @Test(arguments: [true, false])
    func explicitRokuOpenBlocksNativeLaunchAndRespectsLastKnownItemDestination(isLocal: Bool) {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: "device:chosen",
                                              selectedOnTV: !isLocal)
        let unlocated = client("Chosen", host: "", device: "chosen")
        var playback = RokuPlayback(tv: roku, lastKnownOnTV: isLocal)
        #expect(playback.canOpenNativeApp)
        playback.supersede(on: roku, destination: destination, sessions: [unlocated])
        #expect(!playback.canOpenNativeApp)
        #expect(playback.canDispatch == !isLocal)
    }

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

    @Test func ambiguousLegacyJellyfinListingKeepsTheSavedExternalChoice() throws {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let local = client("Local", host: livingRoom, device: "chosen")
        let external = client("External", host: bedroom, device: "chosen")
        var preferences = JellyfinTargetPreferences(defaults: defaults)
        let legacyChoice = JellyfinTargetPreferences.Choice(clientID: external.destinationID, onSelectedTV: false)
        preferences["server", "user", roku.id] = legacyChoice
        let unlocated = client(local.id, host: "", device: local.deviceID)
        preferences.observe([local], server: "server", user: "user")
        #expect(preferences["server", "user", roku.id] == legacyChoice)
        preferences.observe([unlocated], server: "server", user: "user")
        #expect(preferences["server", "user", roku.id] == legacyChoice)
        preferences.observe([local, external], server: "server", user: "user")
        #expect(preferences["server", "user", roku.id]?.onSelectedTV == false)
        #expect(preferences["server", "user", roku.id]?.sessionID == external.id)
        preferences.save(to: defaults)
        let saved = JellyfinTargetPreferences(defaults: defaults)["server", "user", roku.id]
        #expect(saved?.verifiedExternalEndpoint == bedroom)
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: external.destinationID,
                                              requiresLocalSessionForLocalChoice: true)
        #expect(destination.session(in: [local]) == nil)
        #expect(destination.session(in: [unlocated]) == nil)
        #expect(destination.session(in: [local, external]) == external)
        #expect(destination.session(in: [external, local]) == external)
        let anotherExternal = client("Another", host: "192.0.2.30", device: external.deviceID)
        #expect(destination.session(in: [local, external, anotherExternal]) == nil)
        preferences.observe([local], server: "server", user: "user")
        #expect(preferences["server", "user", roku.id]?.sessionID == external.id)
        #expect(preferences["server", "user", roku.id]?.onSelectedTV == false)

        preferences["server", "user", roku.id] = .init(clientID: local.destinationID, onSelectedTV: false,
                                                        sessionID: local.id)
        preferences.observe([local], server: "server", user: "user")
        #expect(preferences["server", "user", roku.id]?.onSelectedTV == true)
    }

    @Test func addresslessDispatchUsesSavedLocalChoiceOnlyForRejection() {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let unlocated = client("Chosen", host: "", device: "chosen")
        let moved = client(unlocated.id, host: bedroom, device: unlocated.deviceID)
        var playback = RokuPlayback(tv: roku)
        playback.markDispatched(to: unlocated)
        #expect(playback.dispatchedLocalBinding == nil)

        playback.markDispatched(to: unlocated, savedLocalSelection: true)
        #expect(WatchSessionBinding(unlocated).endpoint == nil)
        #expect(playback.dispatchedLocalBinding?.matches(unlocated) == true)
        #expect(playback.dispatchedLocalBinding?.matches(moved) == false)

        playback.markDispatched(to: moved, savedLocalSelection: true)
        #expect(playback.dispatchedLocalBinding == nil)
    }

    @Test(arguments: [true, false])
    func exactChoiceRemembersCoListedSessionsAcrossReload(onSelectedTV: Bool) throws {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let host = onSelectedTV ? livingRoom : bedroom
        let chosen = client("Chosen", host: host, device: "shared")
        let sibling = client("Other player", host: host, device: "shared")
        let renewal = client("Renewed", host: host, device: "shared")
        var preferences = JellyfinTargetPreferences(defaults: defaults)
        preferences["server", "user", roku.id] = .init(
            clientID: chosen.destinationID, onSelectedTV: onSelectedTV, sessionID: chosen.id,
            verifiedExternalEndpoint: onSelectedTV ? nil : host, coListedSessionIDs: [sibling.id])
        preferences.save(to: defaults)

        let saved = try #require(JellyfinTargetPreferences(defaults: defaults)["server", "user", roku.id])
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: saved.clientID,
                                              selectedOnTV: saved.onSelectedTV, requiresLocalSessionForLocalChoice: true,
                                              selectedSessionID: saved.sessionID, distinctSessionIDs: saved.coListedSessionIDs ?? [],
                                              verifiedExternalEndpoint: saved.verifiedExternalEndpoint)
        #expect(destination.session(in: [sibling]) == nil)
        #expect(destination.session(in: [renewal, sibling]) == renewal)
    }

    @Test func rokuLaunchSupersedesPlaybackBoundToItsNewAddress() throws {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let moved = TVDevice(name: saved.name, brand: .roku, host: bedroom)
        let local = client("Roku Plex", host: moved.host, device: "chosen")
        let alternate = client("Roku Plex", host: "192.0.2.30", device: "chosen")
        var preferences = JellyfinTargetPreferences(defaults: defaults, provider: .plex)
        preferences["server", "user", saved.id] = .init(clientID: local.destinationID, onSelectedTV: local.isAt(saved.host))
        preferences.reconcileTVs(TVDeviceChanges(removed: [saved.id], moves: [saved.id: moved.id]))
        preferences.observe([local], server: "server", user: "user")
        let choice = try #require(preferences["server", "user", moved.id])
        let destination = JellyfinDestination(tvHost: moved.host, selectedClient: choice.clientID,
                                             selectedOnTV: choice.onSelectedTV == true)

        var playback = RokuPlayback(tv: moved)
        #expect(!destination.targetsSelectedTV)
        #expect(playback.targets(moved, destination: destination, sessions: [local]))
        #expect(!playback.targets(moved, destination: destination, sessions: [alternate]))
        playback.bind(to: local)
        #expect(playback.targets(moved, destination: destination, sessions: []))
        #expect(!playback.targets(saved, destination: destination, sessions: []))
        playback.bind(to: alternate)
        #expect(!playback.targets(moved, destination: destination, sessions: [alternate]))
    }

    @Test func rokuLaunchRevokesAnUnlocatedPlayWhenItsPlayerResolvesToThatRoku() {
        let tv = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let local = client("Roku Plex", host: livingRoom, device: "chosen")
        let alternate = client("Bedroom Plex", host: bedroom, device: "chosen")
        let destination = JellyfinDestination(tvHost: tv.host, selectedClient: local.destinationID)
        var pending = RokuPlayback(tv: tv)
        pending.supersede(on: tv, destination: destination, sessions: [])
        #expect(!pending.canDispatch)
        #expect(!pending.shouldCancelUnsent)

        var fromListing = pending
        fromListing.observe(destination: destination, sessions: [local])
        #expect(fromListing.shouldCancelUnsent)

        var fromBinding = pending
        fromBinding.bind(to: local)
        #expect(fromBinding.shouldCancelUnsent)

        pending.observe(destination: destination, sessions: [alternate])
        pending.bind(to: alternate)
        #expect(pending.canDispatch)
        pending.didDispatch = true
        let nowLocal = client(alternate.id, host: tv.host, device: alternate.deviceID)
        pending.observe(destination: destination, sessions: [nowLocal])
        #expect(!pending.canDispatch)
        #expect(!pending.shouldCancelUnsent)

        var newPlay = RokuPlayback(tv: tv)
        newPlay.bind(to: local)
        #expect(newPlay.canDispatch)
    }

    @Test func rokuOpenRevokesTheBoundLocalSessionEvenWhenAnAlternateIsListedFirst() {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let local = client("Local", host: roku.host, device: "chosen")
        let alternate = client("Alternate", host: bedroom, device: "chosen")
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: local.destinationID)
        var playback = RokuPlayback(tv: roku)
        playback.bind(to: local)
        playback.supersede(on: roku, destination: destination, sessions: [alternate, local])
        #expect(!playback.canDispatch)
        #expect(playback.shouldCancelUnsent)
    }

    @Test(arguments: [WatchProvider.plex, .jellyfin])
    func rokuOpenChecksTheLatestAddressOfTheSameReceiver(provider: WatchProvider) {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let external = client("External", host: bedroom, device: "external")
        let reconnected = client(external.id, host: "192.0.2.30", device: external.deviceID)
        let other = client("Other", host: bedroom, device: external.deviceID)
        let unlocated = client(external.id, host: "", device: external.deviceID)
        let nowLocal = client(external.id, host: roku.host, device: external.deviceID)
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: external.destinationID)
        var playback = RokuPlayback(tv: roku, provider: provider)
        playback.bind(to: external)
        playback.supersede(on: roku, destination: destination, sessions: [reconnected])
        #expect(playback.canDispatch == (provider == .plex))
        playback.observe(destination: destination, sessions: [other, unlocated])
        #expect(!playback.canDispatch)
        playback.observe(destination: destination, sessions: [nowLocal])
        #expect(playback.shouldCancelUnsent)
    }

    @Test func rokuDeliveryCanConfirmAfterARejectedRetryButCannotReplayOnAnotherBinding() {
        let local = client("Local", host: livingRoom, device: "chosen", playing: true)
        let alternate = client("Alternate", host: bedroom, device: "chosen", playing: true)
        let sameIDElsewhere = client(local.id, host: bedroom, device: "chosen", playing: true)
        let sameIDUnlocated = client(local.id, host: "", device: "chosen", playing: true)
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: local.destinationID)
        var playback = JellyfinPlaybackAttempt(destination: destination, keepsSessionBinding: true)
        let start = ContinuousClock.now
        playback.record(nil, for: local, at: start)
        let retryTime = start + .seconds(9)
        #expect(playback.next(in: [alternate, sameIDElsewhere, sameIDUnlocated],
                              refreshed: true, at: retryTime) { _ in true } == .wait)
        playback.record(JellyfinAPI.Failure.status(404), for: local, at: retryTime)
        #expect(playback.next(in: [], refreshed: true, at: retryTime, canDispatch: false,
                              confirmingIn: [local]) { _ in true } == .confirmed)
    }

    @Test func unresolvedExactPlayerCannotInheritItsFallbacksPermissionAfterRokuOpen() {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let exact = client("Chosen", host: "", device: "chosen")
        let fallback = client("Alternate session", host: bedroom, device: "chosen")
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: exact.destinationID,
                                              requiresLocalSessionForLocalChoice: true, selectedSessionID: exact.id,
                                              verifiedExternalEndpoint: bedroom)
        var playback = RokuPlayback(tv: roku)
        playback.supersede(on: roku, destination: destination, sessions: [fallback])
        #expect(playback.canDispatch)
        playback.observe(destination: destination, sessions: [exact])
        playback.bind(to: exact)
        #expect(!playback.canDispatch)
    }

    @Test func unlocatedJellyfinDeliveryCanConfirmButCannotRetry() {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let unlocated = client("Chosen", host: "", device: "chosen")
        let reappeared = client(unlocated.id, host: bedroom, device: unlocated.deviceID)
        let playing = client(unlocated.id, host: bedroom, device: unlocated.deviceID, playing: true)
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: unlocated.destinationID,
                                              requiresLocalSessionForLocalChoice: true, selectedSessionID: unlocated.id)
        let start = ContinuousClock.now
        let afterRetryInterval = start + .seconds(10)
        var attempt = JellyfinPlaybackAttempt(destination: destination, keepsSessionBinding: true)
        attempt.record(nil, for: unlocated, at: start)
        #expect(attempt.next(in: [reappeared], refreshed: true, at: afterRetryInterval) { _ in true } == .wait)
        #expect(attempt.next(in: [playing], refreshed: true, at: afterRetryInterval) { _ in true } == .confirmed)

        var playback = RokuPlayback(tv: roku)
        playback.bind(to: unlocated)
        playback.markDispatched(to: unlocated)
        playback.observe(destination: destination, sessions: [], trackDeliveryContinuity: true)
        playback.observe(destination: destination, sessions: [playing], trackDeliveryContinuity: true)
        #expect(playback.unlocatedDeliveryWasInterrupted)
        #expect(attempt.next(in: [playing], refreshed: true, at: afterRetryInterval,
                             confirmingIn: []) { _ in true } == .wait)
    }

    @Test func localRokuChoiceDoesNotFallBackToItsCoListedExternalSession() {
        let local = client("Local", host: livingRoom, device: "chosen")
        let alternate = client("Alternate", host: bedroom, device: "chosen")
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: local.destinationID,
                                              selectedOnTV: true, requiresLocalSessionForLocalChoice: true,
                                              selectedSessionID: local.id)
        #expect(destination.session(in: [alternate, local]) == local)
        #expect(destination.session(in: [alternate]) == nil)
        let renewedLocal = client("Renewed local", host: livingRoom, device: local.deviceID)
        let relocatedSibling = client(alternate.id, host: livingRoom, device: alternate.deviceID)
        var knownLocalChoice = destination
        knownLocalChoice.distinctSessionIDs = [alternate.id]
        #expect(knownLocalChoice.session(in: [relocatedSibling]) == nil)
        #expect(knownLocalChoice.session(in: [relocatedSibling, renewedLocal]) == renewedLocal)
        let otherLocal = client("Other local", host: livingRoom, device: local.deviceID)
        #expect(knownLocalChoice.session(in: [renewedLocal, otherLocal]) == nil)
        #expect(!WatchSessionBinding(local).matches(client(local.id, host: bedroom, device: "chosen")))

        let externalChoice = JellyfinDestination(tvHost: livingRoom, selectedClient: alternate.destinationID,
                                                 requiresLocalSessionForLocalChoice: true,
                                                 selectedSessionID: alternate.id, verifiedExternalEndpoint: bedroom)
        let unresolvedSibling = client("Unresolved", host: "", device: "chosen")
        let externalReplacement = client("Renewed", host: bedroom, device: "chosen")
        let mappedReplacement = client("Mapped address", host: "::ffff:" + bedroom, device: "chosen")
        #expect(externalChoice.session(in: [local, alternate]) == alternate)
        #expect(externalChoice.session(in: [local, unresolvedSibling]) == nil)
        #expect(externalChoice.session(in: [local, externalReplacement]) == externalReplacement)
        #expect(externalChoice.session(in: [mappedReplacement]) == mappedReplacement)
        var mappedChoice = externalChoice
        mappedChoice.verifiedExternalEndpoint = "::ffff:" + bedroom
        #expect(mappedChoice.session(in: [externalReplacement]) == externalReplacement)
        let anotherReplacement = client("Other", host: "192.0.2.30", device: "chosen")
        #expect(externalChoice.session(in: [anotherReplacement]) == nil)
        let sameAddressSibling = client("Shared address", host: bedroom, device: "chosen")
        #expect(externalChoice.session(in: [sameAddressSibling, externalReplacement]) == nil)
        var selectionWithKnownSibling = externalChoice
        selectionWithKnownSibling.distinctSessionIDs = [sameAddressSibling.id]
        #expect(selectionWithKnownSibling.session(in: [sameAddressSibling]) == nil)
        #expect(selectionWithKnownSibling.session(in: [sameAddressSibling, externalReplacement]) == externalReplacement)
        var unverifiedChoice = externalChoice
        unverifiedChoice.verifiedExternalEndpoint = nil
        #expect(unverifiedChoice.session(in: [externalReplacement]) == nil)

        let legacyUnknown = JellyfinDestination(tvHost: livingRoom, selectedClient: local.destinationID,
                                                 selectedOnTV: nil, requiresLocalSessionForLocalChoice: true)
        #expect(legacyUnknown.session(in: [local, alternate]) == nil)
        #expect(legacyUnknown.session(in: [alternate, local]) == nil)
        #expect(legacyUnknown.session(in: [alternate]) == alternate)
    }

    @Test(arguments: [WatchProvider.jellyfin, .plex])
    func relocatedRokuRemembersItsConfirmedJellyfinPlayerWhenItDisappears(provider: WatchProvider) throws {
        let defaults = try #require(UserDefaults(suiteName: "JellyfinTargetPreferences.\(UUID().uuidString)"))
        let original = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let relocated = TVDevice(name: original.name, brand: .roku, host: bedroom)
        let otherTV = TVDevice(name: "LG", brand: .lg, host: bedroom)
        let chosen = client("Chosen player", host: relocated.host, device: "chosen")
        let unrelated = client("Unrelated player", host: relocated.host, device: "unrelated")
        let choice = JellyfinTargetPreferences.Choice(clientID: chosen.destinationID, onSelectedTV: false)
        var preferences = JellyfinTargetPreferences(defaults: defaults, provider: provider)
        preferences["server", "user", original.id] = choice
        preferences["server", "guest", original.id] = choice
        preferences["server", "user", otherTV.id] = choice

        var observedChoice = choice
        if provider == .jellyfin {
            observedChoice.sessionID = chosen.id
            observedChoice.verifiedExternalEndpoint = chosen.remoteEndPoint
        }
        preferences.observe([chosen], server: "server", user: "user")
        #expect(preferences["server", "user", original.id] == observedChoice)
        preferences.reconcileTVs(TVDeviceChanges(moves: [original.id: relocated.id]))
        preferences.observe([chosen], server: "server", user: "user", excludingTVIDs: [relocated.id])
        #expect(preferences["server", "user", relocated.id] == observedChoice)
        preferences.observe([unrelated], server: "server", user: "user")
        #expect(preferences["server", "user", relocated.id] == observedChoice)
        preferences.observe([chosen], server: "server", user: "user")
        preferences.observe([], server: "server", user: "user")

        let remembered = try #require(preferences["server", "user", relocated.id])
        let destination = JellyfinDestination(tvHost: relocated.host, selectedClient: remembered.clientID,
                                             selectedOnTV: remembered.onSelectedTV == true)
        #expect(remembered.clientID == choice.clientID)
        #expect(remembered.sessionID == observedChoice.sessionID)
        #expect(preferences["server", "guest", relocated.id] == choice)
        #expect(preferences["server", "user", otherTV.id] == choice)
        #expect(destination.needsManualRokuPlayback(on: .roku, session: nil) == (provider == .jellyfin))
    }

    @Test func currentAlternatePlayerAddressOverridesRememberedRokuLocation() {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let elsewhere = client("Alternate", host: bedroom, device: "chosen")
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: elsewhere.destinationID,
                                             selectedOnTV: true)
        var pending = RokuPlayback(tv: roku)
        pending.bind(to: elsewhere)
        pending.supersede(on: roku, destination: destination, sessions: [elsewhere])
        #expect(pending.canDispatch)

        let local = client("Local", host: roku.host, device: "chosen")
        var pendingDuringRefresh = RokuPlayback(tv: roku)
        pendingDuringRefresh.observe(destination: destination, sessions: [local])
        pendingDuringRefresh.observe(destination: destination, sessions: [elsewhere])
        pendingDuringRefresh.supersede(on: roku, destination: destination, sessions: [])
        #expect(pendingDuringRefresh.canDispatch)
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
        #expect(attempt.hasDeliveryToConfirm)
        let unconfirmed = String(localized: "Couldn't confirm playback. Check your selected Jellyfin player before trying again.")
        #expect(attempt.failureMessage(on: .roku, sessions: [player], refreshed: true) == unconfirmed)
    }

    @Test(arguments: [false, true])
    func revokedRokuPlaybackNeverSendsAgainButCanConfirmPriorDelivery(firstPlayWasRejected: Bool) {
        let roku = client("Roku", host: livingRoom)
        let playingRoku = client("Roku", host: livingRoom, playing: true)
        let start = ContinuousClock.now
        var attempt = JellyfinPlaybackAttempt(destination: .init(tvHost: livingRoom, selectedClient: nil))
        func playsMovie(_ item: WatchItem) -> Bool { item.id == "movie" }
        #expect(attempt.next(in: [roku], refreshed: true, at: start, playing: playsMovie) == .send(roku))
        attempt.record(firstPlayWasRejected ? JellyfinAPI.Failure.status(404) : nil, for: roku, at: start)
        #expect(attempt.hasDeliveryToConfirm == !firstPlayWasRejected)

        let afterReturn = start + .seconds(10)
        #expect(attempt.next(in: [], refreshed: true, at: afterReturn, canDispatch: false, playing: playsMovie) == .wait)
        #expect(attempt.next(in: [roku], refreshed: true, at: afterReturn, canDispatch: false, playing: playsMovie) == .wait)
        let result = attempt.next(in: [playingRoku], refreshed: true, at: afterReturn,
                                  canDispatch: false, playing: playsMovie)
        #expect(result == (firstPlayWasRejected ? .wait : .confirmed))
    }

    @Test func watchPlayChecksPermissionBeforeSubmitting() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlayResponse.self]
        let session = URLSession(configuration: configuration)
        let request = URLRequest(url: URL(string: "https://watch-fixture.invalid/Play")!)
        await #expect(throws: CancellationError.self) {
            _ = try await submitWatchPlay(request, using: session, beginDispatch: { false })
        }
        let (_, response) = try await submitWatchPlay(request, using: session, beginDispatch: { true })
        #expect((response as? HTTPURLResponse)?.statusCode == 204)
    }

    private final class PlayResponse: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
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
