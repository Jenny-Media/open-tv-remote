import Foundation

/// Changes to local preferences keyed by a saved TV's network address.
struct TVDeviceChanges {
    var removed: Set<String> = []
    var moves: [String: String] = [:]
    var duplicates: Set<String> = []
}

/// Shared devices carry addresses and names; pairing and control modes stay local.
@MainActor
enum TVDeviceSync {
    static func merge(_ shared: [TVDevice], preserving local: [TVDevice],
                      modes: RemoteModePreferences, selectedID: String? = nil,
                      didReconcile: (TVDeviceChanges) -> Void = { _ in }) -> [TVDevice] {
        let matches = previousDevices(for: shared, from: local)
        var moves: [String: String] = [:]
        var replaced: Set<String> = []
        var duplicates: Set<String> = []
        let merged = shared.map { incoming in
            var tv = incoming.withoutCredentials
            tv.macAddress = TVDevice.normalizedMACAddress(tv.macAddress)
            guard let previous = matches[tv.id] else {
                if local.contains(where: { $0.id == tv.id }) { replaced.insert(tv.id) }
                return tv
            }
            if previous.id != tv.id {
                moves[previous.id] = tv.id
                if local.contains(where: { $0.id == tv.id && tv.hardwareMatches($0) == true }) { duplicates.insert(tv.id) }
            }
            tv.token = previous.token
            tv.samsungClientName = previous.samsungClientName
            tv.isPaired = previous.isPaired
            tv.macAddress = tv.macAddress ?? TVDevice.normalizedMACAddress(previous.macAddress)
            tv.rokuIdentity = tv.rokuIdentity?.preservingMissingFields(from: previous.rokuIdentity) ?? previous.rokuIdentity
            return tv
        }
        let removed = Set(local.map(\.id)).subtracting(merged.map(\.id)).union(replaced)
        // Pairing can stay at an already saved address even when the active session
        // follows a duplicate there. Carry its choices without moving pairing or Watch data.
        var modeMoves = moves
        var modeDuplicates = duplicates
        if let selected = local.first(where: { $0.id == selectedID }),
           !matches.values.contains(where: { $0.id == selected.id }) {
            let survivors = hardwareMatches(selected, in: merged)
            if survivors.count == 1, let survivor = survivors.first, !moves.values.contains(survivor.id) {
                modeMoves[selected.id] = survivor.id
                if let existing = matches[survivor.id], selected.hardwareMatches(existing) == true {
                    modeDuplicates.insert(survivor.id)
                }
            }
        }
        modes.apply(moves: modeMoves, clearing: removed, keepingDestinationModes: modeDuplicates)
        didReconcile(TVDeviceChanges(removed: removed, moves: moves, duplicates: duplicates))
        return merged
    }

    /// At first join, the cloud supplies the current address. Retain local-only TVs,
    /// including namesakes, without adding the old address of positively identified hardware.
    static func firstJoin(_ shared: [TVDevice], local: [TVDevice]) -> [TVDevice] {
        let sharedIDs = Set(shared.map(\.id))
        return shared + local.filter { !sharedIDs.contains($0.id) && hardwareMatches($0, in: shared).count != 1 }
    }

    /// Match each local pairing at most once. Resolve known hardware before an address
    /// with incomplete identity can claim a pairing that belongs elsewhere in the snapshot.
    static func previousDevices(for incoming: [TVDevice], from local: [TVDevice]) -> [String: TVDevice] {
        var matches: [String: TVDevice] = [:]
        var used: Set<String> = []
        func assign(_ tv: TVDevice, _ previous: TVDevice) {
            matches[tv.id] = previous
            used.insert(previous.id)
        }

        for tv in incoming {
            if let previous = local.first(where: { $0.id == tv.id && tv.hardwareMatches($0) == true }) {
                // A previous first join may already have saved the new address as an
                // unpaired duplicate. Keep a verified pairing from the older address.
                let paired = hardwareMatches(tv, in: local).filter(\.hasCredentials)
                if !previous.hasCredentials, paired.count == 1, let authorized = paired.first,
                   hardwareMatches(authorized, in: incoming).count == 1 {
                    assign(tv, authorized)
                } else {
                    assign(tv, previous)
                }
            }
        }
        for tv in incoming where matches[tv.id] == nil {
            let candidates = hardwareMatches(tv, in: local)
            if candidates.count == 1, let previous = candidates.first, !used.contains(previous.id),
               hardwareMatches(previous, in: incoming).count == 1 {
                assign(tv, previous)
            }
        }
        for tv in incoming where matches[tv.id] == nil {
            if let previous = local.first(where: { $0.id == tv.id }), !used.contains(previous.id),
               tv.hardwareMatches(previous) != false {
                assign(tv, previous)
            } else if let previous = nameRelocation(of: tv, from: incoming, to: local), !used.contains(previous.id) {
                assign(tv, previous)
            }
        }
        return matches
    }

    static func relocation(of tv: TVDevice, from originals: [TVDevice], to candidates: [TVDevice]) -> TVDevice? {
        // A saved duplicate at the discovered address is safe to consolidate only when
        // the scan identifies a single location for this hardware.
        let hardware = hardwareMatches(tv, in: candidates)
        if hardware.count == 1, let found = hardware.first, found.host != tv.host {
            let profiles = hardwareMatches(found, in: originals)
            if profiles.allSatisfy({ $0.id == tv.id || $0.id == found.id }) { return found }
        }
        return nameRelocation(of: tv, from: originals, to: candidates)
    }

    /// Follow occupied addresses only when the completed scan locates each displaced
    /// profile by hardware. Apply the entire move together so a swap keeps both pairings.
    static func recover(_ selected: TVDevice, at address: TVDevice, saved: [TVDevice],
                        discovered: [TVDevice], modes: RemoteModePreferences,
                        didReconcile: (TVDeviceChanges) -> Void = { _ in }) -> [TVDevice]? {
        guard saved.contains(where: { $0.id == selected.id }), selected.brand == address.brand,
              selected.host != address.host, selected.hardwareMatches(address) != false else { return nil }
        var updated: [String: TVDevice] = [:]
        var duplicates: Set<String> = []
        var source = selected
        var destination = address
        while updated[source.id] == nil {
            var moved = source
            moved.host = destination.host
            moved.macAddress = TVDevice.normalizedMACAddress(destination.macAddress) ?? TVDevice.normalizedMACAddress(source.macAddress)
            moved.rokuIdentity = destination.rokuIdentity?.preservingMissingFields(from: source.rokuIdentity) ?? source.rokuIdentity
            updated[source.id] = moved

            let occupants = saved.filter { $0.host == destination.host }
            guard let occupant = occupants.first else { break }
            guard occupants.count == 1, destination.hardwareMatches(source) == true else { return nil }
            if occupant.id == destination.id, destination.hardwareMatches(occupant) == true {
                if !source.hasCredentials, occupant.hasCredentials {
                    moved.token = occupant.token
                    moved.samsungClientName = occupant.samsungClientName
                    moved.isPaired = occupant.isPaired
                    updated[source.id] = moved
                }
                duplicates.insert(occupant.id)
                break
            }
            guard let next = relocation(of: occupant, from: saved, to: discovered),
                  occupant.hardwareMatches(next) == true else { return nil }
            source = occupant
            destination = next
        }
        let moves = updated.mapValues(\.id)
        modes.apply(moves: moves, clearing: [], keepingDestinationModes: duplicates)
        didReconcile(TVDeviceChanges(moves: moves, duplicates: duplicates))
        return saved.compactMap { duplicates.contains($0.id) ? nil : updated[$0.id] ?? $0 }
    }

    private static func hardwareMatches(_ tv: TVDevice, in devices: [TVDevice]) -> [TVDevice] {
        devices.filter { tv.brand == $0.brand && tv.hardwareMatches($0) == true }
    }

    private static func nameRelocation(of tv: TVDevice, from originals: [TVDevice], to candidates: [TVDevice]) -> TVDevice? {
        guard allowsLegacyNameMatch(tv), !candidates.contains(where: { $0.host == tv.host }),
              hardwareMatches(tv, in: candidates).isEmpty else { return nil }
        func namesakes(_ device: TVDevice, in list: [TVDevice]) -> [TVDevice] {
            list.filter { $0.brand == device.brand && $0.name == device.name && allowsLegacyNameMatch($0)
                && device.hardwareMatches($0) == nil }
        }
        let matches = namesakes(tv, in: candidates)
        guard matches.count == 1, let moved = matches.first,
              !originals.contains(where: { $0.host == moved.host }),
              hardwareMatches(moved, in: originals).isEmpty else { return nil }
        let reverse = namesakes(moved, in: originals)
        return reverse.count == 1 && reverse.first?.id == tv.id ? moved : nil
    }

    private static func allowsLegacyNameMatch(_ tv: TVDevice) -> Bool {
        // All Rokus can report an identity on their next successful device-info read.
        guard tv.brand != .roku else { return false }
        let name = tv.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let words = name.components(separatedBy: CharacterSet.alphanumerics.inverted)
        let vendorWords = tv.brand == .androidTV ? ["android", "google"] : [tv.brand.shortName.lowercased()]
        return !name.isEmpty && name != "tv" && name != "smart tv" && name != tv.model?.lowercased()
            && !vendorWords.contains(where: words.contains)
    }
}
