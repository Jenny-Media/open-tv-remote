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

    private func client(_ id: String, host: String, device: String? = nil, playing: Bool = false,
                        userID: String? = nil, playState: WatchPlayer.PlayState? = nil) -> WatchPlayer {
        let movie = WatchItem(id: "movie", name: "Movie", type: "Movie", collectionType: nil,
                                 seriesName: nil, seriesID: nil, seasonNumber: nil, episodeNumber: nil, year: nil,
                                 overview: nil, runTimeTicks: nil, imageTags: nil, userData: nil)
        return WatchPlayer(id: id, deviceID: device, deviceName: id, client: "Jellyfin", remoteEndPoint: host,
                           remoteControl: true, nowPlaying: playing ? movie : nil, playState: playState, userID: userID)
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

    @Test(arguments: [false, true])
    func savedReceiverCanReturnOnIPv6AfterLaunch(wasListedBeforeLaunch: Bool) throws {
        let account = UUID().uuidString
        let saved = client("session", host: livingRoom, device: "TV", userID: account)
        let reopened = client(saved.id, host: "2001:db8::20", device: "TV", userID: account)
        let otherAccount = client(saved.id, host: livingRoom, device: "TV", userID: UUID().uuidString)
        let previousPlayers = wasListedBeforeLaunch ? [saved] : []
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: saved.destinationID,
                                              selectedOnTV: true, selectedSessionID: saved.id,
                                              selectedReceiver: try #require(saved.jellyfinReceiver),
                                              requiresVerifiedSelection: true)

        #expect(destination.receiverWhileOpening(in: [reopened], previousPlayers: previousPlayers,
                                                 launchDispatched: true, allowIdleFallback: false) == reopened)
        #expect(destination.receiverWhileOpening(in: [otherAccount], previousPlayers: previousPlayers,
                                                 launchDispatched: true, allowIdleFallback: true) == nil)

        let automatic = JellyfinDestination(tvHost: livingRoom, selectedClient: nil)
        let sessionOnly = JellyfinDestination(tvHost: livingRoom, selectedClient: saved.destinationID,
                                              selectedSessionID: saved.id, requiresVerifiedSelection: true)
        for choice in [automatic, sessionOnly] {
            #expect(choice.receiverWhileOpening(in: [reopened], previousPlayers: previousPlayers,
                                                launchDispatched: true, allowIdleFallback: true) == nil)
        }
    }

    @Test func receiverBecomesReadyWhileAppIsOpening() {
        let account = UUID().uuidString
        let idle = client("Living room", host: livingRoom, device: "tv", userID: account)
        let active = client(idle.id, host: livingRoom, device: "tv", playing: true, userID: account,
                            playState: .init(positionTicks: .ticksPerSecond, isPaused: true))
        let otherRoom = client("Bedroom", host: bedroom, playing: true)
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: nil)

        #expect(destination.receiverWhileOpening(in: [idle, otherRoom], previousPlayers: [idle],
                                                 launchDispatched: false, allowIdleFallback: false) == nil)
        #expect(destination.receiverWhileOpening(in: [active, otherRoom], previousPlayers: [idle],
                                                 launchDispatched: false, allowIdleFallback: false) == active)
        #expect(destination.receiverWhileOpening(in: [idle], previousPlayers: [idle],
                                                 launchDispatched: true, allowIdleFallback: true) == idle)
    }

    @Test(arguments: [false, true])
    func idleSessionDoesNotSupersedeAQueuedLaunch(wasListedBeforeLaunch: Bool) {
        var idle = client("Living room", host: livingRoom)
        idle.lastActivityDate = "2026-12-07T08:00:00Z"
        var updated = idle
        updated.lastActivityDate = "2026-12-07T08:00:01Z"
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: nil)
        let previousPlayers = wasListedBeforeLaunch ? [idle] : []

        #expect(destination.receiverWhileOpening(in: [updated], previousPlayers: previousPlayers,
                                                 launchDispatched: false, allowIdleFallback: false) == nil)
        #expect(destination.receiverWhileOpening(in: [updated], previousPlayers: previousPlayers,
                                                 launchDispatched: true, allowIdleFallback: false) == updated)
    }

    @Test func unsentLaunchAcceptsVerifiedRenewalWithinTheSelectedPlayersScope() throws {
        let account = UUID().uuidString
        let original = client("Living room", host: livingRoom, device: "tv", userID: account)
        let moved = client(original.id, host: "2001:db8::10", device: "tv", userID: account)
        let replacement = client("New session", host: livingRoom, device: "tv", userID: account)
        let duplicate = client("Another session", host: bedroom, device: "tv", userID: account)
        let otherAccount = client(original.id, host: livingRoom, device: "tv", userID: UUID().uuidString)
        let automatic = JellyfinDestination(tvHost: livingRoom, selectedClient: nil)
        let unverified = JellyfinDestination(tvHost: livingRoom, selectedClient: original.destinationID,
                                             selectedOnTV: true, selectedSessionID: original.id)
        let explicit = JellyfinDestination(tvHost: livingRoom, selectedClient: original.destinationID,
                                           selectedOnTV: true, selectedSessionID: original.id,
                                           selectedReceiver: try #require(original.jellyfinReceiver))

        let otherLocal = client("Another local player", host: livingRoom, device: "other", userID: account)
        #expect(automatic.receiverAfterUnsentLaunch(in: [original], original: original) == original)
        #expect(automatic.receiverAfterUnsentLaunch(in: [replacement], original: original) == replacement)
        #expect(automatic.receiverAfterUnsentLaunch(in: [replacement, otherLocal], original: original) == nil)
        #expect(automatic.receiverAfterUnsentLaunch(in: [moved], original: original) == nil)
        #expect(automatic.receiverAfterUnsentLaunch(in: [otherAccount], original: original) == nil)

        #expect(unverified.receiverAfterUnsentLaunch(in: [original], original: original) == original)
        for other in [moved, replacement, otherAccount] {
            #expect(unverified.receiverAfterUnsentLaunch(in: [other], original: original) == nil)
        }

        for current in [original, moved, replacement] {
            #expect(explicit.receiverAfterUnsentLaunch(in: [current], original: original) == current)
        }
        #expect(explicit.receiverAfterUnsentLaunch(in: [otherAccount], original: original) == nil)
        #expect(explicit.receiverAfterUnsentLaunch(in: [replacement, duplicate], original: original) == nil)
    }

    @Test func unsentLaunchCanResolveANewlyListedReceiver() throws {
        let account = UUID().uuidString
        let local = client("Renewed", host: livingRoom, device: "tv", userID: account)
        let otherRoom = client("Bedroom", host: bedroom, device: "bedroom")
        let anotherLocal = client("Another receiver", host: livingRoom, device: "other")
        let otherAccount = client("Other account", host: livingRoom, device: "tv", userID: UUID().uuidString)
        let sameIdentityElsewhere = client("Different session", host: bedroom, device: "tv", userID: account)
        let uncontrollable = WatchPlayer(id: "Viewer", deviceID: "viewer", deviceName: "Viewer", client: "Jellyfin",
                                         remoteEndPoint: livingRoom, remoteControl: false, nowPlaying: nil, playState: nil)
        let automatic = JellyfinDestination(tvHost: livingRoom, selectedClient: nil)
        let explicit = JellyfinDestination(tvHost: livingRoom, selectedClient: local.destinationID,
                                           selectedOnTV: true, selectedSessionID: "Previous session",
                                           selectedReceiver: try #require(local.jellyfinReceiver),
                                           requiresVerifiedSelection: true)

        #expect(automatic.receiverAfterUnsentLaunch(in: [otherRoom], original: nil) == nil)
        #expect(automatic.receiverAfterUnsentLaunch(in: [local, otherRoom, uncontrollable], original: nil) == local)
        #expect(automatic.receiverAfterUnsentLaunch(in: [local, anotherLocal], original: nil) == nil)

        #expect(explicit.receiverAfterUnsentLaunch(in: [local, anotherLocal, otherAccount], original: nil) == local)
        #expect(explicit.receiverAfterUnsentLaunch(in: [anotherLocal, otherAccount], original: nil) == nil)
        #expect(explicit.receiverAfterUnsentLaunch(in: [sameIdentityElsewhere], original: nil) == sameIdentityElsewhere)
        #expect(explicit.receiverAfterUnsentLaunch(in: [local, sameIdentityElsewhere], original: nil) == nil)
    }

    @Test func legacyChoiceDoesNotAdoptAnotherAccountOnTheSameReceiver() throws {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let original = client("Original", host: bedroom, device: "shared", userID: UUID().uuidString)
        let sibling = client("Sibling", host: bedroom, device: "shared", userID: UUID().uuidString)
        var preferences = JellyfinTargetPreferences(defaults: defaults)
        let legacyChoice = JellyfinTargetPreferences.Choice(clientID: original.destinationID, onSelectedTV: false)
        preferences["server", "user", roku.id] = legacyChoice
        for listing in [[sibling], [original, sibling], [original]] {
            preferences.observe(listing, server: "server", user: "user")
            preferences.save(to: defaults)
            preferences = JellyfinTargetPreferences(defaults: defaults)
            let saved = try #require(preferences["server", "user", roku.id])
            #expect(saved == legacyChoice)
            let destination = JellyfinDestination(tvHost: roku.host, selectedClient: saved.clientID,
                                                  requiresVerifiedSelection: true)
            #expect(destination.needsPlayerSelection)
            #expect(destination.session(in: listing) == nil)
            #expect(!destination.shouldOpenApp(for: nil))
        }
    }

    @Test(arguments: [false, true])
    func upgradedSessionIsResolvedByTheSameClientDeviceAndUserAfterReload(compactID: Bool) throws {
        let suite = "JellyfinTargetPreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let userID = UUID().uuidString
        let advertisedID = compactID ? userID.replacingOccurrences(of: "-", with: "") : userID
        let original = client("before-upgrade", host: bedroom, device: "shared", userID: advertisedID)
        let renewed = client("after-upgrade", host: bedroom, device: "shared", userID: userID.lowercased())
        let sibling = client("wrong-account", host: bedroom, device: "shared", userID: UUID().uuidString)
        let tv = TVDevice(name: "Living room", brand: .lg, host: livingRoom)
        var preferences = JellyfinTargetPreferences(defaults: defaults)
        preferences["server", "user", tv.id] = .init(clientID: original.destinationID, onSelectedTV: false,
                                                     sessionID: original.id)
        preferences.observe([original], server: "server", user: "user")
        preferences.save(to: defaults)

        preferences = JellyfinTargetPreferences(defaults: defaults)
        let choice = try #require(preferences["server", "user", tv.id])
        let identity = try #require(choice.receiver)
        let destination = JellyfinDestination(tvHost: tv.host, selectedClient: choice.clientID,
                                              selectedSessionID: choice.sessionID, selectedReceiver: identity,
                                              requiresVerifiedSelection: true)
        #expect(destination.session(in: [sibling]) == nil)
        #expect(destination.session(in: [sibling, renewed]) == renewed)
        preferences.observe([sibling, renewed], server: "server", user: "user")
        #expect(preferences["server", "user", tv.id]?.sessionID == renewed.id)
        #expect(preferences["server", "user", tv.id]?.receiver == identity)
    }

    @Test func jellyfinSessionDecodesTheReceiverAccount() throws {
        let data = Data(#"{"Id":"session","Client":"Jellyfin","DeviceId":"TV","UserId":"0123456789abcdef0123456789abcdef"}"#.utf8)
        let player = try JSONDecoder().decode(WatchPlayer.self, from: data)
        #expect(player.jellyfinReceiver?.userID == "01234567-89AB-CDEF-0123-456789ABCDEF")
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
    func exactChoiceRejectsOtherSessionsAtTheSameAddressAcrossReload(onSelectedTV: Bool) throws {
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
            displayName: chosen.displayName)
        preferences.save(to: defaults)

        let saved = try #require(JellyfinTargetPreferences(defaults: defaults)["server", "user", roku.id])
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: saved.clientID,
                                              selectedOnTV: saved.onSelectedTV, requiresUnambiguousLocalSession: true,
                                              selectedSessionID: saved.sessionID)
        let addresslessPeer = client(sibling.id, host: "", device: sibling.deviceID)
        #expect(destination.session(in: [chosen, addresslessPeer]) == chosen)
        #expect(destination.session(in: [sibling]) == nil)
        #expect(destination.session(in: [renewal, sibling]) == nil)
        #expect(destination.session(in: [renewal, chosen]) == chosen)
        #expect(saved.displayName == chosen.displayName)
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

    @Test func unresolvedExactPlayerCannotInheritAnotherSessionsPermissionAfterRokuOpen() {
        let roku = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let exact = client("Chosen", host: "", device: "chosen")
        let fallback = client("Alternate session", host: bedroom, device: "chosen")
        let destination = JellyfinDestination(tvHost: roku.host, selectedClient: exact.destinationID,
                                              requiresUnambiguousLocalSession: true, selectedSessionID: exact.id)
        var playback = RokuPlayback(tv: roku)
        playback.supersede(on: roku, destination: destination, sessions: [fallback])
        #expect(!playback.canDispatch)
        playback.observe(destination: destination, sessions: [exact])
        playback.bind(to: exact)
        #expect(!playback.canDispatch)
    }

    @Test func automaticallyTargetedRokuRequiresOnePlayerOnTheTV() {
        let local = client("Local", host: livingRoom, device: "local")
        let other = client("Other", host: livingRoom, device: "other")
        let outside = client("Bedroom", host: bedroom, device: "bedroom")
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: nil,
                                              requiresUnambiguousLocalSession: true)
        #expect(destination.session(in: [local, outside]) == local)
        #expect(destination.session(in: [local, outside, other]) == nil)
        #expect(destination.needsManualRokuPlayback(on: .roku, session: destination.session(in: [local, other])))
    }

    @Test func reconnectingExplicitPlayerMayReportANewAddressWithTheSameSessionID() {
        let chosen = client("Chosen", host: bedroom, device: "chosen")
        let moved = client(chosen.id, host: "192.0.2.30", device: chosen.deviceID)
        let other = client("Other", host: moved.remoteEndPoint ?? "", device: chosen.deviceID)
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: chosen.destinationID,
                                              selectedSessionID: chosen.id)
        #expect(destination.session(in: [other]) == nil)
        #expect(destination.session(in: [other, moved]) == moved)
    }

    @Test(arguments: [WatchProvider.jellyfin, .plex])
    func relocatedRokuRemembersItsConfirmedJellyfinPlayerWhenItDisappears(provider: WatchProvider) throws {
        let defaults = try #require(UserDefaults(suiteName: "JellyfinTargetPreferences.\(UUID().uuidString)"))
        let original = TVDevice(name: "Roku", brand: .roku, host: livingRoom)
        let relocated = TVDevice(name: original.name, brand: .roku, host: bedroom)
        let otherTV = TVDevice(name: "LG", brand: .lg, host: bedroom)
        let chosen = client("Chosen player", host: relocated.host, device: "chosen")
        let unrelated = client("Unrelated player", host: relocated.host, device: "unrelated")
        let choice = JellyfinTargetPreferences.Choice(clientID: chosen.destinationID, onSelectedTV: false,
                                                      sessionID: provider == .jellyfin ? chosen.id : nil)
        var preferences = JellyfinTargetPreferences(defaults: defaults, provider: provider)
        preferences["server", "user", original.id] = choice
        preferences["server", "guest", original.id] = choice
        preferences["server", "user", otherTV.id] = choice

        let observedChoice = choice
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

        let (_, renewedResponse) = try await submitWatchPlay(using: session) {
            URLRequest(url: URL(string: "https://watch-fixture.invalid/Sessions/renewed/Playing")!)
        }
        #expect((renewedResponse as? HTTPURLResponse)?.value(forHTTPHeaderField: "Fixture-Path") == "/Sessions/renewed/Playing")
    }

    private final class PlayResponse: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil,
                                           headerFields: ["Fixture-Path": request.url!.path])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    @Test func jellyfinHandoffRequiresALaterReportFromTheSameReceiverAndAccount() throws {
        let at = ContinuousClock.now
        let userID = UUID().uuidString
        let receiver = client("Living room", host: livingRoom, device: "tv", playing: false, userID: userID)
        let nowPlaying = client(receiver.id, host: livingRoom, device: "tv", playing: true, userID: userID)
        let otherPlayer = client("Bedroom", host: bedroom, playing: true)
        var otherAccount = nowPlaying
        otherAccount.userID = UUID().uuidString
        let item = try #require(nowPlaying.nowPlaying)
        let later = at + .seconds(1)
        let observation = JellyfinPlaybackObservation(receiver: receiver, requested: item, startTicks: nil, dispatchedAt: at)
        #expect(!observation.observedPlayback(on: nowPlaying, listedAt: at))
        #expect(!observation.observedPlayback(on: otherPlayer, listedAt: later))
        #expect(!observation.observedPlayback(on: otherAccount, listedAt: later))
        #expect(observation.observedPlayback(on: nowPlaying, listedAt: later))
        #expect(observation.observedPlayback(on: nowPlaying, listedAt: at + .seconds(23)))
        #expect(!observation.observedPlayback(on: nowPlaying, listedAt: at + .seconds(45)))
    }

    @Test(arguments: [false, true], [false, true])
    func jellyfinConfirmsAPausedTitleWhenPlaybackChanged(startedOnRequestedItem: Bool, restarted: Bool) throws {
        let account = UUID().uuidString
        let receiver = client("Living room", host: livingRoom, device: "tv", playing: startedOnRequestedItem,
                              userID: account, playState: startedOnRequestedItem
                                  ? .init(positionTicks: 42 * .ticksPerSecond, isPaused: false) : nil)
        let paused = client(receiver.id, host: livingRoom, device: "tv", playing: true, userID: account,
                            playState: .init(positionTicks: (restarted ? 1 : 42) * .ticksPerSecond, isPaused: true))
        let at = ContinuousClock.now
        let observation = JellyfinPlaybackObservation(receiver: receiver, requested: try #require(paused.nowPlaying),
                                                      startTicks: nil, dispatchedAt: at)

        #expect(observation.observedPlayback(on: paused, listedAt: at + .seconds(1))
                == (!startedOnRequestedItem || restarted))
    }

    @Test(arguments: [false, true])
    func jellyfinOnlyRequiresContinuousListingWithoutAKnownAddress(hasAddress: Bool) throws {
        let account = UUID().uuidString
        let receiver = client("Living room", host: hasAddress ? livingRoom : "", device: "tv", userID: account)
        let playing = client(receiver.id, host: livingRoom, device: "tv", playing: true, userID: account)
        let other = client(receiver.id, host: livingRoom, device: "tv", playing: true, userID: UUID().uuidString)
        let at = ContinuousClock.now
        let observation = JellyfinPlaybackObservation(receiver: receiver, requested: try #require(playing.nowPlaying),
                                                      startTicks: nil, dispatchedAt: at)
        let later = at + .seconds(1)

        #expect(!observation.lostUnlocatedReceiver(in: [], listedAt: at))
        #expect(!observation.lostUnlocatedReceiver(in: [receiver], listedAt: later))
        #expect(!observation.lostUnlocatedReceiver(in: [playing], listedAt: later))
        #expect(observation.lostUnlocatedReceiver(in: [], listedAt: later) == !hasAddress)
        #expect(observation.lostUnlocatedReceiver(in: [other], listedAt: later) == !hasAddress)
    }

    @Test(arguments: [false, true])
    func jellyfinAddressChangesRequireTheVerifiedSavedSession(allowsAddressChange: Bool) throws {
        let account = UUID().uuidString
        let address = "2001:db8::20"
        let saved = client("session", host: livingRoom, device: "TV", userID: account)
        let moved = client(saved.id, host: address, device: "TV", playing: true, userID: account)
        let differentSession = client("other", host: address, device: "TV", playing: true, userID: account)
        let differentDevice = client(saved.id, host: address, device: "other", playing: true, userID: account)
        let differentAccount = client(saved.id, host: address, device: "TV", playing: true, userID: UUID().uuidString)
        let binding = WatchSessionBinding(saved)
        let identity = try #require(saved.jellyfinReceiver)
        let item = try #require(moved.nowPlaying)
        let dispatchedAt = ContinuousClock.now
        let addressPolicy: JellyfinReceiverAddressPolicy = allowsAddressChange ? .verifiedIdentity : .sameAddress
        let observation = JellyfinPlaybackObservation(receiver: saved, requested: item, startTicks: nil,
                                                      dispatchedAt: dispatchedAt, addressPolicy: addressPolicy)
        let listedAt = dispatchedAt + .seconds(1)

        #expect(binding.matchesJellyfinReceiver(moved, identity: identity, addressPolicy: addressPolicy)
                == allowsAddressChange)
        #expect(observation.observedPlayback(on: moved, listedAt: listedAt) == allowsAddressChange)
        #expect(!binding.matchesJellyfinReceiver(moved, identity: nil, addressPolicy: addressPolicy))
        for other in [differentSession, differentDevice, differentAccount] {
            #expect(!binding.matchesJellyfinReceiver(other, identity: identity, addressPolicy: addressPolicy))
            #expect(!observation.observedPlayback(on: other, listedAt: listedAt))
        }
    }

    @Test func playbackBindingCannotOverrideTheCurrentSavedSession() throws {
        let account = UUID().uuidString
        let old = client("old", host: bedroom, device: "TV", userID: account)
        let replacement = client("replacement", host: bedroom, device: "TV", userID: account)
        let identity = try #require(replacement.jellyfinReceiver)
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: replacement.destinationID,
                                              selectedSessionID: replacement.id, selectedReceiver: identity)
        let oldBinding = WatchSessionBinding(old)
        let replacementBinding = WatchSessionBinding(replacement)
        let both = [old, replacement]

        #expect(destination.boundReceiver(in: both, matching: oldBinding.matchesObservedAddress) == nil)
        #expect(destination.boundReceiver(in: both, matching: replacementBinding.matchesObservedAddress) == replacement)
        #expect(destination.boundReceiver(in: [old], matching: oldBinding.matchesObservedAddress) == old)
    }

    @Test func dispatchCanResolveOneRenewedSessionForTheVerifiedSavedPlayer() throws {
        let account = UUID().uuidString
        let original = client("Original", host: livingRoom, device: "TV", userID: account)
        let renewed = client("Renewed", host: livingRoom, device: "TV", userID: account)
        let otherAccount = client("Renewed", host: livingRoom, device: "TV", userID: UUID().uuidString)
        let destination = JellyfinDestination(tvHost: livingRoom, selectedClient: original.destinationID,
                                              selectedSessionID: renewed.id, selectedReceiver: try #require(original.jellyfinReceiver))
        let policy = destination.playbackAddressPolicy(for: original, on: .lg)

        #expect(destination.receiverForDispatch(in: [renewed], originally: original, addressPolicy: policy) == renewed)
        #expect(destination.receiverForDispatch(in: [renewed, original], originally: original, addressPolicy: policy) == nil)
        #expect(destination.receiverForDispatch(in: [otherAccount], originally: original, addressPolicy: policy) == nil)
        #expect(destination.receiverForDispatch(in: [renewed], originally: original, addressPolicy: .sameAddress) == nil)
    }

    @Test func savedExternalPlayerMayChangeAddressWhileRokuIsSelected() throws {
        let account = UUID().uuidString
        let saved = client("session", host: bedroom, device: "Other TV", userID: account)
        let moved = client(saved.id, host: "2001:db8::20", device: "Other TV", playing: true, userID: account)
        let atRoku = client(saved.id, host: livingRoom, device: "Other TV", playing: true, userID: account)
        let unlocated = client(saved.id, host: "", device: "Other TV", playing: true, userID: account)
        let identity = try #require(saved.jellyfinReceiver)
        var destination = JellyfinDestination(tvHost: livingRoom, selectedClient: saved.destinationID,
                                              selectedOnTV: false, selectedSessionID: saved.id, selectedReceiver: identity)
        let policy = destination.playbackAddressPolicy(for: saved, on: .roku)
        let binding = WatchSessionBinding(saved)
        let at = ContinuousClock.now
        let observation = JellyfinPlaybackObservation(receiver: saved, requested: try #require(moved.nowPlaying),
                                                      startTicks: nil, dispatchedAt: at, addressPolicy: policy)

        #expect(policy == .verifiedExternal(rokuHost: livingRoom))
        #expect(binding.matchesJellyfinReceiver(moved, identity: identity, addressPolicy: policy))
        #expect(observation.observedPlayback(on: moved, listedAt: at + .seconds(1)))
        for ambiguous in [atRoku, unlocated] {
            #expect(destination.playbackAddressPolicy(for: ambiguous, on: .roku) == .sameAddress)
            #expect(!binding.matchesJellyfinReceiver(ambiguous, identity: identity, addressPolicy: policy))
            #expect(!observation.observedPlayback(on: ambiguous, listedAt: at + .seconds(1)))
        }
        destination.selectedOnTV = nil
        #expect(destination.playbackAddressPolicy(for: saved, on: .roku) == .sameAddress)
    }

    @Test func jellyfinHandoffRecognizesASameItemRestartWhileIgnoringUnchangedPlayback() throws {
        let at = ContinuousClock.now
        let movie = try #require(client("Living room", host: livingRoom, playing: true).nowPlaying)
        func player(position: Int64, milliseconds: Int64 = 0) -> WatchPlayer {
            WatchPlayer(id: "tv", deviceID: "tv", deviceName: "Living room", client: "Jellyfin",
                        remoteEndPoint: livingRoom, remoteControl: true, nowPlaying: movie,
                        playState: .init(positionTicks: position * .ticksPerSecond
                                         + milliseconds * (.ticksPerSecond / 1_000), isPaused: false))
        }

        let observation = JellyfinPlaybackObservation(receiver: player(position: 42), requested: movie,
                                                      startTicks: nil, dispatchedAt: at)
        let later = at + .seconds(1)
        #expect(!observation.observedPlayback(on: player(position: 42), listedAt: later))
        #expect(!observation.observedPlayback(on: player(position: 47), listedAt: later))
        #expect(!observation.observedPlayback(on: player(position: 25), listedAt: later))
        #expect(observation.observedPlayback(on: player(position: 1), listedAt: later))

        let earlyRestart = JellyfinPlaybackObservation(receiver: player(position: 8), requested: movie,
                                                       startTicks: nil, dispatchedAt: at)
        #expect(earlyRestart.observedPlayback(on: player(position: 1), listedAt: later))
        #expect(!earlyRestart.observedPlayback(on: player(position: 7), listedAt: later))

        let quicklyAdvancingRestart = JellyfinPlaybackObservation(receiver: player(position: 4), requested: movie,
                                                                  startTicks: nil, dispatchedAt: at)
        let firstReport = at + .seconds(3)
        #expect(quicklyAdvancingRestart.observedPlayback(on: player(position: 3, milliseconds: 200), listedAt: firstReport))
        #expect(!quicklyAdvancingRestart.observedPlayback(on: player(position: 4), listedAt: firstReport))
        #expect(!quicklyAdvancingRestart.observedPlayback(on: player(position: 5), listedAt: firstReport))

        let forwardResume = JellyfinPlaybackObservation(receiver: player(position: 60), requested: movie,
                                                         startTicks: 1_200 * .ticksPerSecond, dispatchedAt: at)
        #expect(forwardResume.observedPlayback(on: player(position: 1_203), listedAt: at + .seconds(3)))
        #expect(!forwardResume.observedPlayback(on: player(position: 64), listedAt: at + .seconds(3)))
        #expect(!forwardResume.observedPlayback(on: player(position: 1_240), listedAt: at + .seconds(3)))

        let nearbyResume = JellyfinPlaybackObservation(receiver: player(position: 60), requested: movie,
                                                        startTicks: 64 * .ticksPerSecond, dispatchedAt: at)
        #expect(!nearbyResume.observedPlayback(on: player(position: 64), listedAt: at + .seconds(4)))
    }

    @Test func unpausingTheSameTitleMustMatchTheRequestedStart() throws {
        func player(at seconds: Int64?, paused: Bool) -> WatchPlayer {
            client("TV", host: livingRoom, playing: true,
                   playState: .init(positionTicks: seconds.map { $0 * .ticksPerSecond }, isPaused: paused))
        }

        let dispatchedAt = ContinuousClock.now
        let paused = player(at: 42, paused: true)
        let movie = try #require(paused.nowPlaying)
        let restarted = JellyfinPlaybackObservation(receiver: paused, requested: movie, startTicks: nil,
                                                    dispatchedAt: dispatchedAt)
        let resumed = JellyfinPlaybackObservation(receiver: paused, requested: movie,
                                                  startTicks: 42 * .ticksPerSecond, dispatchedAt: dispatchedAt)
        let earlierBookmark = JellyfinPlaybackObservation(receiver: paused, requested: movie,
                                                          startTicks: 41 * .ticksPerSecond, dispatchedAt: dispatchedAt)
        let later = dispatchedAt + .seconds(2)
        let oldPosition = player(at: 43, paused: false)

        #expect(earlierBookmark.observedPlayback(on: oldPosition, listedAt: later))
        #expect(!earlierBookmark.observedPlayback(on: player(at: 42, paused: true), listedAt: later))
        #expect(!restarted.observedPlayback(on: oldPosition, listedAt: later))
        #expect(!restarted.observedPlayback(on: player(at: nil, paused: false), listedAt: later))
        #expect(restarted.observedPlayback(on: player(at: 1, paused: false), listedAt: later))
        #expect(resumed.observedPlayback(on: oldPosition, listedAt: later))
        #expect(!resumed.observedPlayback(on: player(at: 1, paused: false), listedAt: later))
    }

    @Test func jellyfinSessionDecodesActivityWithAndWithoutFractionalSeconds() throws {
        let earlier = try JSONDecoder().decode(WatchPlayer.self, from:
            Data(#"{"Id":"session","LastActivityDate":"2026-12-06T23:45:00Z"}"#.utf8))
        let later = try JSONDecoder().decode(WatchPlayer.self, from:
            Data(#"{"Id":"session","LastActivityDate":"2026-12-06T23:45:00.9876543Z"}"#.utf8))
        let missing = try JSONDecoder().decode(WatchPlayer.self, from: Data(#"{"Id":"session"}"#.utf8))
        let invalid = try JSONDecoder().decode(WatchPlayer.self, from:
            Data(#"{"Id":"session","LastActivityDate":"not a date"}"#.utf8))
        #expect(try #require(later.lastActivity) > #require(earlier.lastActivity))
        #expect(missing.lastActivity == nil)
        #expect(invalid.lastActivity == nil)
    }

    @Test func plexReopenAllowsOneRetryForAPlayerThatNeverDisappears() {
        let player = client("Plex", host: livingRoom)
        var retry = PlexPlaybackRetry()
        retry.reject(player.id)
        #expect(retry.awaitsDisappearance(of: player.id))
        #expect(retry.candidates(in: [player], refreshed: true).isEmpty)

        retry.allowRetryAfterReopen(for: player.id)
        #expect(retry.candidates(in: [player], refreshed: false).isEmpty)
        #expect(retry.candidates(in: [player], refreshed: true) == [player])

        retry.reject(player.id)
        retry.allowRetryAfterReopen(for: player.id)
        #expect(retry.candidates(in: [player], refreshed: true).isEmpty)
    }

    @Test func plexRetryRequiresFreshListingEvidence() {
        let player = client("Plex", host: livingRoom)
        let other = client("Other", host: bedroom)
        var retry = PlexPlaybackRetry()
        retry.reject(player.id)
        #expect(retry.candidates(in: [other], refreshed: false).isEmpty)
        #expect(retry.candidates(in: [player, other], refreshed: true) == [other])
        #expect(retry.candidates(in: [other], refreshed: true) == [other])
        #expect(retry.candidates(in: [player, other], refreshed: true) == [player, other])
        retry.reject(player.id)
        #expect(retry.candidates(in: [other], refreshed: true) == [other])
        #expect(retry.candidates(in: [player, other], refreshed: true) == [other])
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

    @Test func oldExplicitChoiceRequiresARepickAndCanStillBeForgotten() {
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
        #expect(prefs[server, "account", tv.id]?.onSelectedTV == nil)
        let moved = TVDevice(name: tv.name, brand: tv.brand, host: "192.0.2.30")
        prefs.reconcileTVs(TVDeviceChanges(moves: [tv.id: moved.id]))
        prefs.observe([local], server: server, user: "account") // Old address remains listed until expiry.
        prefs.observe([], server: server, user: "account")
        let saved = prefs[server, "account", moved.id]
        let restored = JellyfinDestination(tvHost: moved.host, selectedClient: saved?.clientID,
                                           requiresVerifiedSelection: true)
        #expect(saved?.clientID == local.destinationID)
        #expect(restored.needsPlayerSelection)
        #expect(restored.prepare(for: nil, on: moved) { _ in true } == .needsSession)
        prefs[server, "account", moved.id] = nil
        prefs.save(to: defaults)
        let cleared = JellyfinTargetPreferences(defaults: defaults)
        #expect(cleared[server, "account", moved.id] == nil)
        #expect(cleared[server, "account", tv.id] == nil)
    }
}
