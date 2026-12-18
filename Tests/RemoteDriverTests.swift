import Foundation
import Observation
import Testing
@testable import JoystickCore

@Suite("Android TV pairing codes")
struct AndroidTVPairingCodeTests {
    @Test(arguments: ["12ABCD", "１２ＡＢＣＤ", "１２ａｂｃｄ", "１2ＡbＣd", " １２ AＢ Cｄ\n"])
    func inputWidthsDecodeToTheSameBytes(_ code: String) {
        #expect(AndroidTVPairingCode.bytes(from: code) == [0x12, 0xAB, 0xCD])
    }

    @Test func leadingZerosAndMaximumDigitsArePreserved() {
        #expect(AndroidTVPairingCode.bytes(from: "００ｆＦ００") == [0x00, 0xFF, 0x00])
        #expect(AndroidTVPairingCode.bytes(from: "ＦＦＦＦＦＦ") == [0xFF, 0xFF, 0xFF])
    }

    @Test(arguments: ["", "12ABC", "012ABCD", "12+BCD", "１２ＡＧＣＤ"])
    func invalidInputIsRejected(_ code: String) {
        #expect(AndroidTVPairingCode.bytes(from: code) == nil)
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(2)
    while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(1)) }
    #expect(condition())
}

@Suite("Interactive transport ordering and recovery", .serialized)
@MainActor
struct RemoteDriverTests {
    enum RokuRelocationCase: CaseIterable { case alreadySaved, unsavedLookalike, moved }

    @Test func recentAppsFollowDispatchedLaunchesAndClearWhenLeavingTV() async throws {
        LocalHTTP.reset()
        let model = AppModel()
        let tv = TVDevice(name: "Fixture", brand: .roku, host: "192.0.2.10")
        defer {
            model.forget(tv)
            LocalHTTP.reset()
        }
        model.select(tv)
        await waitUntil { model.state == .connected }
        let choices = model.watchApps.map { $0.app.id }
        let available = model.allApps.map(\.app)
        let others = available.filter { !model.isShown($0) }
        try #require(others.count >= 5)
        #expect(model.showsSuggestedApps)
        for index in [0, 1, 2, 3, 4, 2] {
            let app = others[index]
            #expect(model.launch(app))
            let path = "/launch/" + app.id
            await waitUntil { LocalHTTP.completions[path] != nil }
            LocalHTTP.complete(path, status: 200)
        }
        #expect(model.recentApps.map { $0.app.id } == [2, 4, 3, 1].map { others[$0].id })
        let favorite = try #require(model.watchApps.first?.app)
        #expect(model.launch(favorite))
        let path = "/launch/" + favorite.id
        await waitUntil { LocalHTTP.completions[path] != nil }
        LocalHTTP.complete(path, status: 200)
        #expect(model.recentApps.map { $0.app.id } == [2, 4, 3].map { others[$0].id })
        model.removeRecentApp(others[4].id)
        #expect(model.recentApps.map { $0.app.id } == [2, 3].map { others[$0].id })
        #expect(model.allApps.contains { $0.app.id == others[4].id })
        #expect(model.watchApps.map { $0.app.id } == choices)
        model.forget(tv)
        #expect(model.recentApps.isEmpty)
    }

    @Test func rokuJellyfinTileSharesLaunchFeedbackAndTargetsOnlyTheSelectedTV() async {
        LocalHTTP.reset()
        let model = AppModel()
        let tv = TVDevice(name: "Roku", brand: .roku, host: "192.0.2.10")
        defer {
            model.forget(tv)
            LocalHTTP.reset()
        }
        model.select(tv)
        await waitUntil { model.state == .connected }
        let jellyfinCancellations = model.jellyfin.playbackCancellations
        let plexCancellations = model.plex.playbackCancellations

        model.openJellyfinOnTV()
        await waitUntil { LocalHTTP.completions["/launch/592369"] != nil }
        LocalHTTP.complete("/launch/592369", status: 404)
        await waitUntil { model.jellyfinRokuLaunchUnconfirmed }

        #expect(model.launch(TVApp(name: "Jellyfin tile", launchID: "592369")))
        #expect(model.jellyfinRokuLaunchUnconfirmed)
        await waitUntil { LocalHTTP.completions["/launch/592369"] != nil }
        LocalHTTP.complete("/launch/592369", status: 200)
        await waitUntil { !model.jellyfinRokuLaunchUnconfirmed }
        #expect(model.jellyfin.supersededTVIDs == [tv.id, tv.id])
        #expect(model.plex.supersededTVIDs == [tv.id, tv.id])
        #expect(model.jellyfin.playbackCancellations == jellyfinCancellations)
        #expect(model.plex.playbackCancellations == plexCancellations)

        #expect(model.launch(TVApp(name: "Netflix", launchID: "12")))
        #expect(model.jellyfin.playbackCancellations == jellyfinCancellations + 1)
        #expect(model.plex.playbackCancellations == plexCancellations + 1)
        await waitUntil { LocalHTTP.completions["/launch/12"] != nil }
        LocalHTTP.complete("/launch/12", status: 200)
    }

    @Test(arguments: RokuRelocationCase.allCases)
    func failedRokuCommandOnlyRelocatesToTheSameHardware(scenario: RokuRelocationCase) async {
        LocalHTTP.reset()
        let model = AppModel()
        let selected = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.10")
        let identity = TVDevice.RokuIdentity(serialNumber: "LIVING10", deviceID: "DEV10")
        let candidate = DiscoveredTV(name: scenario == .moved ? "Living room" : selected.name,
                                     brand: .roku, host: "192.0.2.20",
                                     rokuIdentity: scenario == .moved ? identity : TVDevice.RokuIdentity(serialNumber: "BEDROOM20", deviceID: nil))
        defer {
            model.sceneDidEnterBackground()
            DeviceStore.currentID = nil
            LocalHTTP.reset()
        }
        if scenario == .alreadySaved {
            LocalHTTP.deviceInfo = Data("<device-info><serial-number>BEDROOM20</serial-number></device-info>".utf8)
            model.select(candidate.device)
            await waitUntil { model.state == .connected }
        }
        LocalHTTP.deviceInfo = Data("<device-info><serial-number>LIVING10</serial-number><device-id>DEV10</device-id></device-info>".utf8)
        model.select(selected)
        await waitUntil { model.state == .connected }
        #expect(model.current?.rokuIdentity == identity)

        model.discovery.completedResults = [candidate]
        model.press(.back)
        await waitUntil { LocalHTTP.completions["/keypress/Back"] != nil }
        LocalHTTP.complete("/keypress/Back", status: nil)
        await waitUntil { model.isRelocating }
        await waitUntil { !model.isRelocating }

        switch scenario {
        case .alreadySaved:
            #expect(model.currentID == selected.id)
            #expect(model.devices.map(\.id) == [candidate.id, selected.id])
        case .unsavedLookalike:
            #expect(model.currentID == selected.id)
            #expect(model.devices.map(\.id) == [selected.id])
        case .moved:
            #expect(model.currentID == candidate.id)
            #expect(model.devices.map(\.id) == [candidate.id])
        }
    }

    @Test func failedJellyfinLaunchStaysVisibleAfterTheSameRokuMoves() async {
        LocalHTTP.reset()
        let model = AppModel()
        let identity = TVDevice.RokuIdentity(serialNumber: "LIVING10", deviceID: "DEV10")
        let saved = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.10", rokuIdentity: identity)
        let found = DiscoveredTV(name: "Roku TV", brand: .roku, host: "192.0.2.20", rokuIdentity: identity)
        defer {
            model.sceneDidEnterBackground()
            DeviceStore.currentID = nil
            LocalHTTP.reset()
        }
        LocalHTTP.deviceInfo = Data("<device-info><serial-number>LIVING10</serial-number><device-id>DEV10</device-id></device-info>".utf8)
        model.select(saved)
        await waitUntil { model.state == .connected }
        model.discovery.completedResults = [found]
        model.openJellyfinOnTV()
        await waitUntil { LocalHTTP.completions["/launch/592369"] != nil }
        LocalHTTP.complete("/launch/592369", status: nil)
        await waitUntil { model.jellyfinRokuLaunchUnconfirmed }
        await waitUntil { model.currentID == found.id && model.state == .connected }
        #expect(model.jellyfinRokuLaunchUnconfirmed)
        #expect(LocalHTTP.started == ["/launch/592369"])

        model.openJellyfinOnTV()
        #expect(model.jellyfinRokuLaunchUnconfirmed)
        await waitUntil { LocalHTTP.completions["/launch/592369"] != nil }
        LocalHTTP.complete("/launch/592369", status: 200)
        await waitUntil { !model.jellyfinRokuLaunchUnconfirmed }
    }

    @Test func supersededJellyfinRetryCannotClearThePreviousLaunchWarning() async {
        LocalHTTP.reset()
        let model = AppModel()
        let tv = TVDevice(name: "Roku", brand: .roku, host: "192.0.2.10")
        defer {
            model.forget(tv)
            LocalHTTP.reset()
        }
        model.select(tv)
        await waitUntil { model.state == .connected }
        let path = "/launch/592369"
        model.openJellyfinOnTV()
        await waitUntil { LocalHTTP.completions[path] != nil }
        LocalHTTP.complete(path, status: 404)
        await waitUntil { model.jellyfinRokuLaunchUnconfirmed }

        model.openJellyfinOnTV()
        await waitUntil { LocalHTTP.completions[path] != nil }
        #expect(model.launch(TVApp(name: "Netflix", launchID: "12")))
        LocalHTTP.complete(path, status: 200)
        await waitUntil { LocalHTTP.completions["/launch/12"] != nil }
        LocalHTTP.complete("/launch/12", status: 200)
        #expect(model.jellyfinRokuLaunchUnconfirmed)
    }

    @Test func pendingJellyfinLaunchBecomesUnconfirmedWhenTheSameRokuMoves() async {
        LocalHTTP.reset()
        let model = AppModel()
        let identity = TVDevice.RokuIdentity(serialNumber: "LIVING10", deviceID: "DEV10")
        let saved = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.10", rokuIdentity: identity)
        var moved = saved
        moved.host = "192.0.2.20"
        defer {
            DeviceStore.shared = nil
            model.sceneDidEnterBackground()
            DeviceStore.currentID = nil
            LocalHTTP.reset()
        }
        LocalHTTP.deviceInfo = Data("<device-info><serial-number>LIVING10</serial-number><device-id>DEV10</device-id></device-info>".utf8)
        model.select(saved)
        await waitUntil { model.state == .connected }
        let path = "/launch/592369"
        model.openJellyfinOnTV()
        await waitUntil { LocalHTTP.completions[path] != nil }
        #expect(!model.jellyfinRokuLaunchUnconfirmed)

        DeviceStore.shared = [moved]
        NotificationCenter.default.post(name: CloudSettings.didChange, object: nil,
                                        userInfo: ["keys": [CloudSettings.devices]])
        await waitUntil { model.currentID == moved.id && model.state == .connected }
        #expect(model.jellyfinRokuLaunchUnconfirmed)
        LocalHTTP.complete(path, status: 200)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(model.jellyfinRokuLaunchUnconfirmed)
        #expect(LocalHTTP.started == [path])
    }

    @Test(arguments: [true, false])
    func mismatchedRokuPreservesTheProfileUntilTheUserChoosesADevice(chooseReplacement: Bool) async {
        LocalHTTP.reset()
        let model = AppModel()
        let saved = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.10",
                             rokuIdentity: TVDevice.RokuIdentity(serialNumber: "OLD10", deviceID: nil))
        var replacement = saved
        replacement.rokuIdentity = TVDevice.RokuIdentity(serialNumber: "NEW20", deviceID: nil)
        var moved = saved
        moved.host = "192.0.2.20"
        defer {
            model.forget(saved)
            model.forget(moved)
            LocalHTTP.reset()
        }
        LocalHTTP.deviceInfo = Data("<device-info><serial-number>NEW20</serial-number></device-info>".utf8)
        model.select(saved)
        model.selectRemoteMode(.eyesFree)
        await waitUntil { model.currentID == nil }
        #expect(model.state == .idle)
        #expect(model.devices == [saved])
        #expect(RemoteModePreferences().mode(for: saved.id) == .eyesFree)
        #expect(!model.showsDiscoveredTV(saved))
        #expect(model.showsDiscoveredTV(replacement))
        #expect(!model.select(replacement))
        #expect(model.devices == [saved])

        #expect(model.jellyfin.deviceChanges.isEmpty)
        if chooseReplacement {
            #expect(model.select(replacement, replacing: saved))
            #expect(model.jellyfin.deviceChanges.last?.removed == [saved.id])
            await waitUntil { model.state == .connected }
            #expect(model.devices == [replacement])
            #expect(model.remoteControlMode == .standard)
        } else {
            LocalHTTP.deviceInfo = Data("<device-info><serial-number>OLD10</serial-number></device-info>".utf8)
            #expect(model.select(moved))
            #expect(model.jellyfin.deviceChanges.last?.moves == [saved.id: moved.id])
            await waitUntil { model.state == .connected }
            #expect(model.devices == [moved])
            #expect(model.remoteControlMode == .eyesFree)
            #expect(model.showsDiscoveredTV(replacement))
        }
    }

    enum RokuProbeReply: CaseIterable { case matching, complementary, conflictingSerial, conflictingDeviceID, disconnected }

    @Test(arguments: RokuProbeReply.allCases)
    func savedRokuWaitsForDeviceInfoBeforeDispatchingCommands(_ reply: RokuProbeReply) async {
        LocalHTTP.reset()
        LocalHTTP.delaysDeviceInfo = true
        let model = AppModel()
        let saved = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.30",
                             rokuIdentity: .init(serialNumber: "OLD30", deviceID: reply == .complementary ? nil : "DEVICE30"))
        defer { model.forget(saved); LocalHTTP.reset() }
        model.select(saved)
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        model.press(.home)
        model.type("Z")
        #expect(model.launch(TVApp(name: "Fixture", launchID: "123")))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(LocalHTTP.started.isEmpty)
        // If a premature Home was sent, let it return 200 just as a different Roku would.
        if LocalHTTP.completions["/keypress/Home"] != nil {
            LocalHTTP.complete("/keypress/Home")
            await Task.yield()
        }
        #expect(model.state == .connecting)
        #expect(!model.submitKeyboardDraft("Z"))

        switch reply {
        case .matching: LocalHTTP.deviceInfo = Data("<device-info><serial-number>OLD30</serial-number><device-id>DEVICE30</device-id></device-info>".utf8)
        case .complementary: LocalHTTP.deviceInfo = Data("<device-info><device-id>DEVICE30</device-id></device-info>".utf8)
        case .conflictingSerial: LocalHTTP.deviceInfo = Data("<device-info><serial-number>OTHER</serial-number><device-id>DEVICE30</device-id></device-info>".utf8)
        case .conflictingDeviceID: LocalHTTP.deviceInfo = Data("<device-info><serial-number>OLD30</serial-number><device-id>OTHER</device-id></device-info>".utf8)
        case .disconnected: model.sceneDidEnterBackground()
        }
        LocalHTTP.completeDeviceInfo()
        switch reply {
        case .conflictingSerial, .conflictingDeviceID, .disconnected:
            if reply != .disconnected { await waitUntil { model.currentID == nil } }
            try? await Task.sleep(for: .milliseconds(20))
            #expect(model.state == .idle)
            #expect(model.devices == [saved])
            #expect(LocalHTTP.started.isEmpty)
        case .matching, .complementary:
            await waitUntil { model.state == .connected }
            let expected = ["/keypress/Home", "/keypress/Lit_Z", "/launch/123"]
            for path in expected {
                await waitUntil { LocalHTTP.completions[path] != nil }
                LocalHTTP.complete(path)
            }
            #expect(LocalHTTP.started == expected)
            #expect(model.current?.rokuIdentity == (reply == .complementary
                ? .init(serialNumber: "OLD30", deviceID: "DEVICE30") : saved.rokuIdentity))
        }
        #expect(LocalHTTP.deviceInfoReads == 1)
    }

    @Test(arguments: [nil, "", "<device-info/>", "<device-info><serial-number>UNKNOWN</serial-number></device-info>",
                      "<html><serial-number>OLD32</serial-number></html>",
                      "<device-info><serial-number>OLD32</serial-number>"] as [String?])
    func savedRokuRetriesAFailedProbeOnlyForNewInput(_ invalidReply: String?) async {
        LocalHTTP.reset()
        LocalHTTP.delaysDeviceInfo = true
        let model = AppModel()
        let saved = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.32",
                             rokuIdentity: .init(serialNumber: "OLD32", deviceID: nil))
        defer { model.forget(saved); LocalHTTP.reset() }
        model.select(saved)
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        model.press(.home)
        if let invalidReply { LocalHTTP.deviceInfo = Data(invalidReply.utf8) }
        LocalHTTP.completeDeviceInfo(success: invalidReply != nil)
        await waitUntil { if case .failed = model.state { true } else { false } }
        #expect(LocalHTTP.started.isEmpty)
        #expect(!model.submitKeyboardDraft("Z"))
        model.press(.select)
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        #expect(LocalHTTP.deviceInfoReads == 2)
        #expect(LocalHTTP.started.isEmpty)
        LocalHTTP.deviceInfo = Data("<device-info><serial-number>OLD32</serial-number></device-info>".utf8)
        LocalHTTP.completeDeviceInfo()
        await waitUntil { LocalHTTP.completions["/keypress/Select"] != nil }
        LocalHTTP.complete("/keypress/Select")
        #expect(model.state == .connected)
        #expect(model.submitKeyboardDraft("Z"))
        await waitUntil { LocalHTTP.completions["/keypress/Lit_Z"] != nil }
        LocalHTTP.complete("/keypress/Lit_Z")
        #expect(LocalHTTP.started == ["/keypress/Select", "/keypress/Lit_Z"])
        #expect(LocalHTTP.deviceInfoReads == 2)
    }

    @Test func lateRokuDeviceInfoKeepsIdentityLearnedFromCloud() async {
        LocalHTTP.reset()
        LocalHTTP.delaysDeviceInfo = true
        let model = AppModel()
        let saved = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.33")
        defer {
            DeviceStore.shared = nil
            model.forget(saved)
            LocalHTTP.reset()
        }
        model.select(saved)
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        model.press(.home)
        await waitUntil { LocalHTTP.completions["/keypress/Home"] != nil }
        var shared = saved
        shared.rokuIdentity = TVDevice.RokuIdentity(serialNumber: "SERIAL33", deviceID: nil)
        DeviceStore.shared = [shared]
        NotificationCenter.default.post(name: CloudSettings.didChange, object: nil,
                                        userInfo: ["keys": [CloudSettings.devices]])
        #expect(model.current?.rokuIdentity == shared.rokuIdentity)
        LocalHTTP.complete("/keypress/Home")
        model.press(.back)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(LocalHTTP.started == ["/keypress/Home"])
        #expect(model.state == .connecting)
        LocalHTTP.deviceInfo = Data("<device-info><model-name>Roku player</model-name></device-info>".utf8)
        LocalHTTP.completeDeviceInfo()
        await waitUntil { if case .failed = model.state { true } else { false } }
        #expect(LocalHTTP.started == ["/keypress/Home"])
        #expect(model.current?.rokuIdentity == shared.rokuIdentity)

        model.press(.select)
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        LocalHTTP.deviceInfo = Data("<device-info><serial-number>SERIAL33</serial-number><model-name>Roku player</model-name></device-info>".utf8)
        LocalHTTP.completeDeviceInfo()
        await waitUntil { model.state == .connected }
        await waitUntil { LocalHTTP.completions["/keypress/Select"] != nil }
        LocalHTTP.complete("/keypress/Select")
        #expect(LocalHTTP.started == ["/keypress/Home", "/keypress/Select"])
        #expect(LocalHTTP.deviceInfoReads == 2)
        #expect(model.current?.model == "Roku player")
        #expect(model.current?.rokuIdentity == shared.rokuIdentity)
    }

    @Test(arguments: [false, true])
    func replacingTheDriverKeepsOnlyTheSameTVsDraft(move: Bool) async {
        LocalHTTP.reset()
        let model = AppModel()
        let identity = TVDevice.RokuIdentity(serialNumber: "LIVING10", deviceID: "DEV10")
        let tv = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.10", rokuIdentity: identity)
        var selected = tv
        if move { selected.host = "192.0.2.20" }
        let other = TVDevice(name: "Other TV", brand: .samsung, host: "192.0.2.30")
        defer {
            model.forget(selected)
            model.forget(other)
            LocalHTTP.reset()
        }
        LocalHTTP.deviceInfo = Data("<device-info><serial-number>LIVING10</serial-number><device-id>DEV10</device-id></device-info>".utf8)
        #expect(model.select(tv))
        await waitUntil { model.state == .connected }
        model.selectRemoteMode(.keyboard)
        model.keyboardDraft = "A draft"
        model.typed = "abc"
        #expect(model.select(selected))
        await waitUntil { model.state == .connected }
        #expect(model.remoteControlMode == .keyboard)
        #expect(model.keyboardDraft == "A draft")
        #expect(model.typed.isEmpty)
        model.typed = "x"
        model.typeClear()
        await waitUntil { LocalHTTP.started == ["/keypress/Backspace"] }
        LocalHTTP.complete("/keypress/Backspace")
        #expect(model.select(other))
        #expect(model.keyboardDraft.isEmpty)
    }

    @Test func liveClearCannotReplayDeletesIntoAnotherLGSession() throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let lg = TVDevice(name: "LG TV", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(lg) }
        #expect(model.select(lg))
        let socket = try #require(LocalWebSocket.instances.first)
        let registration = #"{"id":"register_0","type":"registered","payload":{}}"#
        socket.onText?(registration)
        model.keyboardDraft = "Keep this draft"
        model.type("abcdefghijkl")
        #expect(model.typed.count == 12)
        socket.peerClosed()
        #expect(model.state == .idle)
        #expect(!model.canClearTypedText)
        #expect(model.typed.isEmpty)
        #expect(model.keyboardDraft == "Keep this draft")
        model.typeClear()
        #expect(model.state == .idle)

        model.reconnect()
        let replacement = try #require(LocalWebSocket.instances.last)
        replacement.onText?(registration)
        #expect(model.canClearTypedText)
        model.typeClear()
        #expect(!replacement.sent.contains { $0.contains("deleteCharacters") })
        model.type("x")
        model.typeClear()
        #expect(replacement.sent.filter { $0.contains("deleteCharacters") }.count == 1)
    }

    @Test func offlineClearEditsOnlyTheComposeDraft() {
        let model = AppModel()
        let tv = TVDevice(name: "Samsung", brand: .samsung, host: "192.0.2.37")
        defer { model.forget(tv) }
        #expect(model.select(tv))
        #expect(!model.canSendKeyboardPadText)
        #expect(model.canClearTypedText)
        model.keyboardDraft = "Local draft"
        model.typeClear()
        #expect(model.keyboardDraft.isEmpty)
    }

    @Test func quickKeyboardOnFailedRokuReconnectsWithoutDispatchingUntilRetry() async {
        LocalHTTP.reset()
        let model = AppModel()
        let roku = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.34")
        defer { model.forget(roku); LocalHTTP.reset() }
        LocalHTTP.getResponse = { _, _ in nil }
        model.select(roku)
        await waitUntil { if case .failed = model.state { true } else { false } }

        LocalHTTP.getResponse = nil
        LocalHTTP.delaysDeviceInfo = true
        #expect(!model.submitKeyboardDraft("Z"))
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        LocalHTTP.completeDeviceInfo()
        await waitUntil { model.state == .connected }
        #expect(LocalHTTP.started.isEmpty)
        #expect(model.submitKeyboardDraft("Z"))
        await waitUntil { LocalHTTP.started == ["/keypress/Lit_Z"] }
        LocalHTTP.complete("/keypress/Lit_Z")
        #expect(model.typed.isEmpty)
    }

    @Test func quickKeyboardOnConnectingLGWaitsForRegistrationAndExplicitRetry() throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let lg = TVDevice(name: "LG TV", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(lg) }
        model.select(lg)
        let socket = try #require(LocalWebSocket.instances.first)
        #expect(model.state == .connecting)
        #expect(!model.submitKeyboardDraft("Z"))
        socket.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        #expect(model.state == .connected)
        #expect(!socket.sent.contains { $0.contains("insertText") })
        #expect(model.submitKeyboardDraft("Z"))
        #expect(socket.sent.filter { $0.contains("insertText") }.count == 1)
        #expect(model.typed.isEmpty)
    }

    @Test(arguments: [false, true], [false, true])
    func jellyfinPlayWaitsForTheExplicitLGOpen(fromApps: Bool, superseded: Bool) async throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let tv = TVDevice(name: "LG TV", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(tv) }
        #expect(model.select(tv))
        let socket = try #require(LocalWebSocket.instances.first)
        #expect(model.state == .connecting)
        if fromApps {
            let app = try #require(CatalogApp.jellyfin?.tvApp(for: .lg))
            #expect(model.launch(app))
        } else {
            #expect(model.openJellyfinOnTV())
        }
        let waitForOpen = try #require(model.jellyfin.onPlaybackRequest?(tv))
        let pendingPlay = Task { await waitForOpen() }
        #expect(socket.sent.allSatisfy { !$0.contains("system.launcher") })

        if superseded {
            #expect(model.launch(TVApp(name: "Plex", launchID: "cdp-30")))
        }
        socket.onText?(#"{"type":"registered","id":"register_0","payload":{}}"#)
        #expect((await pendingPlay.value != nil) == !superseded)
        let launches = socket.sent.filter { $0.contains("system.launcher") }
        #expect(launches.count == 1)
        #expect(launches.first?.contains(superseded ? "cdp-30" : "org.jellyfin.webos") == true)
    }

    @Test func quickKeyboardOnIdleSamsungReconnectsAndWaitsForExplicitRetry() throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let samsung = TVDevice(name: "Samsung TV", brand: .samsung, host: "192.0.2.36", token: "fixture")
        defer { model.forget(samsung) }
        model.select(samsung)
        let first = try #require(LocalWebSocket.instances.first)
        first.onText?(#"{"event":"ms.channel.connect"}"#)
        first.peerClosed()
        #expect(model.state == .idle)
        #expect(!model.submitKeyboardDraft("Z"))
        let second = try #require(LocalWebSocket.instances.last)
        #expect(second !== first)
        second.onText?(#"{"event":"ms.channel.connect"}"#)
        #expect(!second.sent.contains { $0.contains("SendInputString") })
        #expect(model.submitKeyboardDraft("Z"))
        #expect(second.sent.filter { $0.contains("SendInputString") }.count == 1)
        #expect(model.typed.isEmpty)
    }

    @Test(arguments: [true, false], [nil, "Saved Remote"] as [String?])
    func samsungDenialExplainsSettingsRoutesAndNamesTheRejectedClient(prompting: Bool, savedName: String?) throws {
        LocalWebSocket.instances = []
        let device = TVDevice(name: "Samsung", brand: .samsung, host: "192.0.2.40",
                              token: "old-token", samsungClientName: savedName)
        let driver = SamsungDriver(device: device)
        defer { driver.disconnect() }
        if prompting { driver.pair() }
        else { driver.connect() }

        let socket = try #require(LocalWebSocket.instances.last)
        let clientName = prompting ? AppBranding.name : (savedName ?? "Remote Lab")
        let query = URLComponents(url: socket.url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(query?.first { $0.name == "name" }?.value == Data(clientName.utf8).base64EncodedString())
        socket.onText?("{\"event\":\"ms.channel.unauthorized\"}")
        guard case .failed(let message) = driver.state else {
            Issue.record("Expected Samsung to show recovery instructions")
            return
        }
        #expect(message.contains("All Settings if available"))
        #expect(message.contains("Device Connection Manager under General, Connection or Connections"))
        #expect(message.contains("may be inside External Device Manager"))
        #expect(message.contains("look for “\(clientName)” and choose Allow"))
        #expect(driver.device.token == nil)
        #expect(driver.device.samsungClientName == nil)
    }

    @Test(arguments: ["legacy-token", ""])
    func samsungReconnectUsesTheNameAndTokenOfAnExistingPairing(_ token: String) throws {
        LocalWebSocket.instances = []
        let oldRecord = Data("""
            {"name":"Samsung","brand":"samsung","host":"192.0.2.40","token":"\(token)","isPaired":false}
            """.utf8)
        let saved = try JSONDecoder().decode(TVDevice.self, from: oldRecord)
        #expect(saved.samsungClientName == nil)
        let driver = SamsungDriver(device: saved)
        defer { driver.disconnect() }
        driver.connect()

        let socket = try #require(LocalWebSocket.instances.last)
        let query = URLComponents(url: socket.url, resolvingAgainstBaseURL: false)?.queryItems
        let encodedName = try #require(query?.first { $0.name == "name" }?.value)
        let clientName = Data(base64Encoded: encodedName).flatMap { String(data: $0, encoding: .utf8) }
        #expect(clientName == "Remote Lab")
        #expect(query?.first { $0.name == "token" }?.value == (token.isEmpty ? nil : token))
        #expect(driver.state == .connecting)
    }

    @Test(arguments: [false, true])
    func samsungExplicitPairingSavesTheNewNameForFutureConnections(_ tokenless: Bool) throws {
        LocalWebSocket.instances = []
        let saved = TVDevice(name: "Samsung", brand: .samsung, host: "192.0.2.40", token: "old-token")
        let driver = SamsungDriver(device: saved)
        driver.pair()
        let pairingSocket = try #require(LocalWebSocket.instances.last)
        let pairingQuery = URLComponents(url: pairingSocket.url, resolvingAgainstBaseURL: false)?.queryItems
        let encodedName = Data("Just a TV Remote".utf8).base64EncodedString()
        #expect(pairingQuery?.first { $0.name == "name" }?.value == encodedName)
        #expect(pairingQuery?.first { $0.name == "token" } == nil)
        #expect(driver.state == .pairing(.acceptOnTV))

        let payload = tokenless ? "{}" : "{\"token\":\"new-token\"}"
        pairingSocket.onText?("{\"event\":\"ms.channel.connect\",\"data\":\(payload)}")
        #expect(driver.device.samsungClientName == "Just a TV Remote")
        #expect(driver.device.token == (tokenless ? "" : "new-token"))
        let restored = try JSONDecoder().decode(TVDevice.self, from: JSONEncoder().encode(driver.device))
        driver.disconnect()

        let reconnecting = SamsungDriver(device: restored)
        defer { reconnecting.disconnect() }
        reconnecting.connect()
        let socket = try #require(LocalWebSocket.instances.last)
        let query = URLComponents(url: socket.url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(query?.first { $0.name == "name" }?.value == encodedName)
        #expect(query?.first { $0.name == "token" }?.value == (tokenless ? nil : "new-token"))
        #expect(reconnecting.state == .connecting)
    }

    @Test(arguments: [false, true])
    func samsungDropsPowerCheckAfterDisconnect(awake: Bool) async throws {
        let driver = samsungWithPowerProbe()
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        var reply: CheckedContinuation<Data?, Never>?
        LocalHTTP.getResponse = { _, _ in await withCheckedContinuation { reply = $0 } }
        driver.send(.power)
        let check = try #require(driver.powerCheck)
        await waitUntil { reply != nil }
        driver.disconnect()
        reply?.resume(returning: awake ? Data(#"{"device":{"PowerState":"on"}}"#.utf8) : nil)
        await check.value
        #expect(WakeOnLAN.wakeHosts.isEmpty)
        #expect(LocalWebSocket.instances.isEmpty)
        #expect(driver.state == .idle)
    }

    @Test(arguments: [false, true])
    func samsungSendsPowerOnTheReadyConnectionWhenProbeReturns(awake: Bool) async throws {
        let driver = samsungWithPowerProbe()
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        driver.connect()
        let socket = try #require(LocalWebSocket.instances.last)
        var reply: CheckedContinuation<Data?, Never>?
        LocalHTTP.getResponse = { _, _ in
            LocalHTTP.getResponse = nil
            return await withCheckedContinuation { reply = $0 }
        }
        driver.send(.power)
        let check = try #require(driver.powerCheck)
        await waitUntil { reply != nil }
        socket.onText?(#"{"event":"ms.channel.connect"}"#)
        reply?.resume(returning: awake ? Data(#"{"device":{"PowerState":"on"}}"#.utf8) : nil)
        await check.value
        #expect(socket.sent.filter { $0.contains("KEY_POWER") }.count == 1)
        #expect(WakeOnLAN.wakeHosts.isEmpty)

        socket.peerClosed()
        driver.connect()
        let replacement = try #require(LocalWebSocket.instances.last)
        replacement.onText?(#"{"event":"ms.channel.connect"}"#)
        #expect(!replacement.sent.contains { $0.contains("KEY_POWER") })
    }

    @Test func samsungCanStillWakeAnOfflineTV() async throws {
        let driver = samsungWithPowerProbe()
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        LocalHTTP.getResponse = { _, _ in nil }
        driver.send(.power)
        let check = try #require(driver.powerCheck)
        await check.value
        #expect(WakeOnLAN.wakeHosts == [driver.device.host])
    }

    private func samsungWithPowerProbe() -> SamsungDriver {
        LocalHTTP.reset()
        LocalWebSocket.instances = []
        WakeOnLAN.wakeHosts = []
        return SamsungDriver(device: TVDevice(name: "TV", brand: .samsung, host: "192.0.2.30",
                                              token: "test", macAddress: "02:00:00:00:00:01"))
    }

    @Test func switchingRokusKeepsTheSelectedTVsAppsWhenThePreviousReplyArrivesLast() async {
        LocalHTTP.reset()
        let livingRoom = TVDevice(name: "Living room", brand: .roku, host: "192.0.2.10")
        let bedroom = TVDevice(name: "Bedroom", brand: .roku, host: "192.0.2.20")
        let model = AppModel()
        defer {
            model.forget(livingRoom)
            model.forget(bedroom)
            LocalHTTP.reset()
        }
        model.select(livingRoom)
        await waitUntil { model.installedApps != nil }

        var livingRoomReply: CheckedContinuation<Data?, Never>?
        LocalHTTP.getResponse = { url, _ in
            guard url.path == "/query/apps" else { return LocalHTTP.deviceInfo }
            if url.host == livingRoom.host {
                return await withCheckedContinuation { livingRoomReply = $0 }
            }
            return Data(#"<apps><app id="200" type="appl">Bedroom app</app></apps>"#.utf8)
        }
        let firstRefresh = Task { await model.refreshApps() }
        await waitUntil { livingRoomReply != nil }
        model.select(bedroom)
        await waitUntil { model.installedApps?.first?.launchID == "200" }
        livingRoomReply?.resume(returning: Data(#"<apps><app id="100" type="appl">Living room app</app></apps>"#.utf8))
        await firstRefresh.value

        #expect(model.current?.id == bedroom.id)
        #expect(model.allApps.map(\.app.launchID) == ["200"])
    }

    @Test(arguments: [true, false])
    func lgChecksPlaybackDestinationWhenRegistrationFinishes(_ canceled: Bool) throws {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "LG", brand: .lg, host: "192.0.2.10", token: "paired"))
        defer { driver.disconnect() }
        var currentDestination = "Living Room"
        let app = TVApp(name: "Jellyfin", launchID: "org.jellyfin.webos")
        var dispatches = 0
        driver.launch(TVAppLaunch(app: app, isCurrent: { currentDestination == "Living Room" },
                                  onDispatch: { dispatches += 1 }))
        #expect(dispatches == 0)
        let control = try #require(LocalWebSocket.instances.last)
        if canceled { currentDestination = "Bedroom" }
        control.onText?(#"{"type":"registered","id":"register_0","payload":{}}"#)
        let launches = control.sent.compactMap(JSON.parse).filter { $0["uri"] as? String == "ssap://system.launcher/launch" }
        #expect(launches.count == (canceled ? 0 : 1))
        #expect(dispatches == launches.count)
    }

    @Test func rokuChecksPlaybackDestinationAfterEarlierKeysFinish() async {
        LocalHTTP.reset()
        let driver = RokuDriver(device: TVDevice(name: "Roku", brand: .roku, host: "192.0.2.10"))
        defer { driver.disconnect(); LocalHTTP.reset() }
        var currentDestination = "Living Room"
        driver.send(.home)
        await waitUntil { LocalHTTP.completions["/keypress/Home"] != nil }
        var dispatches = 0
        driver.launch(TVAppLaunch(app: TVApp(name: "Jellyfin", launchID: "592369"),
                                  isCurrent: { currentDestination == "Living Room" },
                                  onDispatch: { dispatches += 1 }))
        currentDestination = "Bedroom"
        driver.launch(TVApp(name: "Explicit app shortcut", launchID: "12"))
        LocalHTTP.complete("/keypress/Home")
        await waitUntil { LocalHTTP.completions["/launch/12"] != nil }
        #expect(!LocalHTTP.started.contains("/launch/592369"))
        #expect(dispatches == 0)
        LocalHTTP.complete("/launch/12")
    }

    @Test(arguments: [200, 202, 204, 403, 404, nil] as [Int?])
    func rokuReportsWhetherTheTVAcceptedTheAppLaunch(status: Int?) async {
        LocalHTTP.reset()
        let driver = RokuDriver(device: TVDevice(name: "Roku", brand: .roku, host: "192.0.2.10"))
        defer { driver.disconnect(); LocalHTTP.reset() }
        var results: [Bool] = []
        driver.launch(TVAppLaunch(app: TVApp(name: "Jellyfin", launchID: "592369"), isCurrent: { true },
                                  onRokuResult: { results.append($0) }))
        await waitUntil { LocalHTTP.completions["/launch/592369"] != nil }
        #expect(results.isEmpty)
        LocalHTTP.complete("/launch/592369", status: status)
        await waitUntil { !results.isEmpty }
        #expect(results == [[200, 202, 204].contains(status ?? 0)])
    }

    @Test func rokuDoesNotReportAnAppLaunchResultAfterTheDestinationChanges() async {
        LocalHTTP.reset()
        let driver = RokuDriver(device: TVDevice(name: "Roku", brand: .roku, host: "192.0.2.10"))
        defer { driver.disconnect(); LocalHTTP.reset() }
        var isCurrent = true
        var results: [Bool] = []
        driver.launch(TVAppLaunch(app: TVApp(name: "Jellyfin", launchID: "592369"), isCurrent: { isCurrent },
                                  onRokuResult: { results.append($0) }))
        await waitUntil { LocalHTTP.completions["/launch/592369"] != nil }
        isCurrent = false
        driver.send(.home)
        LocalHTTP.complete("/launch/592369", status: 404)
        await waitUntil { LocalHTTP.completions["/keypress/Home"] != nil }
        #expect(results.isEmpty)
        LocalHTTP.complete("/keypress/Home")
    }

    @Test func rokuDisconnectInvalidatesEveryQueuedNormalCommandAndOldResponse() async {
        let driver = await connectedRoku()
        driver.send(.up)
        await waitUntil { LocalHTTP.started.count == 1 }
        driver.send(.down)
        driver.send(.left)
        driver.disconnect()
        LocalHTTP.complete("/keypress/Up")
        try? await Task.sleep(for: .milliseconds(30))
        #expect(LocalHTTP.started == ["/keypress/Up"])
        #expect(driver.state == .idle)
        LocalHTTP.reset()
    }

    @Test func demoPowerHoldIsOnlyAvailableOnSamsung() {
        for brand in TVBrand.allCases {
            let demo = DemoDriver(device: TVDevice(name: "Demo", brand: brand, host: "127.0.0.1"))
            #expect(demo.supports(.power))
            #expect(demo.supports(.powerOff) == (brand == .samsung))
        }
    }

    private func connectedRoku(isTV: Bool? = nil, playerVolume: Bool? = nil, playerPower: Bool? = nil) async -> RokuDriver {
        LocalHTTP.reset()
        let tv = isTV.map { "<is-tv>\($0)</is-tv>" } ?? ""
        let volume = playerVolume.map { "<supports-audio-volume-control>\($0)</supports-audio-volume-control>" } ?? ""
        let power = playerPower.map { "<supports-tv-power-control>\($0)</supports-tv-power-control>" } ?? ""
        LocalHTTP.deviceInfo = Data("<device-info>\(tv)\(volume)\(power)</device-info>".utf8)
        let driver = RokuDriver(device: TVDevice(name: "Test Roku", brand: .roku, host: "192.0.2.10"))
        driver.connect()
        await waitUntil { driver.state == .connected }
        return driver
    }

    @Test(arguments: [nil, false, true] as [Bool?]) func rokuOnlySendsTunerCommandsToTVs(_ isTV: Bool?) async {
        let driver = await connectedRoku(isTV: isTV)
        #expect(driver.supports(.input) == (isTV == true))
        driver.send(.input)
        if isTV == true {
            await waitUntil { LocalHTTP.started == ["/keypress/InputTuner"] }
            LocalHTTP.complete("/keypress/InputTuner")
        } else {
            // A following supported command acts as a barrier in the same queue.
            driver.send(.back)
            await waitUntil { !LocalHTTP.started.isEmpty }
            #expect(LocalHTTP.started == ["/keypress/Back"])
            if let path = LocalHTTP.started.first { LocalHTTP.complete(path) }
        }
        driver.disconnect()
    }

    @Test(arguments: [nil, false, true] as [Bool?])
    func rokuHasOneOptionsKeyAndOmitsChannelsOnlyOnPlayers(_ isTV: Bool?) async {
        let driver = await connectedRoku(isTV: isTV)
        defer { driver.disconnect(); LocalHTTP.reset() }
        #expect(driver.supports(.info))
        #expect(!driver.supports(.menu))
        #expect(driver.supports(.search))
        #expect(driver.supports(.channelUp) == (isTV != false))
        #expect(driver.supports(.channelDown) == (isTV != false))
        driver.send(.menu)
        driver.send(.info)
        driver.send(.channelUp)
        driver.send(.channelDown)
        driver.send(.back)
        let channels = isTV == false ? [] : ["ChannelUp", "ChannelDown"]
        let expected = (["Info"] + channels + ["Back"]).map { "/keypress/" + $0 }
        for (index, path) in expected.enumerated() {
            await waitUntil { LocalHTTP.started.count > index }
            #expect(LocalHTTP.started.last == path)
            if let sent = LocalHTTP.started.last { LocalHTTP.complete(sent) }
        }
        #expect(LocalHTTP.started == expected)
    }

    @Test(arguments: [nil, false, true] as [Bool?], [false, true])
    func rokuPlayerPowerIsIndependentOfVolume(_ power: Bool?, _ volume: Bool) async {
        let driver = await connectedRoku(isTV: false, playerVolume: volume, playerPower: power)
        defer { driver.disconnect(); LocalHTTP.reset() }
        #expect(driver.supports(.power) == (power != false))
        #expect(driver.supports(.volumeUp) == volume)
        #expect(driver.supports(.mute) == volume)
        driver.send(.power)
        driver.send(.back)
        await waitUntil { !LocalHTTP.started.isEmpty }
        if power != false {
            #expect(LocalHTTP.started == ["/keypress/Power"])
            LocalHTTP.complete("/keypress/Power")
            await waitUntil { LocalHTTP.started.count == 2 }
        }
        #expect(LocalHTTP.started.last == "/keypress/Back")
        LocalHTTP.complete("/keypress/Back")
    }

    @Test(arguments: [nil, false, true] as [Bool?]) func rokuPlayerUsesReportedAudioCapability(_ playerVolume: Bool?) async {
        let driver = await connectedRoku(isTV: false, playerVolume: playerVolume)
        defer { driver.disconnect() }
        for key in [RemoteKey.volumeUp, .volumeDown, .mute] {
            #expect(driver.supports(key) == (playerVolume != false))
        }
        driver.send(.mute)
        driver.send(.back)
        await waitUntil { !LocalHTTP.started.isEmpty }
        if playerVolume != false {
            #expect(LocalHTTP.started == ["/keypress/VolumeMute"])
            LocalHTTP.complete("/keypress/VolumeMute")
            await waitUntil { LocalHTTP.started.count == 2 }
        } else {
            #expect(LocalHTTP.started == ["/keypress/Back"])
        }
        #expect(LocalHTTP.started.last == "/keypress/Back")
        LocalHTTP.complete("/keypress/Back")
    }

    @Test func rokuTVKeepsPowerAndVolumeWhenPlayerFlagsAreFalse() async {
        let driver = await connectedRoku(isTV: true, playerVolume: false, playerPower: false)
        #expect(driver.supports(.input))
        #expect(driver.supports(.power))
        #expect(driver.supports(.mute))
        driver.disconnect()
    }

    @Test func powerObserverRefreshesWhenLeavingAPlayerWithoutPower() async {
        LocalHTTP.reset()
        LocalHTTP.deviceInfo = Data("<device-info><is-tv>false</is-tv><supports-tv-power-control>false</supports-tv-power-control></device-info>".utf8)
        let model = AppModel()
        let player = TVDevice(name: "Player", brand: .roku, host: "192.0.2.10")
        let tv = TVDevice(name: "TV", brand: .lg, host: "192.0.2.20", token: "paired")
        defer {
            model.forget(player)
            model.forget(tv)
            LocalHTTP.reset()
        }
        model.select(player)
        await waitUntil { model.state.isConnected }
        await confirmation("Power observes the replacement driver") { changed in
            let hasPower = withObservationTracking {
                model.supports(.power)
            } onChange: {
                changed()
            }
            #expect(!hasPower)
            model.select(tv)
            #expect(model.supports(.power))
        }
    }

    @Test func rokuTunerCapabilityNotifiesAfterKeypressConnectsFirst() async {
        LocalHTTP.reset()
        LocalHTTP.delaysDeviceInfo = true
        LocalHTTP.deviceInfo = Data("<device-info><user-device-name>Test Roku</user-device-name><is-tv>true</is-tv></device-info>".utf8)
        let driver = RokuDriver(device: TVDevice(name: "Test Roku", brand: .roku, host: "192.0.2.10"))
        driver.connect()
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        LocalHTTP.complete("/keypress/Home")
        await waitUntil { driver.state == .connected }

        await confirmation("The view is notified when tuner support becomes known") { changed in
            let supportsTuner = withObservationTracking {
                driver.supports(.input)
            } onChange: {
                changed()
            }
            #expect(!supportsTuner)
            LocalHTTP.completeDeviceInfo()
            await waitUntil { driver.supports(.input) }
            #expect(driver.state == .connected)
        }
        driver.disconnect()
    }

    @Test(arguments: [false, true])
    func rokuRetriesDeviceInfoOnceWhenCommandsProveReachability(_ homeSucceedsFirst: Bool) async {
        LocalHTTP.reset()
        LocalHTTP.delaysDeviceInfo = true
        LocalHTTP.deviceInfo = Data("<device-info><is-tv>true</is-tv></device-info>".utf8)
        let driver = RokuDriver(device: TVDevice(name: "Test Roku", brand: .roku, host: "192.0.2.10"))
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        driver.connect()
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        if !homeSucceedsFirst {
            LocalHTTP.completeDeviceInfo(success: false)
            await waitUntil { if case .failed = driver.state { true } else { false } }
            #expect(LocalHTTP.deviceInfoReads == 1)
        }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        LocalHTTP.complete("/keypress/Home")
        await waitUntil { driver.state == .connected }
        if homeSucceedsFirst {
            #expect(LocalHTTP.deviceInfoReads == 1)
            LocalHTTP.completeDeviceInfo(success: false)
        }
        await waitUntil { LocalHTTP.deviceInfoReads == 2 && LocalHTTP.deviceInfoRequest != nil }
        #expect(driver.state == .connected)
        #expect(!driver.supports(.input))

        // A pending lookup must leave the command queue free and must not start another read.
        driver.send(.back)
        await waitUntil { LocalHTTP.started == ["/keypress/Home", "/keypress/Back"] }
        LocalHTTP.complete("/keypress/Back")
        LocalHTTP.completeDeviceInfo()
        await waitUntil { driver.supports(.input) }
        #expect(LocalHTTP.deviceInfoReads == 2)
        #expect(driver.state == .connected)
    }

    @Test func rokuKeepsConfirmedVolumeSupportWhenTheRetryFailsOrTheFieldIsMissing() async {
        let driver = await connectedRoku(isTV: false, playerVolume: false)
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        #expect(!driver.supports(.volumeUp))
        LocalHTTP.delaysDeviceInfo = true
        driver.connect()
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        LocalHTTP.completeDeviceInfo(success: false)
        await waitUntil { if case .failed = driver.state { true } else { false } }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        LocalHTTP.complete("/keypress/Home")
        await waitUntil { LocalHTTP.deviceInfoReads == 3 && LocalHTTP.deviceInfoRequest != nil }
        LocalHTTP.completeDeviceInfo(success: false)

        driver.send(.back)
        driver.send(.select)
        await waitUntil { LocalHTTP.started.last == "/keypress/Back" }
        LocalHTTP.complete("/keypress/Back")
        await waitUntil { LocalHTTP.started.last == "/keypress/Select" }
        LocalHTTP.complete("/keypress/Select")
        #expect(LocalHTTP.deviceInfoReads == 3)
        #expect(LocalHTTP.deviceInfoRequest == nil)
        #expect(driver.state == .connected)
        #expect(!driver.supports(.volumeUp))

        LocalHTTP.deviceInfo = Data("<device-info><is-tv>false</is-tv></device-info>".utf8)
        driver.connect()
        await waitUntil { LocalHTTP.deviceInfoReads == 4 && LocalHTTP.deviceInfoRequest != nil }
        LocalHTTP.completeDeviceInfo()
        await waitUntil { driver.state == .connected }
        #expect(!driver.supports(.volumeUp))
    }

    @Test func rokuDropsUnsupportedCommandsQueuedBeforeDeviceInfoArrives() async {
        let driver = await connectedRoku()
        LocalHTTP.delaysDeviceInfo = true
        LocalHTTP.deviceInfo = Data("""
            <device-info><is-tv>false</is-tv>
            <supports-tv-power-control>false</supports-tv-power-control>
            <supports-audio-volume-control>false</supports-audio-volume-control></device-info>
            """.utf8)
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        driver.connect()
        await waitUntil { LocalHTTP.deviceInfoRequest != nil }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        #expect(driver.supports(.mute))
        #expect(driver.supports(.power))
        #expect(driver.supports(.channelUp))
        driver.send(.mute)
        driver.send(.power)
        driver.send(.channelUp)
        driver.send(.back)
        LocalHTTP.completeDeviceInfo()
        await waitUntil { !driver.supports(.mute) }
        #expect(!driver.supports(.power))
        #expect(!driver.supports(.channelUp))
        LocalHTTP.complete("/keypress/Home")
        await waitUntil { LocalHTTP.started.count == 2 }
        #expect(LocalHTTP.started == ["/keypress/Home", "/keypress/Back"])
        LocalHTTP.complete("/keypress/Back")
    }

    @Test func rokuReportsTimeoutAfterDirectionalLift() async {
        let driver = await connectedRoku()
        let sender = JoystickSender(send: { key, request in
            await driver.sendInteractive(key, request: request)
        })
        sender.hold(.right)
        await waitUntil { LocalHTTP.started == ["/keypress/Right"] }
        sender.release()
        LocalHTTP.complete("/keypress/Right", status: nil)
        await waitUntil { if case .failed = driver.state { return true }; return false }
        #expect(driver.state == .failed("Couldn't reach the Roku."))
        #expect(LocalHTTP.started == ["/keypress/Right"])
        sender.stop()
        driver.disconnect()
    }

    @Test func rokuReportsAccessDeniedAfterDirectionalLift() async {
        let driver = await connectedRoku()
        let sender = JoystickSender(send: { key, request in
            await driver.sendInteractive(key, request: request)
        })
        sender.hold(.right)
        await waitUntil { LocalHTTP.started == ["/keypress/Right"] }
        sender.release()
        LocalHTTP.complete("/keypress/Right", status: 403)
        await waitUntil { if case .failed = driver.state { return true }; return false }
        if case .failed(let message) = driver.state {
            #expect(message.contains("blocking remote apps"))
            #expect(message.contains("Enabled under Control by mobile apps if available"))
            #expect(message.contains("Network access under Control by mobile apps or External Control and choose Default"))
            #expect(message.contains("If your local network uses public IP addresses, choose Permissive in the older Network access menu"))
        } else { Issue.record("The current connection failure was hidden by input cancellation") }
        sender.stop()
        driver.disconnect()
    }

    @Test func rokuIgnoresOldFailureAfterAReplacementConnection() async {
        let driver = await connectedRoku()
        let request = RemoteInputRequest()
        let operation = Task { await driver.sendInteractive(.right, request: request) }
        await waitUntil { LocalHTTP.started.count == 1 }
        driver.connect()
        await waitUntil { driver.state == .connected }
        LocalHTTP.complete("/keypress/Right", status: nil)
        await operation.value
        #expect(driver.state == .connected)
        driver.disconnect()
    }

    @Test func rokuDoesNotReportLocalTaskCancellationAsATVFailure() async {
        let driver = await connectedRoku()
        let operation = Task { await driver.sendInteractive(.right, request: RemoteInputRequest()) }
        await waitUntil { LocalHTTP.started.count == 1 }
        operation.cancel()
        LocalHTTP.complete("/keypress/Right", status: nil)
        await operation.value
        #expect(driver.state == .connected)
        driver.disconnect()
    }

    @Test func rokuNormalAndInteractiveCommandsShareTheirOrder() async {
        let driver = await connectedRoku()
        driver.send(.up)
        await waitUntil { LocalHTTP.started.count == 1 }
        driver.send(.down)
        let request = RemoteInputRequest()
        let interactive = Task { await driver.sendInteractive(.back, request: request) }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(LocalHTTP.started == ["/keypress/Up"])
        LocalHTTP.complete("/keypress/Up")
        await waitUntil { LocalHTTP.started.count == 2 }
        #expect(LocalHTTP.started.last == "/keypress/Down")
        LocalHTTP.complete("/keypress/Down")
        await waitUntil { LocalHTTP.started.count == 3 }
        #expect(LocalHTTP.started == ["/keypress/Up", "/keypress/Down", "/keypress/Back"])
        LocalHTTP.complete("/keypress/Back")
        await interactive.value
        #expect(LocalHTTP.completions.isEmpty)
    }

    @Test func rokuOnlyAccountsForDeleteAtActualDispatch() async {
        let driver = await connectedRoku(isTV: false)
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        var dispatched = 0
        let queued = RemoteInputRequest()
        queued.onDispatch = { dispatched += 1 }
        let staleOperation = Task { await driver.sendInteractive(.backspace, request: queued) }
        await Task.yield()
        queued.cancel()
        LocalHTTP.complete("/keypress/Home")
        await staleOperation.value
        #expect(dispatched == 0)
        #expect(LocalHTTP.started == ["/keypress/Home"])

        let active = RemoteInputRequest()
        active.onDispatch = { dispatched += 1 }
        let operation = Task { await driver.sendInteractive(.backspace, request: active) }
        await waitUntil { LocalHTTP.started.last == "/keypress/Backspace" }
        #expect(dispatched == 1)
        active.cancel()
        LocalHTTP.complete("/keypress/Backspace")
        await operation.value
        #expect(dispatched == 1)
    }

    @Test func rokuFinishesTheDispatchedRepeatBeforeTheNextDeliberateCommand() async {
        let driver = await connectedRoku(isTV: false)
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        let request = RemoteInputRequest(isRepeat: true)
        let repeatOperation = Task { await driver.sendInteractive(.backspace, request: request) }
        await waitUntil { LocalHTTP.started == ["/keypress/Backspace"] }
        request.cancel()
        driver.send(.back)
        await Task.yield()
        #expect(LocalHTTP.started == ["/keypress/Backspace"])
        LocalHTTP.complete("/keypress/Backspace", status: 403)
        await repeatOperation.value
        if case .failed(let message) = driver.state {
            #expect(message.contains("blocking remote apps"))
        } else { Issue.record("Lift suppressed the accepted command's HTTP response") }
        await waitUntil { LocalHTTP.started == ["/keypress/Backspace", "/keypress/Back"] }
        LocalHTTP.complete("/keypress/Back")
    }

    @Test func rokuDropsARepeatWhenItsRemoteContextChangesWhileQueued() async {
        let driver = await connectedRoku(isTV: false)
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        var isCurrent = true
        let request = RemoteInputRequest(isRepeat: true, isCurrent: { isCurrent })
        let repeatOperation = Task { await driver.sendInteractive(.fastForward, request: request) }
        await Task.yield()
        isCurrent = false
        LocalHTTP.complete("/keypress/Home")
        await repeatOperation.value
        #expect(LocalHTTP.started == ["/keypress/Home"])
    }

    @Test func rokuDropsAQueuedRepeatWhenAppsSheetOpens() async {
        let driver = await connectedRoku(isTV: false)
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        var availability = RemoteInputAvailability(state: .connected)
        let request = RemoteInputRequest(isRepeat: true, isCurrent: { availability.allowsCommands })
        let repeatOperation = Task { await driver.sendInteractive(.backspace, request: request) }
        await Task.yield()
        availability.showingApps = true
        LocalHTTP.complete("/keypress/Home")
        await repeatOperation.value
        #expect(LocalHTTP.started == ["/keypress/Home"])
    }

    @Test func rokuDropsAQueuedRepeatAfterItsHoldDeadline() async {
        let driver = await connectedRoku(isTV: false)
        defer {
            driver.disconnect()
            LocalHTTP.reset()
        }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        let deadline = ContinuousClock.now + .milliseconds(50)
        let request = RemoteInputRequest(isRepeat: true, deadline: deadline)
        let repeatOperation = Task { await driver.sendInteractive(.fastForward, request: request) }
        try? await ContinuousClock().sleep(until: deadline)
        #expect(!request.canDispatch)
        driver.send(.back)
        LocalHTTP.complete("/keypress/Home")
        await waitUntil { LocalHTTP.started.count == 2 }
        #expect(LocalHTTP.started == ["/keypress/Home", "/keypress/Back"])
        if let started = LocalHTTP.started.last { LocalHTTP.complete(started) }
        await repeatOperation.value
    }

    @Test func rokuDiscardsAQueuedDuoRepeatAcrossConnectionLossAndAllowsTheNextTick() async {
        let driver = await connectedRoku()
        defer { driver.disconnect() }
        driver.send(.home)
        await waitUntil { LocalHTTP.started == ["/keypress/Home"] }
        driver.send(.back)

        let request = RemoteInputRequest(isRepeat: true, requiresCurrentConnection: true)
        var repeatStarted = false
        var repeatFinished = false
        let stale = Task {
            repeatStarted = true
            await driver.sendInteractive(.fastForward, request: request)
            repeatFinished = true
        }
        await waitUntil { repeatStarted }
        LocalHTTP.complete("/keypress/Home", status: nil)
        await waitUntil { LocalHTTP.started == ["/keypress/Home", "/keypress/Back"] }
        #expect(driver.state == .failed("Couldn't reach the Roku."))
        LocalHTTP.complete("/keypress/Back")
        await waitUntil { repeatFinished || LocalHTTP.started.count > 2 }
        #expect(LocalHTTP.started == ["/keypress/Home", "/keypress/Back"])
        LocalHTTP.complete("/keypress/Fwd")
        await stale.value
        #expect(driver.state == .connected)

        let priorCount = LocalHTTP.started.count
        let fresh = Task { await driver.sendInteractive(.fastForward, request: request) }
        await waitUntil { LocalHTTP.started.count > priorCount }
        LocalHTTP.complete("/keypress/Fwd")
        await fresh.value
        #expect(LocalHTTP.started == ["/keypress/Home", "/keypress/Back", "/keypress/Fwd"])
    }

    @Test func rokuDropsReleasedJoystickInputWaitingBehindNormalCommands() async {
        let driver = await connectedRoku()
        driver.send(.up)
        await waitUntil { LocalHTTP.started.count == 1 }
        let request = RemoteInputRequest()
        let interactive = Task { await driver.sendInteractive(.right, request: request) }
        try? await Task.sleep(for: .milliseconds(20))
        request.cancel()
        LocalHTTP.complete("/keypress/Up")
        await interactive.value
        #expect(LocalHTTP.started == ["/keypress/Up"])
        #expect(driver.state == .connected)
    }

    @Test func rokuAllowsTheNextNormalCommandAfterDiscardingStaleInput() async {
        let driver = await connectedRoku()
        driver.send(.up)
        await waitUntil { LocalHTTP.started.count == 1 }
        let request = RemoteInputRequest()
        let interactive = Task { await driver.sendInteractive(.right, request: request) }
        try? await Task.sleep(for: .milliseconds(20))
        driver.send(.back)
        request.cancel()
        LocalHTTP.complete("/keypress/Up")
        await interactive.value
        await waitUntil { LocalHTTP.started.count == 2 }
        #expect(LocalHTTP.started == ["/keypress/Up", "/keypress/Back"])
        LocalHTTP.complete("/keypress/Back")
        await waitUntil { LocalHTTP.completions.isEmpty }
    }

    @Test func acceptedOKSurvivesLiftWhileStaleRokuMovementIsDiscarded() async {
        let driver = await connectedRoku()
        driver.send(.up)
        await waitUntil { LocalHTTP.started.count == 1 }
        let sender = JoystickSender(send: { key, request in
            await driver.sendInteractive(key, request: request)
        })
        sender.hold(.right)
        try? await Task.sleep(for: .milliseconds(20))
        sender.release()
        sender.press(.select)
        sender.release()
        LocalHTTP.complete("/keypress/Up")
        await waitUntil { LocalHTTP.started.count == 2 }
        #expect(LocalHTTP.started == ["/keypress/Up", "/keypress/Select"])
        LocalHTTP.complete("/keypress/Select")
        await waitUntil { LocalHTTP.completions.isEmpty }
        sender.stop()
    }

    @Test func rokuRetainsActiveOKWhenTheNextGestureBegins() async {
        let driver = await connectedRoku()
        driver.send(.up)
        await waitUntil { LocalHTTP.started.count == 1 }
        var accepted: RemoteInputRequest?
        let sender = JoystickSender(send: { key, request in
            if key == .select { accepted = request }
            await driver.sendInteractive(key, request: request)
        })
        sender.press(.select)
        sender.release()
        await waitUntil { accepted != nil }
        sender.hold(.right)
        #expect(accepted?.isCancelled == false)
        LocalHTTP.complete("/keypress/Up")
        await waitUntil { LocalHTTP.started.count == 2 }
        #expect(LocalHTTP.started == ["/keypress/Up", "/keypress/Select"])
        LocalHTTP.complete("/keypress/Select")
        await waitUntil { LocalHTTP.started.count == 3 }
        #expect(LocalHTTP.started == ["/keypress/Up", "/keypress/Select", "/keypress/Right"])
        sender.release()
        LocalHTTP.complete("/keypress/Right")
        await waitUntil { LocalHTTP.completions.isEmpty }
        sender.stop()
    }

    @Test func cancelledRokuResponseCannotRestoreDisconnectedState() async {
        let driver = await connectedRoku()
        let request = RemoteInputRequest()
        let interactive = Task { await driver.sendInteractive(.right, request: request) }
        await waitUntil { LocalHTTP.started.count == 1 }
        request.cancel()
        driver.disconnect()
        LocalHTTP.complete("/keypress/Right")
        await interactive.value
        #expect(driver.state == .idle)
    }

    private func connectLG() -> (LGDriver, LocalWebSocket, LocalWebSocket) {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        driver.connect()
        let control = LocalWebSocket.instances.last!
        control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        respondToPointerRequest(control)
        return (driver, control, LocalWebSocket.instances.last!)
    }

    private func respondToPointerRequest(_ control: LocalWebSocket) {
        let request = JSON.parse(control.sent.last!)!
        let id = request["id"] as! String
        control.onText?("{\"id\":\"\(id)\",\"payload\":{\"socketPath\":\"ws://192.0.2.20/pointer\"}}")
    }

    private func answerLG(_ socket: LocalWebSocket, endpoint: String, payload: String,
                          type: String = "response") async throws -> [String: Any] {
        func request() -> [String: Any]? {
            socket.sent.compactMap { JSON.parse($0) }.last { $0["uri"] as? String == "ssap://" + endpoint }
        }
        await waitUntil { request() != nil }
        let message = try #require(request())
        let id = try #require(message["id"] as? String)
        socket.onText?(#"{"id":"\#(id)","type":"\#(type)","payload":\#(payload)}"#)
        return message["payload"] as? [String: Any] ?? [:]
    }

    @Test func lgSearchSendsOnePointerButtonWhileInputStaysLocal() {
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }
        let initial = control.sent
        driver.send(.input)
        #expect(pointer.sent.isEmpty)
        driver.send(.search)
        #expect(pointer.sent == ["type:button\nname:SEARCH\n\n"])
        #expect(control.sent == initial)
    }

    @Test func lgSearchDoesNotSurviveFailedRegistrationOrPointerRejection() async throws {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "LG", brand: .lg, host: "192.0.2.35", token: "fixture"))
        defer { driver.disconnect() }
        driver.send(.search)
        let first = try #require(LocalWebSocket.instances.first)
        first.peerClosed()
        driver.send(.volumeUp)
        let control = try #require(LocalWebSocket.instances.last)
        control.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        respondToPointerRequest(control)
        let pointer = try #require(LocalWebSocket.instances.last)
        #expect(pointer.sent == ["type:button\nname:VOLUMEUP\n\n"])
        pointer.peerClosed()
        driver.send(.search)
        _ = try await answerLG(control, endpoint: "com.webos.service.networkinput/getPointerInputSocket",
                               payload: #"{"returnValue":false}"#)
        driver.send(.volumeDown)
        respondToPointerRequest(control)
        #expect(LocalWebSocket.instances.last?.sent == ["type:button\nname:VOLUMEDOWN\n\n"])
    }

    @Test(arguments: [false, true])
    func lgSearchWaitsForThePointerUnlessSupersededByALaunch(_ launch: Bool) {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        let (driver, control, pointer) = connectLG()
        defer {
            driver.disconnect()
            LocalWebSocket.delayedOpenPaths = []
        }
        driver.send(.search)
        #expect(!driver.sendText("old field"))
        #expect(lgText(on: control).isEmpty)
        if launch {
            driver.launch(TVAppLaunch(app: TVApp(name: "Other", launchID: "other"), isCurrent: { true }))
        }
        pointer.completeHandshake()
        #expect(pointer.sent == (launch ? [] : ["type:button\nname:SEARCH\n\n"]))
        #expect(driver.sendText("new field"))
    }

    @Test func lgReadsInputsOnlyOnDemandAndSwitchesByExactPortID() async throws {
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }
        let demo = DemoDriver(device: driver.device)
        for key: RemoteKey in [.input, .search, .menu, .info] {
            #expect(driver.supports(key) == demo.supports(key))
        }
        #expect(driver.supports(.input))
        #expect(driver.supports(.search))
        #expect(!control.sent.contains { $0.contains("getExternalInputList") })
        let read = Task { await driver.externalInputs() }
        _ = try await answerLG(control, endpoint: "tv/getExternalInputList", payload: #"""
            {"returnValue":true,"devices":[
              {"id":"HDMI_1","appId":"hdmi1","label":"  Console  ","connected":true},
              {"id":"HDMI_2","appId":"hdmi2","label":"HDMI 2","connected":true},
              {"id":"AV_1","label":"VCR","connected":false},
              {"id":"HDMI_1"},{"id":"  "},{"label":"Broken"}]}
            """#)
        _ = try await answerLG(control, endpoint: "com.webos.applicationManager/getForegroundAppInfo",
                               payload: #"{"returnValue":true,"appId":"hdmi2"}"#)
        let result = await read.value
        let inputs = try #require(result)
        #expect(inputs == [
            TVInput(id: "HDMI_1", port: "HDMI 1", name: "Console", isCurrent: false),
            TVInput(id: "HDMI_2", port: "HDMI 2", name: nil, isCurrent: true),
            TVInput(id: "AV_1", port: "AV 1", name: "VCR", isCurrent: false),
        ])
        #expect(!control.sent.contains { $0.contains("switchInput") })
        let change = Task { await driver.switchInput(to: inputs[0]) }
        let payload = try await answerLG(control, endpoint: "tv/switchInput", payload: #"{"returnValue":true}"#)
        #expect(payload["inputId"] as? String == "HDMI_1")
        #expect(await change.value == .switched)
        #expect(control.sent.filter { $0.contains("switchInput") }.count == 1)
        #expect(pointer.sent.isEmpty)
    }

    @Test func lgInputPickerDoesNotGuessCurrentPortOrAssumeSuccessfulSwitch() async throws {
        let (driver, control, _) = connectLG()
        defer { driver.disconnect() }
        let read = Task { await driver.externalInputs() }
        _ = try await answerLG(control, endpoint: "tv/getExternalInputList",
                               payload: #"{"devices":[{"id":"HDMI1","appId":"hdmi1","connected":true}]}"#)
        _ = try await answerLG(control, endpoint: "com.webos.applicationManager/getForegroundAppInfo",
                               payload: #"{"returnValue":false}"#, type: "error")
        let result = await read.value
        let input = try #require(result?.first)
        #expect(input.port == "HDMI 1")
        #expect(!input.isCurrent)
        let change = Task { await driver.switchInput(to: input) }
        _ = try await answerLG(control, endpoint: "tv/switchInput", payload: #"{"returnValue":false}"#)
        #expect(await change.value == .rejected)
        let ambiguous = LGDriver.parseInputs([["id": "HDMI_1", "appId": "tv"], ["id": "AV", "appId": "tv"]],
                                             foreground: "tv")
        #expect(!ambiguous.contains { $0.isCurrent })
    }

    @Test func lgMarksOneValidPortDespiteDuplicateOrMalformedRecords() {
        let rows: [[String: Any]] = [
            ["id": "HDMI_1", "label": "Console"], ["id": "HDMI_1", "appId": "hdmi1"],
            ["id": "HDMI_1", "appId": "hdmi1"], ["appId": "hdmi1"], ["id": "  ", "appId": "hdmi1"],
        ]
        #expect(LGDriver.parseInputs(rows, foreground: "hdmi1") == [
            TVInput(id: "HDMI_1", port: "HDMI 1", name: "Console", isCurrent: true)
        ])
        let ambiguous = rows + [["id": "HDMI_2", "appId": "hdmi1"]]
        #expect(!LGDriver.parseInputs(ambiguous, foreground: "hdmi1").contains { $0.isCurrent })
    }

    @Test func lgSwitchTimeoutNeverResendsOrAcceptsALateAcknowledgement() async throws {
        let (driver, control, _) = connectLG()
        defer { driver.disconnect() }
        let input = TVInput(id: "HDMI_2", port: "HDMI 2", name: nil, isCurrent: false)
        #expect(await driver.switchInput(to: input) == .unconfirmed)
        let read = Task { await driver.externalInputs() }
        _ = try await answerLG(control, endpoint: "tv/switchInput", payload: #"{"returnValue":true}"#)
        _ = try await answerLG(control, endpoint: "tv/getExternalInputList",
                               payload: #"{"devices":[{"id":"HDMI_2","appId":"hdmi2"}]}"#)
        _ = try await answerLG(control, endpoint: "com.webos.applicationManager/getForegroundAppInfo",
                               payload: #"{"appId":"hdmi2"}"#)
        #expect(await read.value?.first?.isCurrent == true)
        #expect(control.sent.filter { $0.contains("switchInput") }.count == 1)
    }

    @Test func lgInputRequestsEndOnCancellationAndDisconnect() async {
        let (driver, control, _) = connectLG()
        let read = Task { await driver.externalInputs() }
        await waitUntil { control.sent.contains { $0.contains("getExternalInputList") } }
        read.cancel()
        #expect(await read.value == nil)
        let input = TVInput(id: "HDMI_1", port: "HDMI 1", name: nil, isCurrent: false)
        let change = Task { await driver.switchInput(to: input) }
        await waitUntil { control.sent.contains { $0.contains("switchInput") } }
        control.peerClosed()
        #expect(await change.value == .unconfirmed)
        #expect(await driver.switchInput(to: input) == .rejected)
        #expect(control.sent.filter { $0.contains("switchInput") }.count == 1)
        #expect(LocalWebSocket.instances.count == 2)
    }

    @Test func lgDistinguishesEmptyInputListsFromWebOSErrorReplies() async throws {
        for error in [true, false] {
            let (driver, control, _) = connectLG()
            defer { driver.disconnect() }
            let read = Task { await driver.externalInputs() }
            _ = try await answerLG(control, endpoint: "tv/getExternalInputList",
                                   payload: #"{"devices":[]}"#, type: error ? "error" : "response")
            let inputs = await read.value
            #expect(inputs == (error ? nil : []))
            #expect(!control.sent.contains { $0.contains("getForegroundAppInfo") })
            #expect(!control.sent.contains { $0.contains("switchInput") })
        }
    }

    @Test func lgInputsWaitForExplicitPairing() throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let lg = TVDevice(name: "LG TV", brand: .lg, host: "192.0.2.35")
        defer { model.forget(lg) }
        model.select(lg)
        #expect(model.state == .unpaired)
        #expect(!model.canShowInputs)
        model.showInputs(in: .sheet)
        model.showInputs(in: .controls)
        #expect(model.inputPicker == nil)
        #expect(LocalWebSocket.instances.isEmpty)

        model.startPairing()
        let control = try #require(LocalWebSocket.instances.first)
        control.onText?(#"{"id":"register_0","type":"response","payload":{"pairingType":"PROMPT"}}"#)
        #expect(!model.canShowInputs)
        control.onText?(#"{"id":"register_0","type":"registered","payload":{"client-key":"paired"}}"#)
        #expect(model.canShowInputs)
        control.peerClosed()
        model.showInputs(in: .sheet)
        #expect(model.inputSheetTV?.id == lg.id)
        #expect(model.state == .connecting)
    }

    @Test(arguments: [AppModel.InputPickerLocation.sheet, .controls])
    func lgInputPickerCancelsAWaitingClickAndAllowsFreshClicks(_ location: AppModel.InputPickerLocation) async throws {
        LocalWebSocket.instances = []
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        let model = AppModel()
        let lg = TVDevice(name: "LG TV", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer {
            model.forget(lg)
            LocalWebSocket.delayedOpenPaths = []
        }
        model.select(lg)
        model.selectRemoteMode(.cursor)
        let control = try #require(LocalWebSocket.instances.first)
        control.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        respondToPointerRequest(control)
        let pointer = try #require(LocalWebSocket.instances.last)
        let request = RemoteInputRequest()
        var started = false
        let click = Task {
            started = true
            return await model.sendCursor(.click, request: request)
        }
        await waitUntil { started }
        model.showInputs(in: location)
        #expect(model.inputPicker == location)
        #expect((model.inputSheetTV != nil) == (location == .sheet))
        #expect(!model.remoteInputAvailable)
        #expect(!model.remoteCommandsAvailable)
        #expect(request.isCancelled)
        model.closeInputs(in: location)
        pointer.completeHandshake()
        #expect(await click.value == false)
        #expect(pointer.sent.isEmpty)
        #expect(await model.sendCursor(.click, request: RemoteInputRequest()))
        #expect(pointer.sent == ["type:click\n\n"])
    }

    @Test(arguments: [false, true])
    func lgPickerDropsOldButtonsBeforeAndDuringPointerHandshake(_ hasPointerURL: Bool) async throws {
        LocalWebSocket.instances = []
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        let model = AppModel()
        let tv = TVDevice(name: "LG", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer {
            model.forget(tv)
            LocalWebSocket.delayedOpenPaths = []
        }
        model.select(tv)
        let control = try #require(LocalWebSocket.instances.first)
        control.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        model.press(.search)
        if hasPointerURL { respondToPointerRequest(control) }
        model.press(.select)
        var started = false
        let pending = Task {
            started = true
            await model.pressInteractively(.home, request: RemoteInputRequest())
        }
        await waitUntil { started }
        model.showInputs(in: .sheet)
        let input = TVInput(id: "HDMI_2", port: "HDMI 2", name: nil, isCurrent: false)
        let change = Task { await model.switchInput(to: input, in: model.inputSessionID) }
        _ = try await answerLG(control, endpoint: "tv/switchInput", payload: #"{"returnValue":true}"#)
        #expect(await change.value == .switched)
        model.closeInputs(in: .sheet)
        if !hasPointerURL {
            _ = try await answerLG(control, endpoint: "com.webos.service.networkinput/getPointerInputSocket",
                                   payload: #"{"socketPath":"ws://192.0.2.35/pointer"}"#)
        }
        let pointer = try #require(LocalWebSocket.instances.last)
        #expect(pointer.sent.isEmpty)
        model.press(.right)
        pointer.completeHandshake()
        await pending.value
        #expect(pointer.sent == ["type:button\nname:RIGHT\n\n"])
    }

    @Test func lgInputRetryReplacesASilentSocketButReusesOneThatResponds() async throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let tv = TVDevice(name: "LG", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(tv) }
        model.select(tv)
        let control = try #require(LocalWebSocket.instances.first)
        let registration = #"{"id":"register_0","type":"registered","payload":{}}"#
        control.onText?(registration)
        model.showInputs(in: .sheet)
        let session = model.inputSessionID
        let rejected = Task { await model.externalInputs(in: session) }
        _ = try await answerLG(control, endpoint: "tv/getExternalInputList", payload: #"{"returnValue":false}"#)
        #expect(await rejected.value == nil)
        model.retryInputConnection(in: session)
        #expect(model.inputSessionID == session)
        #expect(control.isReady)
        #expect(await model.externalInputs(in: session) == nil)
        #expect(model.state.isConnected)
        model.retryInputConnection(in: session)
        let replacement = try #require(LocalWebSocket.instances.last)
        #expect(replacement !== control)
        #expect(!control.isReady)
        replacement.onText?(registration)
        let newSession = model.inputSessionID
        #expect(newSession != session)
        let refreshed = Task { await model.externalInputs(in: newSession) }
        _ = try await answerLG(replacement, endpoint: "tv/getExternalInputList", payload: #"{"devices":[]}"#)
        #expect(await refreshed.value == [])
        model.retryInputConnection(in: newSession)
        #expect(model.inputSessionID == newSession)
        #expect(replacement.isReady)
    }

    @Test(arguments: [AppModel.InputPickerLocation.sheet, .controls])
    func lgPickerAllowsOnlyItsOwnSheetVolumeRepeats(_ location: AppModel.InputPickerLocation) async throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let tv = TVDevice(name: "LG", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(tv) }
        model.select(tv)
        let control = try #require(LocalWebSocket.instances.first)
        control.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        respondToPointerRequest(control)
        let pointer = try #require(LocalWebSocket.instances.last)
        let covered = RemoteInputRequest(isRepeat: true, requiresCurrentConnection: true) { model.remoteCommandsAvailable }
        model.showInputs(in: location)
        await model.pressInteractively(.volumeUp, request: covered)
        for key in [RemoteKey.home, .channelUp, .volumeUp, .volumeDown] {
            await model.pressInteractively(key, request: RemoteInputRequest(isRepeat: true, requiresCurrentConnection: true))
        }
        let volume = ["type:button\nname:VOLUMEUP\n\n", "type:button\nname:VOLUMEDOWN\n\n"]
        #expect(pointer.sent == (location == .sheet ? volume : []))
    }

    @Test func lgInputRetryReplacesOnlyTheStalledRegistrationAndDropsOldSearch() throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let tv = TVDevice(name: "LG", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(tv) }
        model.select(tv)
        let first = try #require(LocalWebSocket.instances.first)
        model.press(.search)
        first.peerClosed()
        model.showInputs(in: .sheet)
        let stalled = try #require(LocalWebSocket.instances.last)
        #expect(stalled !== first)
        let session = model.inputSessionID
        model.retryInputConnection(in: session)
        let replacement = try #require(LocalWebSocket.instances.last)
        #expect(replacement !== stalled)
        let registration = #"{"id":"register_0","type":"registered","payload":{}}"#
        stalled.onText?(registration)
        #expect(model.state == .connecting)
        replacement.onText?(registration)
        respondToPointerRequest(replacement)
        let pointer = try #require(LocalWebSocket.instances.last)
        #expect(model.state.isConnected)
        model.retryInputConnection(in: session)
        #expect(model.state.isConnected)
        #expect(pointer.sent.isEmpty)
        model.closeInputs(in: .sheet)
        model.press(.search)
        #expect(pointer.sent == ["type:button\nname:SEARCH\n\n"])
    }

    @Test func lgInputReconnectDoesNotReplaySearchEvenWithoutARetry() throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let tv = TVDevice(name: "LG", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(tv) }
        model.select(tv)
        model.press(.search)
        LocalWebSocket.instances.first?.peerClosed()
        model.showInputs(in: .controls)
        let control = try #require(LocalWebSocket.instances.last)
        control.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        respondToPointerRequest(control)
        #expect(LocalWebSocket.instances.last?.sent.isEmpty == true)
    }

    @Test func lgInputSelectionEndsLiveEditingAndSupersedesLocalPlaybackOnlyOnSelection() async throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let tv = TVDevice(name: "LG", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(tv) }
        model.select(tv)
        let control = try #require(LocalWebSocket.instances.first)
        control.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        respondToPointerRequest(control)
        model.keyboardDraft = "Keep this draft"
        model.type("abc")
        model.showInputs(in: .sheet)
        #expect(model.typed == "abc")
        #expect(model.plex.supersededTVIDs.isEmpty)
        #expect(model.jellyfin.supersededTVIDs.isEmpty)
        let input = TVInput(id: "HDMI_2", port: "HDMI 2", name: nil, isCurrent: false)
        let change = Task { await model.switchInput(to: input, in: model.inputSessionID) }
        await waitUntil { control.sent.contains { $0.contains("switchInput") } }
        #expect(model.typed.isEmpty)
        #expect(model.plex.supersededTVIDs == [tv.id])
        #expect(model.jellyfin.supersededTVIDs == [tv.id])
        _ = try await answerLG(control, endpoint: "tv/switchInput", payload: #"{"returnValue":true}"#)
        #expect(await change.value == .switched)
        model.closeInputs(in: .sheet)
        model.type("x")
        model.typeClear()
        #expect(control.sent.filter { $0.contains("deleteCharacters") }.count == 1)
        model.type("old")
        model.press(.search)
        model.typeClear()
        #expect(control.sent.filter { $0.contains("deleteCharacters") }.count == 1)
        #expect(model.keyboardDraft == "Keep this draft")
    }

    @Test func lgPickerFromAnEarlierSessionCannotSwitchTheReconnectedTV() async throws {
        LocalWebSocket.instances = []
        let model = AppModel()
        let lg = TVDevice(name: "LG TV", brand: .lg, host: "192.0.2.35", token: "fixture")
        defer { model.forget(lg) }
        model.select(lg)
        let socket = try #require(LocalWebSocket.instances.first)
        socket.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        let session = model.inputSessionID
        socket.peerClosed()
        model.reconnect()
        let next = try #require(LocalWebSocket.instances.last)
        next.onText?(#"{"id":"register_0","type":"registered","payload":{}}"#)
        #expect(model.state.isConnected)
        #expect(model.inputSessionID != session)
        model.showInputs(in: .sheet)
        #expect(!model.remoteCommandsAvailable)
        #expect(!model.remoteInputAvailable)
        let input = TVInput(id: "HDMI_1", port: "HDMI 1", name: nil, isCurrent: false)
        #expect(await model.switchInput(to: input, in: session) == .rejected)
        #expect(!next.sent.contains { $0.contains("switchInput") })
        model.closeInputs(in: .sheet)
        #expect(model.remoteCommandsAvailable)
    }

    @Test func lgInteractiveDeleteUsesTheControlSocketAndHonorsCancellation() async {
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }
        let initialCount = control.sent.count
        let cancelled = RemoteInputRequest()
        cancelled.cancel()
        await driver.sendInteractive(.backspace, request: cancelled)
        #expect(control.sent.count == initialCount)

        await driver.sendInteractive(.backspace, request: RemoteInputRequest())
        #expect(control.sent.count == initialCount + 1)
        let message = control.sent.last.flatMap(JSON.parse)
        #expect(message?["uri"] as? String == "ssap://com.webos.service.ime/deleteCharacters")
        #expect((message?["payload"] as? [String: Int])?["count"] == 1)
        #expect(pointer.sent.isEmpty)
    }

    @Test func lgCursorUsesPointerPacketsRatherThanDirectionalKeys() async {
        let (driver, _, pointer) = connectLG()
        #expect(driver.supportsCursor)
        #expect(await driver.sendCursor(.move(dx: 12.5, dy: -3), request: RemoteInputRequest()))
        #expect(await driver.sendCursor(.scroll(dx: 0, dy: 1), request: RemoteInputRequest()))
        #expect(await driver.sendCursor(.click, request: RemoteInputRequest()))
        #expect(pointer.sent == ["type:move\ndx:12.500\ndy:-3.000\ndown:0\n\n",
                                 "type:scroll\ndx:0.000\ndy:1.000\n\n", "type:click\n\n"])
        driver.disconnect()
    }

    @Test func lgCursorRejectsOversizedWireMovesInsteadOfSendingThem() async {
        let (driver, _, pointer) = connectLG()
        #expect(!(await driver.sendCursor(.move(dx: 500, dy: 0), request: RemoteInputRequest())))
        #expect(pointer.sent.isEmpty)
        #expect(await driver.sendCursor(.move(dx: 96, dy: 0), request: RemoteInputRequest()))
        #expect(pointer.sent == ["type:move\ndx:96.000\ndy:0.000\ndown:0\n\n"])
        driver.disconnect()
    }

    @Test func lgScrollJitterNeverSendsZeroWheelPacketsOrEarnsFeedback() async {
        let (driver, _, pointer) = connectLG()
        var feedback: [RemoteInputRequest.Feedback] = []
        let sender = CursorSender(send: { command, request in
            let sent = await driver.sendCursor(command, request: request)
            if sent { feedback.append(request.feedback) }
            return sent
        })
        for rawDelta in [0.001, -0.001, 4.5, 4.5, 9.0] {
            guard case let .scroll(dx, dy)? = CursorMotion.scroll(dx: 0, dy: rawDelta, reversed: false) else {
                Issue.record("Expected nonzero raw scroll input"); continue
            }
            sender.scroll(dx: dx, dy: dy)
        }
        await waitUntil { sender.scrollActivity == 1 }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pointer.sent == ["type:scroll\ndx:0.000\ndy:-1.000\n\n"])
        #expect(feedback == [.firm])
        #expect(sender.scrollActivity == 1)
        sender.stop(); driver.disconnect()
    }

    @Test func lgCursorRejectsInvalidAndCancelledInput() async {
        let (driver, _, pointer) = connectLG()
        let cancelled = RemoteInputRequest()
        cancelled.cancel()
        #expect(!(await driver.sendCursor(.click, request: cancelled)))
        #expect(!(await driver.sendCursor(.move(dx: .nan, dy: 1), request: RemoteInputRequest())))
        #expect(!(await driver.sendCursor(.scroll(dx: 0, dy: .infinity), request: RemoteInputRequest())))
        #expect(pointer.sent.isEmpty)
        driver.disconnect()
    }

    @Test func lgCursorRecoveryDropsTheDragAndPreservesCredentials() async {
        let (driver, control, pointer) = connectLG()
        pointer.peerClosed()
        #expect(!(await driver.sendCursor(.move(dx: 50, dy: 0), request: RemoteInputRequest())))
        respondToPointerRequest(control)
        let replacement = LocalWebSocket.instances.last!
        #expect(replacement !== pointer)
        #expect(replacement.sent.isEmpty)
        #expect(driver.device.token == "test")
        #expect(await driver.sendCursor(.move(dx: 3, dy: 2), request: RemoteInputRequest()))
        #expect(replacement.sent == ["type:move\ndx:3.000\ndy:2.000\ndown:0\n\n"])
        driver.disconnect()
    }

    @Test func lgCursorRetriesAfterALostPointerReplyAndIgnoresTheLateReply() async {
        let (driver, control, pointer) = connectLG()
        pointer.peerClosed()
        #expect(!(await driver.sendCursor(.move(dx: 1, dy: 0), request: RemoteInputRequest())))
        let expiredID = JSON.parse(control.sent.last!)!["id"] as! String
        #expect(!(await driver.sendCursor(.click, request: RemoteInputRequest())))
        #expect(driver.state == .connected && driver.device.token == "test")
        #expect(!(await driver.sendCursor(.move(dx: 2, dy: 0), request: RemoteInputRequest())))
        let freshRequest = control.sent.last!
        #expect((JSON.parse(freshRequest)!["id"] as! String) != expiredID)
        let socketCount = LocalWebSocket.instances.count
        control.onText?("{\"id\":\"\(expiredID)\",\"payload\":{\"socketPath\":\"ws://192.0.2.20/stale\"}}")
        #expect(LocalWebSocket.instances.count == socketCount)
        respondToPointerRequest(control)
        let replacement = LocalWebSocket.instances.last!
        #expect(replacement.sent.isEmpty)
        #expect(await driver.sendCursor(.move(dx: 3, dy: 0), request: RemoteInputRequest()))
        #expect(replacement.sent == ["type:move\ndx:3.000\ndy:0.000\ndown:0\n\n"])
        driver.disconnect()
    }

    @Test func lgCursorReplacesAPointerWhoseHandshakeTimedOut() async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        defer { LocalWebSocket.delayedOpenPaths = [] }
        let (driver, control, expired) = connectLG()
        #expect(!(await driver.sendCursor(.click, request: RemoteInputRequest())))
        #expect(driver.state == .connected && driver.device.token == "test")
        LocalWebSocket.delayedOpenPaths = []
        #expect(!(await driver.sendCursor(.scroll(dx: 0, dy: 1), request: RemoteInputRequest())))
        respondToPointerRequest(control)
        let replacement = LocalWebSocket.instances.last!
        #expect(replacement !== expired && replacement.sent.isEmpty)
        expired.completeHandshake()
        expired.peerClosed()
        #expect(await driver.sendCursor(.click, request: RemoteInputRequest()))
        #expect(replacement.sent == ["type:click\n\n"])
        driver.disconnect()
    }

    @Test func freshMotionCanRetryAnExpiredAcquisitionWithoutAButtonPress() async {
        let (driver, control, pointer) = connectLG()
        pointer.peerClosed()
        #expect(!(await driver.sendCursor(.move(dx: 1, dy: 0), request: RemoteInputRequest())))
        let expiredRequest = control.sent.last!
        try? await Task.sleep(for: .milliseconds(4050))
        #expect(!(await driver.sendCursor(.move(dx: 2, dy: 0), request: RemoteInputRequest())))
        #expect(control.sent.last != expiredRequest)
        respondToPointerRequest(control)
        let replacement = LocalWebSocket.instances.last!
        #expect(replacement.sent.isEmpty)
        #expect(await driver.sendCursor(.move(dx: 3, dy: 0), request: RemoteInputRequest()))
        #expect(replacement.sent.count == 1)
        driver.disconnect()
    }

    @Test func lgCursorSendFailureDropsOnlyThePointerAndRecoversOnNewInput() async {
        let (driver, control, pointer) = connectLG()
        pointer.sendSucceeds = false
        #expect(!(await driver.sendCursor(.click, request: RemoteInputRequest())))
        #expect(driver.state == .connected)
        #expect(driver.device.token == "test")
        #expect(!(await driver.sendCursor(.move(dx: 50, dy: 0), request: RemoteInputRequest())))
        respondToPointerRequest(control)
        let replacement = LocalWebSocket.instances.last!
        #expect(replacement !== pointer)
        #expect(replacement.sent.isEmpty)
        #expect(await driver.sendCursor(.click, request: RemoteInputRequest()))
        #expect(replacement.sent == ["type:click\n\n"])
        driver.disconnect()
    }

    @Test func lgCursorDoesNotPairOrReconnectWhenDisconnected() async {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        #expect(!(await driver.sendCursor(.click, request: RemoteInputRequest())))
        #expect(LocalWebSocket.instances.isEmpty)
    }

    @Test func lgCursorWaitingForHandshakeIsCancelledByAChangedSession() async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        defer { LocalWebSocket.delayedOpenPaths = [] }
        let (driver, _, pointer) = connectLG()
        let request = RemoteInputRequest()
        let click = Task { await driver.sendCursor(.click, request: request) }
        try? await Task.sleep(for: .milliseconds(30))
        request.cancel()
        driver.disconnect()
        pointer.completeHandshake()
        #expect(!(await click.value))
        #expect(pointer.sent.isEmpty)
    }

    @Test func deliberateCommandsReconnectAnIdleLGWithoutPairing() {
        for (key, name) in [(RemoteKey.up, "UP"), (.back, "BACK"), (.home, "HOME")] {
            let (driver, control, _) = connectLG()
            control.peerClosed()
            #expect(driver.state == .idle)
            let availability = RemoteInputAvailability(state: driver.state)
            #expect(availability.allowsCommands)
            #expect(!availability.allowsGestures)
            if availability.allowsCommands { driver.send(key) }
            let replacement = LocalWebSocket.instances.last!
            #expect(replacement !== control)
            #expect(driver.state == .connecting)
            let registration = replacement.sent.compactMap(JSON.parse).first!
            let payload = registration["payload"] as! [String: Any]
            #expect(payload["client-key"] as? String == "test")
            #expect(payload["forcePairing"] as? Bool == false)
            replacement.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
            respondToPointerRequest(replacement)
            #expect(driver.state == .connected)
            #expect(LocalWebSocket.instances.last!.sent == ["type:button\nname:\(name)\n\n"])
            driver.disconnect()
        }
    }

    @Test func lgRecoversInputSocketWithoutReplayingTheTriggeringKey() async {
        let (driver, control, pointer) = connectLG()
        await driver.sendInteractive(.right, request: RemoteInputRequest())
        #expect(pointer.sent == ["type:button\nname:RIGHT\n\n"])
        pointer.peerClosed()
        let before = control.sent.count
        let left = Task { await driver.sendInteractive(.left, request: RemoteInputRequest()) }
        await waitUntil { control.sent.count == before + 1 }
        #expect(driver.state == .connected)
        var upEntered = false
        let up = Task { upEntered = true; await driver.sendInteractive(.up, request: RemoteInputRequest()) }
        await waitUntil { upEntered }
        #expect(control.sent.count == before + 1) // One recovery request in flight.
        respondToPointerRequest(control)
        await left.value
        await up.value
        let replacement = LocalWebSocket.instances.last!
        #expect(replacement !== pointer)
        #expect(replacement.sent.isEmpty)
        await driver.sendInteractive(.select, request: RemoteInputRequest())
        #expect(replacement.sent == ["type:button\nname:ENTER\n\n"])
    }

    @Test func lgRetainsOneShotUntilPointerCreation() async {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        driver.connect()
        let control = LocalWebSocket.instances.last!
        control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        var entered = false
        let operation = Task { entered = true; await driver.sendInteractive(.select, request: RemoteInputRequest()) }
        await waitUntil { entered }
        respondToPointerRequest(control)
        let pointer = LocalWebSocket.instances.last!
        await operation.value
        #expect(pointer.sent == ["type:button\nname:ENTER\n\n"])
        driver.disconnect()
    }

    @Test func lgRetainsEachOneShotUntilPointerHandshake() async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        defer { LocalWebSocket.delayedOpenPaths = [] }
        for (key, name) in [(RemoteKey.select, "ENTER"), (.back, "BACK"), (.home, "HOME")] {
            let (driver, _, pointer) = connectLG()
            #expect(!pointer.isReady)
            var entered = false
            let operation = Task { entered = true; await driver.sendInteractive(key, request: RemoteInputRequest()) }
            await waitUntil { entered }
            #expect(pointer.sent.isEmpty)
            pointer.completeHandshake()
            await operation.value
            #expect(pointer.sent == ["type:button\nname:\(name)\n\n"])
            driver.disconnect()
        }
    }

    @Test(arguments: [RemoteKey.back, .home, .search], [false, true])
    func lgKeyboardQueueWaitsForNavigation(_ key: RemoteKey, fromPause: Bool) async {
        LocalWebSocket.instances = []
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        defer {
            driver.disconnect()
            LocalWebSocket.delayedOpenPaths = []
        }
        let session = LGKeyboardSession(driver, isPaused: fromPause)
        let input = LiveKeyboardInput()
        if !fromPause {
            session.reconnect(explicit: true)
            LocalWebSocket.instances[0].onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        }

        input.send(.press(key), to: session, isActive: { true })
        input.send(.insert("z"), to: session, isActive: { true })
        let control = LocalWebSocket.instances[0]
        if fromPause {
            control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
            input.flush(to: session, isActive: { true })
        }
        #expect(input.hasPending)
        #expect(control.sent.last.flatMap(JSON.parse)?["uri"] as? String ==
                "ssap://com.webos.service.networkinput/getPointerInputSocket")
        respondToPointerRequest(control)
        let pointer = LocalWebSocket.instances.last!
        let before = control.sent.count
        input.send(.insert("x"), to: session, isActive: { true })
        #expect(control.sent.count == before)
        #expect(pointer.sent.isEmpty)

        pointer.completeHandshake()
        await waitUntil { !input.hasPending }
        let name = key == .back ? "BACK" : (key == .search ? "SEARCH" : "HOME")
        #expect(pointer.sent == ["type:button\nname:\(name)\n\n"])
        #expect(lgText(on: control) == ["z", "x"])
    }

    @Test func lgKeyboardSearchWithdrawsOldSendAndWaitsBeforeTyping() async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        let (driver, control, pointer) = connectLG()
        defer {
            driver.disconnect()
            LocalWebSocket.delayedOpenPaths = []
        }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput()
        input.send(.press(.select), to: session, isActive: { true })
        input.afterNavigation(on: session) { _ in Issue.record("Submitted the previous field's draft") }
        input.send(.press(.search), to: session, isActive: { true })
        input.send(.insert("query"), to: session, isActive: { true })
        #expect(lgText(on: control).isEmpty)
        pointer.completeHandshake()
        await waitUntil { !input.hasPending }
        #expect(pointer.sent == ["type:button\nname:SEARCH\n\n"])
        #expect(lgText(on: control) == ["query"])
    }

    @Test(arguments: [RemoteKey.up, .down, .left, .right, .select, .back, .home, .search])
    func lgComposeWaitsForNavigationAndSendsOnlyOnce(_ key: RemoteKey) async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        let (driver, control, pointer) = connectLG()
        defer {
            driver.disconnect()
            LocalWebSocket.delayedOpenPaths = []
        }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput()
        var draft = "draft"
        input.send(.press(key), to: session, isActive: { true })
        input.afterNavigation(on: session) { ready in
            #expect(ready)
            #expect(pointer.sent.count == 1)
            if ready && driver.sendText(draft) { draft = "" }
        }
        input.afterNavigation(on: session) { _ in Issue.record("Duplicate Send") }
        #expect(input.hasPending)
        #expect(lgText(on: control).isEmpty)
        #expect(draft == "draft")
        pointer.completeHandshake()
        await waitUntil { !input.hasPending }
        #expect(session.completedNavigation == 1)
        #expect(lgText(on: control) == ["draft"])
        #expect(draft.isEmpty)
    }

    @Test func lgComposeRequiresAnotherTapIfSendWasPressedDuringReconnect() async {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        defer { driver.disconnect() }
        let session = LGKeyboardSession(driver, isPaused: true)
        let input = LiveKeyboardInput()
        var draft = "retry me"
        func send() {
            input.afterNavigation(on: session) { ready in
                if ready && driver.sendText(draft) { draft = "" }
            }
        }
        input.send(.press(.up), to: session, isActive: { true })
        #expect(session.state == .connecting)
        send()
        let control = LocalWebSocket.instances[0]
        control.onText?(#"{"type":"registered","id":"register_0","payload":{}}"#)
        input.flush(to: session, isActive: { true })
        // Start draining before the pointer socket is available.
        await Task.yield()
        respondToPointerRequest(control)
        await waitUntil { !input.hasPending }
        #expect(LocalWebSocket.instances.last?.sent == ["type:button\nname:UP\n\n"])
        #expect(draft == "retry me")
        #expect(lgText(on: control).isEmpty)
        send()
        #expect(lgText(on: control) == ["retry me"])
        #expect(draft.isEmpty)
    }

    @Test(arguments: [RemoteKey.back, .select, .right, .search], [false, true])
    func lgComposeRetainsDraftForExplicitRetryAfterNavigationFailure(_ key: RemoteKey, sendAfterFailure: Bool) async {
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput()
        pointer.sendSucceeds = false
        var draft = "retry me"
        var failures = 0
        func send() {
            input.afterNavigation(on: session) { ready in
                guard ready else { failures += 1; return }
                if driver.sendText(draft) { draft = "" }
            }
        }
        input.send(.press(key), to: session, isActive: { true })
        if sendAfterFailure { await waitUntil { !input.hasPending } }
        send()
        await waitUntil { !input.hasPending }
        #expect(failures == 1)
        #expect(draft == "retry me")
        #expect(lgText(on: control).isEmpty)
        send()
        #expect(lgText(on: control) == ["retry me"])
        #expect(draft.isEmpty)
    }

    @Test func lgComposeSendsOnlyTheResubmittedEditWhileNavigationIsPending() async {
        let (driver, control, _) = connectLG()
        defer { driver.disconnect() }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput()
        input.send(.press(.back), to: session, isActive: { true })
        input.afterNavigation(on: session) { _ in Issue.record("The user edited this draft") }
        input.discardPendingDraft()
        #expect(input.hasPending)
        input.afterNavigation(on: session) { ready in
            if ready { driver.sendText("edited") }
        }
        await waitUntil { !input.hasPending }
        #expect(session.completedNavigation == 1)
        #expect(lgText(on: control) == ["edited"])
    }

    @Test func lgComposeReportsFailureIfTheControlSocketDisconnectsDuringNavigation() async {
        let (driver, control, _) = connectLG()
        defer { driver.disconnect() }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput()
        var result: Bool?
        input.send(.press(.home), to: session, isActive: { true })
        input.afterNavigation(on: session) { result = $0 }
        control.peerClosed()
        input.flush(to: session, isActive: { true })
        #expect(result == false)
        #expect(!input.hasPending)
        #expect(lgText(on: control).isEmpty)
    }

    @Test func lgComposeCancelsPendingSendWhenLeavingKeyboard() async {
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput()
        var resume: CheckedContinuation<Void, Never>?
        pointer.waitForSendCompletion = { await withCheckedContinuation { resume = $0 } }
        input.send(.press(.home), to: session, isActive: { true })
        input.afterNavigation(on: session) { ready in
            if ready { driver.sendText("stale") }
        }
        await waitUntil { resume != nil }
        input.cancel()
        resume?.resume()
        await waitUntil { session.completedNavigation == 1 }
        #expect(lgText(on: control).isEmpty)
    }

    @Test func lgKeyboardQueueReopensExpiredPointerOnRetry() async throws {
        LocalWebSocket.instances = []
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        defer {
            driver.disconnect()
            LocalWebSocket.delayedOpenPaths = []
        }
        let session = LGKeyboardSession(driver, isPaused: true)
        let input = LiveKeyboardInput()
        input.send(.press(.back), to: session, isActive: { true })
        input.send(.insert("expired"), to: session, isActive: { true })

        // The pointer handshake starts after the keyboard batch's deadline is set.
        try await Task.sleep(for: .milliseconds(100))
        let control = LocalWebSocket.instances[0]
        control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        input.flush(to: session, isActive: { true })
        respondToPointerRequest(control)
        let stalledPointer = try #require(LocalWebSocket.instances.last)
        #expect(stalledPointer !== control)
        try await Task.sleep(for: .milliseconds(4050))
        #expect(!input.hasPending)
        #expect(driver.state == .connected)
        #expect(lgText(on: control).isEmpty)

        let previousRequests = control.sent.count
        input.send(.press(.home), to: session, isActive: { true })
        input.send(.insert("new"), to: session, isActive: { true })
        await waitUntil { control.sent.count == previousRequests + 1 }
        guard control.sent.count == previousRequests + 1 else { return }
        #expect(lgText(on: control).isEmpty)
        respondToPointerRequest(control)
        let replacement = try #require(LocalWebSocket.instances.last)
        #expect(replacement !== stalledPointer)
        #expect(replacement.sent.isEmpty)
        replacement.completeHandshake()

        await waitUntil { !input.hasPending }
        #expect(stalledPointer.sent.isEmpty)
        #expect(replacement.sent == ["type:button\nname:HOME\n\n"])
        #expect(lgText(on: control) == ["new"])
        #expect(driver.state == .connected)
        #expect(control.isReady)
    }

    @Test(arguments: [false, true])
    func lgKeyboardQueueDropsTextWhenKeyboardCloses(cancelImmediately: Bool) async {
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput()
        var resumeSend: CheckedContinuation<Void, Never>?
        pointer.waitForSendCompletion = { await withCheckedContinuation { resumeSend = $0 } }
        var active = true

        input.send(.press(.back), to: session, isActive: { active })
        input.send(.insert("z"), to: session, isActive: { active })
        await waitUntil { resumeSend != nil }
        active = false
        if cancelImmediately {
            input.cancel()
            #expect(!input.hasPending)
        }

        resumeSend?.resume()
        await waitUntil { session.completedNavigation == 1 && !input.hasPending }
        #expect(lgText(on: control).isEmpty)
    }

    @Test func lgKeyboardQueueExpiresDuringStalledSend() async {
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput(timeout: .milliseconds(300))
        var resumeSend: CheckedContinuation<Void, Never>?
        pointer.waitForSendCompletion = { await withCheckedContinuation { resumeSend = $0 } }

        input.send(.press(.home), to: session, isActive: { true })
        input.send(.insert("expired"), to: session, isActive: { true })
        await waitUntil { resumeSend != nil }
        await waitUntil { !input.hasPending }
        #expect(session.completedNavigation == 0)
        #expect(lgText(on: control).isEmpty)

        let expiredSend = resumeSend
        resumeSend = nil
        input.send(.press(.back), to: session, isActive: { true })
        input.send(.insert("new"), to: session, isActive: { true })
        await waitUntil { resumeSend != nil }
        expiredSend?.resume()
        await waitUntil { session.completedNavigation == 1 }
        #expect(input.hasPending)
        #expect(lgText(on: control).isEmpty)

        resumeSend?.resume()
        await waitUntil { session.completedNavigation == 2 && !input.hasPending }
        #expect(lgText(on: control) == ["new"])
    }

    @Test func lgKeyboardQueueDropsTextOnNavigationFailure() async {
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }
        let session = LGKeyboardSession(driver)
        let input = LiveKeyboardInput()
        pointer.sendSucceeds = false

        input.send(.press(.back), to: session, isActive: { true })
        input.send(.insert("z"), to: session, isActive: { true })
        await waitUntil { !input.hasPending }
        #expect(session.completedNavigation == 1)
        #expect(pointer.sent.isEmpty)
        #expect(lgText(on: control).isEmpty)
    }

    private func lgText(on control: LocalWebSocket) -> [String] {
        control.sent.compactMap(JSON.parse).compactMap { message in
            guard message["uri"] as? String == "ssap://com.webos.service.ime/insertText" else { return nil }
            return (message["payload"] as? [String: Any])?["text"] as? String
        }
    }

    private final class LGKeyboardSession: LiveKeyboardSession {
        let driver: LGDriver
        let currentID: String? = "lg"
        let keyboardNavigationUsesSeparateTransport = true
        var isConnectionPaused: Bool
        private(set) var completedNavigation = 0
        var state: ConnectionState { driver.state }

        init(_ driver: LGDriver, isPaused: Bool = false) {
            self.driver = driver
            isConnectionPaused = isPaused
        }

        func reconnect(explicit: Bool) {
            isConnectionPaused = false
            driver.connect()
        }

        func dispatchKeyboardInput(_ command: LiveKeyboardCommand) {
            switch command {
            case let .insert(text): _ = driver.sendText(text)
            case let .press(key): driver.send(key)
            default: Issue.record("Unexpected command in the LG fixture")
            }
        }

        func sendKeyboardNavigation(_ key: RemoteKey, request: RemoteInputRequest) async -> Bool {
            defer { completedNavigation += 1 }
            return await driver.sendKeyboardNavigation(key, request: request)
        }
    }

    @Test func lgSelectRecoversWhenThePointerItWasWaitingForCloses() async {
        LocalWebSocket.instances = []
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        defer {
            driver.disconnect()
            LocalWebSocket.delayedOpenPaths = []
        }
        driver.connect()
        let control = LocalWebSocket.instances.last!
        control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        #expect(driver.state == .connected)
        let originalRequestCount = control.sent.count

        var waitingForPointer = false
        let select = Task {
            waitingForPointer = true
            await driver.sendInteractive(.select, request: RemoteInputRequest())
        }
        defer { select.cancel() }
        await waitUntil { waitingForPointer }
        #expect(control.sent.count == originalRequestCount)
        respondToPointerRequest(control)
        let firstPointer = LocalWebSocket.instances.last!
        #expect(!firstPointer.isReady)
        firstPointer.peerClosed()

        await waitUntil { control.sent.count > originalRequestCount }
        let requestedReplacement = control.sent.count == originalRequestCount + 1
        #expect(requestedReplacement)
        guard requestedReplacement else { return }
        respondToPointerRequest(control)
        let replacement = LocalWebSocket.instances.last!
        #expect(replacement !== firstPointer)
        replacement.completeHandshake()
        await select.value

        #expect(firstPointer.sent.isEmpty)
        #expect(replacement.sent == ["type:button\nname:ENTER\n\n"])
        #expect(driver.state == .connected)
        #expect(control.isReady)
        driver.sendText("A")
        #expect(control.sent.last.flatMap(JSON.parse)?["uri"] as? String == "ssap://com.webos.service.ime/insertText")
    }

    @Test func lgSelectCanReplaceAnAlreadyExpiredPointerRequest() async throws {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        defer { driver.disconnect() }
        driver.connect()
        let control = LocalWebSocket.instances.last!
        control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        let originalRequestCount = control.sent.count
        driver.send(.search)
        try await Task.sleep(for: .milliseconds(4050))

        let select = Task { await driver.sendInteractive(.select, request: RemoteInputRequest()) }
        defer { select.cancel() }
        await waitUntil { control.sent.count == originalRequestCount + 1 }
        guard control.sent.count == originalRequestCount + 1 else { return }
        respondToPointerRequest(control)
        await select.value

        let pointer = LocalWebSocket.instances.last!
        #expect(pointer.sent == ["type:button\nname:ENTER\n\n"])
        #expect(driver.state == .connected)
    }

    @Test func lgBoundsRecoveryRequestsWhenPointerServiceDeclines() async {
        for key in [RemoteKey.home, .right] {
            LocalWebSocket.instances = []
            let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
            driver.connect()
            let control = LocalWebSocket.instances.last!
            control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
            let first = JSON.parse(control.sent.last!)!["id"] as! String
            control.onText?("{\"id\":\"\(first)\",\"payload\":{}}")
            let before = control.sent.count
            let request = RemoteInputRequest()
            var entered = false
            let operation = Task { entered = true; await driver.sendInteractive(key, request: request) }
            await waitUntil { entered && control.sent.count > before }
            var replied = Set<String>()
            let deadline = ContinuousClock.now + .milliseconds(160)
            while ContinuousClock.now < deadline {
                for text in control.sent.dropFirst(before) {
                    if let id = JSON.parse(text)?["id"] as? String, replied.insert(id).inserted {
                        control.onText?("{\"id\":\"\(id)\",\"payload\":{}}")
                    }
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
            request.cancel()
            await operation.value
            #expect(control.sent.count == before + 1)
            #expect(driver.state == .connected) // Cancellation is quiet, not a timeout.
            driver.disconnect()
        }
    }

    @Test func lgMakesPointerTimeoutUnavailableAndPreservesCredentials() async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        defer { LocalWebSocket.delayedOpenPaths = [] }
        let (driver, control, pointer) = connectLG()
        await driver.sendInteractive(.home, request: RemoteInputRequest())
        #expect(driver.state == .idle) // No failed-address rediscovery for a pointer error.
        #expect(driver.device.token == "test")
        #expect(!control.isReady)
        #expect(!pointer.isReady)
        #expect(pointer.sent.isEmpty)
    }

    @Test func lgMissingPointerCreationTimesOutForDirection() async {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        driver.connect()
        let control = LocalWebSocket.instances.last!
        control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        let before = control.sent.count
        // No pointer descriptor arrives; direction-only input must still hit the bound.
        await driver.sendInteractive(.right, request: RemoteInputRequest())
        #expect(driver.state == .idle)
        #expect(driver.device.token == "test")
        #expect(!control.isReady)
        #expect(control.sent.count == before) // No duplicate acquisition requests.
        #expect(LocalWebSocket.instances.count == 1)
    }

    @Test(arguments: [RemoteKey.volumeUp, .right])
    func lgButtonRepeatTimeoutPreservesPrimaryControl(_ key: RemoteKey) async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        defer { LocalWebSocket.delayedOpenPaths = [] }
        let (driver, control, pointer) = connectLG()
        defer { driver.disconnect() }

        await driver.sendInteractive(key, request: RemoteInputRequest(isRepeat: true, requiresCurrentConnection: true))
        #expect(driver.state == .connected)
        #expect(control.isReady)
        #expect(pointer.sent.isEmpty)

        driver.sendText("A")
        let message = control.sent.last.flatMap(JSON.parse)
        #expect(message?["uri"] as? String == "ssap://com.webos.service.ime/insertText")
    }

    @Test func lgMissingPointerCancellationStaysQuietAndDoesNotReplayDirection() async {
        LocalWebSocket.instances = []
        let driver = LGDriver(device: TVDevice(name: "Test LG", brand: .lg, host: "192.0.2.20", token: "test"))
        driver.connect()
        let control = LocalWebSocket.instances.last!
        control.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        let before = control.sent.count
        let request = RemoteInputRequest()
        var entered = false
        let operation = Task { entered = true; await driver.sendInteractive(.right, request: request) }
        await waitUntil { entered }
        request.cancel() // Lift before the pointer descriptor or readiness deadline.
        await operation.value
        #expect(driver.state == .connected)
        #expect(driver.device.token == "test")
        #expect(control.sent.count == before)
        respondToPointerRequest(control)
        let pointer = LocalWebSocket.instances.last!
        #expect(pointer.sent.isEmpty)
        await driver.sendInteractive(.up, request: RemoteInputRequest())
        #expect(pointer.sent == ["type:button\nname:UP\n\n"])
        driver.disconnect()
    }

    @Test func lgDiscardsCancelledInputDuringHandshake() async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        defer { LocalWebSocket.delayedOpenPaths = [] }
        for key in [RemoteKey.select, .right] {
            let (driver, _, pointer) = connectLG()
            let request = RemoteInputRequest()
            var entered = false
            let operation = Task { entered = true; await driver.sendInteractive(key, request: request) }
            await waitUntil { entered }
            request.cancel() // Lifecycle stop for OK, ordinary lift for movement.
            pointer.completeHandshake()
            await operation.value
            #expect(pointer.sent.isEmpty)
            #expect(driver.state == .connected)
            driver.disconnect()
        }
    }

    @Test func lgDoesNotCarryOneShotIntoANewPrimarySession() async {
        LocalWebSocket.delayedOpenPaths = ["/pointer"]
        defer { LocalWebSocket.delayedOpenPaths = [] }
        let (driver, _, oldPointer) = connectLG()
        var entered = false
        let operation = Task { entered = true; await driver.sendInteractive(.home, request: RemoteInputRequest()) }
        await waitUntil { entered }
        driver.disconnect()
        driver.connect()
        let replacementControl = LocalWebSocket.instances.last!
        replacementControl.onText?("{\"type\":\"registered\",\"id\":\"register_0\",\"payload\":{}}")
        respondToPointerRequest(replacementControl)
        let replacementPointer = LocalWebSocket.instances.last!
        replacementPointer.completeHandshake()
        await operation.value
        #expect(oldPointer.sent.isEmpty)
        #expect(replacementPointer.sent.isEmpty)
        #expect(driver.state == .connected)
        driver.disconnect()
    }

    @Test func lgDoesNotRecoverOrSendCancelledInput() async {
        let (driver, control, pointer) = connectLG()
        pointer.peerClosed()
        let request = RemoteInputRequest()
        request.cancel()
        let before = control.sent.count
        await driver.sendInteractive(.back, request: request)
        #expect(control.sent.count == before)
        #expect(LocalWebSocket.instances.count == 2)
    }

    @Test func lgDoesNotPairOrReconnectFromDisconnectedInteractiveInput() async {
        let (driver, control, _) = connectLG()
        driver.disconnect()
        let before = control.sent.count
        await driver.sendInteractive(.home, request: RemoteInputRequest())
        #expect(control.sent.count == before)
        #expect(driver.state == .idle)
    }
}
