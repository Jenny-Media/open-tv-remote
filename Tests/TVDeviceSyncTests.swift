import Foundation
import Testing
@testable import JoystickCore

@Suite("Synced TV mode preferences")
@MainActor
struct TVDeviceSyncTests {
    private func withPreferences(_ test: (RemoteModePreferences, UserDefaults) -> Void) {
        let name = "TVDeviceSyncTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        test(RemoteModePreferences(defaults: defaults), defaults)
    }

    @Test func anUnselectedTVMovingKeepsItsMode() {
        withPreferences { modes, _ in
            let selected = TVDevice(name: "Selected", brand: .roku, host: "192.0.2.10")
            let other = TVDevice(name: "Other", brand: .lg, host: "192.0.2.20")
            var moved = other
            moved.host = "192.0.2.21"
            modes.save(.keypad, for: selected.id)
            modes.save(.eyesFree, for: other.id)
            let adopted = TVDeviceSync.merge([selected, moved], preserving: [selected, other], modes: modes)
            #expect(adopted.map(\.id) == [selected.id, moved.id])
            #expect(modes.mode(for: selected.id) == .keypad)
            #expect(modes.mode(for: moved.id) == .eyesFree)
            #expect(modes.mode(for: other.id) == .standard)
        }
    }

    @Test func everyMovedTVKeepsItsModeAcrossRelaunch() {
        withPreferences { modes, defaults in
            let a = TVDevice(name: "A", brand: .lg, host: "192.0.2.10")
            let b = TVDevice(name: "B", brand: .samsung, host: "192.0.2.20")
            var newA = a; newA.host = "192.0.2.11"
            var newB = b; newB.host = "192.0.2.21"
            modes.save(.keyboard, for: a.id)
            modes.save(.keypad, for: b.id)
            _ = TVDeviceSync.merge([newA, newB], preserving: [a, b], modes: modes)
            let restored = RemoteModePreferences(defaults: defaults)
            #expect(restored.mode(for: newA.id) == .keyboard)
            #expect(restored.mode(for: newB.id) == .keypad)
        }
    }

    @Test func syncPreservesLocalCredentialsAndMACFallback() {
        withPreferences { modes, _ in
            let lg = TVDevice(name: "Den", brand: .lg, host: "192.0.2.10", token: "local-test-token",
                              macAddress: "02:00:00:00:00:10")
            let android = TVDevice(name: "Bedroom", brand: .androidTV, host: "192.0.2.20", isPaired: true)
            var movedLG = lg.withoutCredentials; movedLG.host = "192.0.2.11"; movedLG.macAddress = nil
            var movedAndroid = android.withoutCredentials; movedAndroid.host = "192.0.2.21"
            let adopted = TVDeviceSync.merge([movedLG, movedAndroid], preserving: [lg, android], modes: modes)
            #expect(adopted[0].token == "local-test-token")
            #expect(adopted[0].macAddress == lg.macAddress)
            #expect(adopted[1].isPaired)
        }
    }

    @Test func samsungClientNameFollowsLocalPairingAcrossSync() {
        withPreferences { modes, _ in
            let local = TVDevice(name: "Samsung", brand: .samsung, host: "192.0.2.40",
                                 token: "local-token", samsungClientName: "Just a TV Remote", macAddress: "02:00:00:00:00:40")
            var moved = local.withoutCredentials
            moved.host = "192.0.2.41"
            #expect(moved.token == nil)
            #expect(moved.samsungClientName == nil)

            let adopted = TVDeviceSync.merge([moved], preserving: [local], modes: modes)
            #expect(adopted.first?.token == local.token)
            #expect(adopted.first?.samsungClientName == local.samsungClientName)
        }
    }

    @Test func selectedRokuKeepsItsChoicesWhenSyncConsolidatesDuplicateAddresses() {
        withPreferences { modes, defaults in
            let selected = TVDevice(name: "Den", brand: .roku, host: "192.0.2.10",
                                    rokuIdentity: .init(serialNumber: "DEN10", deviceID: "A10"))
            var kept = selected
            kept.host = "192.0.2.11"
            modes.save(.eyesFree, for: selected.id)
            modes.setKeyboardMode(.compose, for: selected.id)
            modes.setStartupTool(.keyboard, for: selected.id)
            modes.setKeyboardMode(.live, for: kept.id)

            let merged = TVDeviceSync.merge([kept], preserving: [selected, kept], modes: modes, selectedID: selected.id)
            #expect(merged == [kept])
            let restored = RemoteModePreferences(defaults: defaults)
            #expect(restored.keyboardMode(for: kept.id, supportsLiveTyping: true) == .compose)
            #expect(restored.startupTool(for: kept.id) == .keyboard)
            #expect(restored.mode(for: kept.id) == .eyesFree)
            #expect(restored.keyboardMode(for: selected.id, supportsLiveTyping: true) == .live)
            #expect(restored.startupTool(for: selected.id) == nil)
            #expect(restored.mode(for: selected.id) == .standard)
        }
    }

    @Test func duplicateRokuConsolidatedAtANewAddressDoesNotInheritAnUnrelatedTVsSettings() {
        withPreferences { modes, _ in
            let a = TVDevice(name: "Den", brand: .roku, host: "192.0.2.10",
                             rokuIdentity: .init(serialNumber: "DEN10", deviceID: "A10"))
            var b = a
            b.host = "192.0.2.11"
            let other = TVDevice(name: "Office", brand: .roku, host: "192.0.2.12",
                                 rokuIdentity: .init(serialNumber: "OFFICE12", deviceID: "O12"))
            var moved = a
            moved.host = other.host
            modes.setKeyboardMode(.compose, for: a.id)
            modes.setStartupTool(.keypad, for: other.id)
            _ = TVDeviceSync.merge([moved], preserving: [a, b, other], modes: modes, selectedID: a.id)
            #expect(modes.keyboardMode(for: moved.id, supportsLiveTyping: true) == .compose)
            #expect(modes.startupTool(for: moved.id) == nil)
        }
    }

    @Test func consolidationKeepsOtherChoicesAndNeverGuessesBetweenTwoSurvivors() {
        withPreferences { modes, _ in
            let a = TVDevice(name: "Den", brand: .roku, host: "192.0.2.10",
                             rokuIdentity: .init(serialNumber: "DEN10", deviceID: "A10"))
            var b = a
            b.host = "192.0.2.11"
            var c = a
            c.host = "192.0.2.12"
            modes.setKeyboardMode(.compose, for: a.id)
            modes.save(.eyesFree, for: b.id)
            _ = TVDeviceSync.merge([b, c], preserving: [a, b, c], modes: modes, selectedID: a.id)
            #expect(modes.keyboardMode(for: b.id, supportsLiveTyping: true) == .live)
            #expect(modes.keyboardMode(for: c.id, supportsLiveTyping: true) == .live)

            modes.setKeyboardMode(.compose, for: c.id)
            _ = TVDeviceSync.merge([b], preserving: [b, c], modes: modes, selectedID: c.id)
            #expect(modes.keyboardMode(for: b.id, supportsLiveTyping: true) == .compose)
            #expect(modes.mode(for: b.id) == .eyesFree)
        }
    }

    @Test func sharedRemovalClearsAllPreferencesBeforeAHostIsReused() {
        withPreferences { modes, _ in
            let old = TVDevice(name: "Bedroom", brand: .roku, host: "192.0.2.10",
                               rokuIdentity: .init(serialNumber: "OLD10", deviceID: "A10"))
            let kept = TVDevice(name: "Den", brand: .roku, host: "192.0.2.20")
            let new = TVDevice(name: "Office", brand: .roku, host: old.host,
                               rokuIdentity: .init(serialNumber: "NEW10", deviceID: "B10"))
            for tv in [old, kept] {
                modes.save(.eyesFree, for: tv.id)
                modes.setStartupTool(.keyboard, for: tv.id)
                modes.setKeyboardMode(.compose, for: tv.id)
            }

            let local = TVDeviceSync.merge([kept], preserving: [old, kept], modes: modes)
            _ = TVDeviceSync.merge([kept, new], preserving: local, modes: modes)
            #expect(modes.mode(for: new.id) == .standard)
            #expect(modes.startupTool(for: new.id) == nil)
            #expect(modes.keyboardMode(for: new.id, supportsLiveTyping: true) == .live)
            #expect(modes.mode(for: kept.id) == .eyesFree)
            #expect(modes.startupTool(for: kept.id) == .keyboard)
            #expect(modes.keyboardMode(for: kept.id, supportsLiveTyping: true) == .compose)
        }
    }

    @Test func unmatchedTVsDoNotTakeOtherModesOrCredentials() {
        withPreferences { modes, _ in
            let local = TVDevice(name: "Room", brand: .lg, host: "192.0.2.10", token: "local-test-token")
            let differentBrand = TVDevice(name: "Room", brand: .roku, host: "192.0.2.20")
            let differentName = TVDevice(name: "Another room", brand: .lg, host: "192.0.2.30")
            modes.save(.eyesFree, for: local.id)
            let adopted = TVDeviceSync.merge([differentBrand, differentName], preserving: [local], modes: modes)
            #expect(adopted.allSatisfy { $0.token == nil })
            #expect(modes.mode(for: differentBrand.id) == .standard)
            #expect(modes.mode(for: differentName.id) == .standard)
            #expect(modes.mode(for: local.id) == .standard)
        }
    }

    @Test(arguments: [true, false])
    func addingASameNameTVKeepsExistingPairingAndModeWithOriginal(newTVFirst: Bool) {
        withPreferences { modes, _ in
            let saved = TVDevice(name: "LG TV", brand: .lg, host: "192.0.2.10", token: "living-room")
            let newTV = TVDevice(name: saved.name, brand: .lg, host: "192.0.2.20")
            modes.save(.eyesFree, for: saved.id)
            let shared = newTVFirst ? [newTV, saved.withoutCredentials] : [saved.withoutCredentials, newTV]
            let result = TVDeviceSync.merge(shared, preserving: [saved], modes: modes)

            #expect(result.first(where: { $0.id == newTV.id })?.token == nil)
            #expect(result.first(where: { $0.id == saved.id })?.token == saved.token)
            #expect(modes.mode(for: saved.id) == .eyesFree)
            #expect(modes.mode(for: newTV.id) == .standard)
        }
    }

    @Test func automaticRecoveryNeverUsesAnotherSavedTVOrAnAmbiguousName() {
        let selected = TVDevice(name: "Roku TV", brand: .roku, host: "192.0.2.10")
        let bedroom = TVDevice(name: selected.name, brand: .roku, host: "192.0.2.20")
        let newAddress = TVDevice(name: selected.name, brand: .roku, host: "192.0.2.30")
        let saved = [selected, bedroom]

        #expect(TVDeviceSync.relocation(of: selected, from: saved, to: [bedroom]) == nil)
        #expect(TVDeviceSync.relocation(of: selected, from: saved, to: [newAddress]) == nil)
        #expect(TVDeviceSync.relocation(of: selected, from: [selected], to: [bedroom, newAddress]) == nil)
        #expect(TVDeviceSync.relocation(of: selected, from: [selected], to: [selected, newAddress]) == nil)
        #expect(TVDeviceSync.relocation(of: selected, from: [selected], to: [newAddress]) == nil)
    }

    @Test func genericNameDoesNotMoveUnknownHardwareEvenWithOnlyOneCandidate() {
        for (brand, name) in [(TVBrand.lg, "[LG] webOS TV"), (.samsung, "Samsung TV"), (.androidTV, "Google TV")] {
            let old = TVDevice(name: name, brand: brand, host: "192.0.2.10")
            let found = TVDevice(name: name, brand: brand, host: "192.0.2.20")
            #expect(TVDeviceSync.relocation(of: old, from: [old], to: [found]) == nil)
        }
    }

    @Test func existingRokuRecordsCanLearnAnIdentityWithoutChangingAddress() throws {
        let old = try JSONDecoder().decode(TVDevice.self, from: Data(#"{"name":"Roku TV","brand":"roku","host":"192.0.2.10","isPaired":false}"#.utf8))
        #expect(old.rokuIdentity == nil)
        var known = old
        known.rokuIdentity = TVDevice.RokuIdentity(serialNumber: "SERIAL10", deviceID: "DEV10")
        var moved = known
        moved.host = "192.0.2.20"
        moved.name = "Renamed TV"
        moved.rokuIdentity = TVDevice.RokuIdentity(serialNumber: nil, deviceID: "dev10")
        withPreferences { modes, _ in
            let sameAddress = TVDeviceSync.merge([known], preserving: [old], modes: modes)
            #expect(sameAddress == [known])
            modes.save(.keypad, for: old.id)
            let result = TVDeviceSync.merge([moved], preserving: sameAddress, modes: modes)
            #expect(result.first?.rokuIdentity == known.rokuIdentity)
            #expect(modes.mode(for: moved.id) == .keypad)
        }
    }

    @Test func syncedRokuIdentityStoresOnlyStableFingerprints() throws {
        let tv = TVDevice(name: "Living room", brand: .roku, host: "192.0.2.10",
                          rokuIdentity: TVDevice.RokuIdentity(serialNumber: "ACTUAL-SERIAL-123", deviceID: "ACTUAL-DEVICE-456"))
        let data = try JSONEncoder().encode(tv.withoutCredentials)
        let encoded = String(decoding: data, as: UTF8.self)
        #expect(!encoded.contains("ACTUAL-SERIAL-123"))
        #expect(!encoded.contains("ACTUAL-DEVICE-456"))
        let decoded = try JSONDecoder().decode(TVDevice.self, from: data)
        let rediscovered = TVDevice.RokuIdentity(serialNumber: " actual-serial-123 ", deviceID: "actual-device-456")
        #expect(decoded.rokuIdentity == rediscovered)
        #expect(decoded.hardwareMatches(tv) == true)
    }

    @Test func knownHardwareDisambiguatesSameNameTVsAcrossChangedAddresses() {
        withPreferences { modes, _ in
            let a = TVDevice(name: "Samsung TV", brand: .samsung, host: "192.0.2.11",
                             token: "living-room", macAddress: "02:aa:00:00:00:01")
            let b = TVDevice(name: a.name, brand: .samsung, host: "192.0.2.12",
                             token: "bedroom", macAddress: "02:aa:00:00:00:02")
            var newA = a.withoutCredentials
            newA.host = "192.0.2.21"
            newA.name = "Living room"
            newA.macAddress = "02-AA-00-00-00-01"
            var newB = b.withoutCredentials
            newB.host = "192.0.2.22"
            let incoming = [newB, newA]
            modes.save(.keyboard, for: a.id)
            modes.save(.keypad, for: b.id)

            let result = TVDeviceSync.merge(incoming, preserving: [a, b], modes: modes)
            #expect(TVDeviceSync.relocation(of: a, from: [a, b], to: incoming) == newA)
            #expect(result.map(\.token) == [b.token, a.token])
            #expect(modes.mode(for: newA.id) == .keyboard)
            #expect(modes.mode(for: newB.id) == .keypad)
            #expect(TVDeviceSync.relocation(of: a, from: [a], to: [newB]) == nil)
        }
    }

    @Test(arguments: ["", "unknown", "00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff",
                      "01:00:5e:00:00:01", "02::aa:00:00:00:01", "1:2:3:4:5:6"])
    func placeholderAndMulticastMACsAreNotHardwareIdentities(_ address: String) {
        #expect(TVDevice.normalizedMACAddress(address) == nil)
    }

    @Test func sameAddressAssignedToDifferentHardwareDoesNotInheritPairingOrMode() {
        withPreferences { modes, _ in
            let previous = TVDevice(name: "Samsung TV", brand: .samsung, host: "192.0.2.10",
                                    token: "old-token", samsungClientName: "Old client", macAddress: "02:00:00:00:00:10")
            var replacement = previous.withoutCredentials
            replacement.macAddress = "02:00:00:00:00:20"
            modes.save(.keyboard, for: previous.id)

            let result = TVDeviceSync.merge([replacement], preserving: [previous], modes: modes)
            #expect(result == [replacement])
            #expect(modes.mode(for: replacement.id) == .standard)
        }
    }

    @Test(arguments: [true, false])
    func hardwareSwapsMoveBothPairingsAndModesInEitherOrder(reverse: Bool) {
        withPreferences { modes, _ in
            let a = TVDevice(name: "Samsung TV", brand: .samsung, host: "192.0.2.1", token: "a",
                             samsungClientName: "A client", macAddress: "02:00:00:00:00:01")
            let b = TVDevice(name: a.name, brand: a.brand, host: "192.0.2.2", token: "b",
                             samsungClientName: "B client", macAddress: "02:00:00:00:00:02")
            var newA = a.withoutCredentials
            var newB = b.withoutCredentials
            newA.host = b.host
            newB.host = a.host
            modes.save(.keyboard, for: a.id)
            modes.save(.eyesFree, for: b.id)
            let incoming = reverse ? [newB, newA] : [newA, newB]
            let result = TVDeviceSync.merge(incoming, preserving: [a, b], modes: modes)
            #expect(result.first { $0.id == newA.id }?.token == a.token)
            #expect(result.first { $0.id == newB.id }?.samsungClientName == b.samsungClientName)
            #expect(modes.mode(for: newA.id) == .keyboard)
            #expect(modes.mode(for: newB.id) == .eyesFree)
        }
    }

    @Test func anIncompleteNewOccupantCannotClaimPairingFromVerifiedHardwareAtANewAddress() {
        withPreferences { modes, _ in
            let original = TVDevice(name: "Den", brand: .samsung, host: "192.0.2.1",
                                    token: "pairing", macAddress: "02:00:00:00:00:01")
            let occupant = TVDevice(name: "Other TV", brand: .samsung, host: original.host)
            var moved = original.withoutCredentials
            moved.host = "192.0.2.2"
            modes.save(.eyesFree, for: original.id)
            let incoming = [occupant, moved]
            let result = TVDeviceSync.merge(incoming, preserving: [original], modes: modes)
            #expect(result.first?.token == nil)
            #expect(result.last?.token == original.token)
            #expect(modes.mode(for: occupant.id) == .standard)
            #expect(modes.mode(for: moved.id) == .eyesFree)
            #expect(TVDeviceSync.relocation(of: original, from: [original], to: incoming) == moved)
        }
    }

    @Test func firstJoinDoesNotAppendAnOldAddressForKnownHardwareOrDiscardAnUnverifiedNamesake() {
        let a = TVDevice(name: "Den", brand: .samsung, host: "192.0.2.1", macAddress: "02:00:00:00:00:01")
        var moved = a
        moved.host = "192.0.2.2"
        let namesake = TVDevice(name: a.name, brand: a.brand, host: "192.0.2.3")
        #expect(TVDeviceSync.firstJoin([moved], local: [a, namesake]) == [moved, namesake])
    }

    @Test func discoveryRecoversAnAddressSwapOnlyWhenBothTVsAreLocated() {
        withPreferences { modes, _ in
            let a = TVDevice(name: "A", brand: .samsung, host: "192.0.2.1", token: "a", macAddress: "02:00:00:00:00:01")
            let b = TVDevice(name: "B", brand: .samsung, host: "192.0.2.2", token: "b", macAddress: "02:00:00:00:00:02")
            var newA = a.withoutCredentials
            var newB = b.withoutCredentials
            newA.host = b.host
            newB.host = a.host
            modes.save(.keyboard, for: a.id)
            modes.save(.eyesFree, for: b.id)
            #expect(TVDeviceSync.recover(a, at: newA, saved: [a, b], discovered: [newA], modes: modes) == nil)
            #expect(modes.mode(for: a.id) == .keyboard)
            let recovered = TVDeviceSync.recover(a, at: newA, saved: [a, b], discovered: [newA, newB], modes: modes)
            #expect(recovered?.map(\.id) == [newA.id, newB.id])
            #expect(recovered?.map(\.token) == [a.token, b.token])
            #expect(modes.mode(for: newA.id) == .keyboard)
            #expect(modes.mode(for: newB.id) == .eyesFree)
        }
    }

    @Test func discoveryConsolidatesAnAlreadySavedCopyOfTheSameHardware() {
        withPreferences { modes, _ in
            let a = TVDevice(name: "A", brand: .samsung, host: "192.0.2.1", token: "token", macAddress: "02:00:00:00:00:01")
            var copy = a.withoutCredentials
            copy.host = "192.0.2.2"
            modes.save(.eyesFree, for: a.id)
            let saved = [copy, a]
            #expect(TVDeviceSync.relocation(of: a, from: saved, to: [copy]) == copy)
            let recovered = TVDeviceSync.recover(a, at: copy, saved: saved, discovered: [copy], modes: modes)
            #expect(recovered?.map(\.id) == [copy.id])
            #expect(recovered?.first?.token == a.token)
            #expect(modes.mode(for: copy.id) == .eyesFree)
        }
    }

    @Test func anExistingUnpairedDuplicateKeepsTheOlderLocalPairingAndDestinationMode() {
        withPreferences { modes, _ in
            let paired = TVDevice(name: "Den", brand: .samsung, host: "192.0.2.1", token: "token", macAddress: "02:00:00:00:00:01")
            var current = paired.withoutCredentials
            current.host = "192.0.2.2"
            modes.save(.keyboard, for: current.id)
            let local = [paired, current]
            let shared = TVDeviceSync.firstJoin([current], local: local)
            #expect(shared == [current])
            let result = TVDeviceSync.merge(shared, preserving: local, modes: modes)
            #expect(result.map(\.id) == [current.id])
            #expect(result.first?.token == paired.token)
            #expect(modes.mode(for: current.id) == .keyboard)
        }
    }

    @Test func selectedDuplicateKeepsItsStartupToolWhenPairingMovesToIt() {
        withPreferences { modes, _ in
            let paired = TVDevice(name: "Den", brand: .samsung, host: "192.0.2.1", token: "token",
                                  macAddress: "02:00:00:00:00:01")
            var selected = paired.withoutCredentials
            selected.host = "192.0.2.2"
            modes.setStartupTool(.keyboard, for: paired.id)
            modes.setStartupTool(.keypad, for: selected.id)
            modes.save(.eyesFree, for: paired.id)
            let result = TVDeviceSync.merge([selected], preserving: [paired, selected], modes: modes,
                                            selectedID: selected.id)
            #expect(result.first?.token == paired.token)
            #expect(modes.startupTool(for: selected.id) == .keypad)
            #expect(modes.mode(for: selected.id) == .eyesFree)
        }
    }

    @Test func incomingPlaceholderMACPreservesTheLastValidLocalAddress() {
        withPreferences { modes, _ in
            let local = TVDevice(name: "Samsung TV", brand: .samsung, host: "192.0.2.1", token: "local",
                                 macAddress: "02:00:00:00:00:01")
            var placeholder = local.withoutCredentials
            placeholder.macAddress = "00:00:00:00:00:00"
            #expect(TVDeviceSync.merge([placeholder], preserving: [local], modes: modes) == [local])
        }
    }

    @Test func renamingAtTheSameAddressKeepsTheMode() {
        withPreferences { modes, _ in
            let local = TVDevice(name: "Old name", brand: .lg, host: "192.0.2.10", token: "local-test-token")
            var renamed = local.withoutCredentials; renamed.name = "New name"
            modes.save(.keyboard, for: local.id)
            let adopted = TVDeviceSync.merge([renamed], preserving: [local], modes: modes)
            #expect(adopted[0].name == "New name")
            #expect(adopted[0].token == local.token)
            #expect(modes.mode(for: renamed.id) == .keyboard)
        }
    }

    @Test func repeatedSyncPreservesLaterChoicesAndUnrelatedModes() {
        withPreferences { modes, _ in
            let local = TVDevice(name: "Room", brand: .lg, host: "192.0.2.10")
            var moved = local; moved.host = "192.0.2.11"
            modes.save(.eyesFree, for: local.id)
            modes.save(.keyboard, for: "unrelated-tv")
            let adopted = TVDeviceSync.merge([moved], preserving: [local], modes: modes)
            modes.save(.keypad, for: moved.id)
            _ = TVDeviceSync.merge([moved], preserving: adopted, modes: modes)
            #expect(modes.mode(for: moved.id) == .keypad)
            #expect(modes.mode(for: "unrelated-tv") == .keyboard)
            #expect(modes.mode(for: local.id) == .standard)
        }
    }
}

// AppModel transport and persistence fixtures are shared by the serialized driver suite.
extension RemoteDriverTests {
    @Test(arguments: ["00:00:00:00:00:00", "01:00:5e:00:00:01", "02-AA-00-00-00-02"])
    func samsungRefreshKeepsOnlyAValidMAC(_ reported: String) async {
        let original = "02:00:00:00:00:01"
        let device = TVDevice(name: "Den", brand: .samsung, host: "192.0.2.8", token: "paired", macAddress: original)
        let driver = SamsungDriver(device: device)
        var didRead = false
        LocalHTTP.getResponse = { _, _ in
            didRead = true
            return Data("{\"device\":{\"wifiMac\":\"\(reported)\"}}".utf8)
        }
        defer { driver.disconnect(); LocalHTTP.reset() }
        driver.connect()
        LocalWebSocket.instances.last?.onText?("{\"event\":\"ms.channel.connect\"}")
        let deadline = ContinuousClock.now + .seconds(2)
        while !didRead, ContinuousClock.now < deadline { await Task.yield() }
        #expect(didRead)
        await Task.yield()
        #expect(driver.device.macAddress == (TVDevice.normalizedMACAddress(reported) ?? original))
    }

    @Test func adoptingAnOlderClientListPreservesLocalIdentityWithoutPublishingItBack() {
        let model = AppModel()
        let known = TVDevice(name: "Roku", brand: .roku, host: "192.0.2.88",
                             rokuIdentity: .init(serialNumber: "KNOWN", deviceID: nil))
        model.select(known)
        defer {
            DeviceStore.didSave = nil
            DeviceStore.shared = nil
            model.sceneDidEnterBackground()
            DeviceStore.currentID = nil
        }
        var sharedWrites = 0
        var localWrites: [[TVDevice]] = []
        DeviceStore.didSave = { devices, shared in
            if shared { sharedWrites += 1 } else { localWrites.append(devices) }
        }
        var legacy = known
        legacy.rokuIdentity = nil
        DeviceStore.shared = [legacy]
        func notify() {
            NotificationCenter.default.post(name: CloudSettings.didChange, object: nil,
                                            userInfo: ["keys": [CloudSettings.devices]])
        }
        notify()
        #expect(localWrites.last == [known])
        #expect(sharedWrites == 0)
        DeviceStore.shared = []
        notify()
        #expect(model.currentID == nil)
        #expect(localWrites.last == [])
        #expect(sharedWrites == 0)
    }
}
