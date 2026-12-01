import Foundation

/// Shared devices carry addresses and names; pairing and control modes stay local.
@MainActor
enum TVDeviceSync {
    static func merge(_ shared: [TVDevice], preserving local: [TVDevice],
                      modes: RemoteModePreferences) -> [TVDevice] {
        shared.map { tv in
            guard let previous = local.first(where: { $0.id == tv.id })
                ?? relocation(of: tv, from: shared, to: local) else { return tv }
            if tv.hardwareMatches(previous) == false {
                modes.forget(tv.id)
                return tv.withoutCredentials
            }
            modes.move(from: previous.id, to: tv.id)
            var tv = tv
            tv.token = previous.token
            tv.samsungClientName = previous.samsungClientName
            tv.isPaired = previous.isPaired
            tv.macAddress = tv.macAddress ?? previous.macAddress
            tv.rokuIdentity = tv.rokuIdentity?.preservingMissingFields(from: previous.rokuIdentity) ?? previous.rokuIdentity
            return tv
        }
    }

    /// A move must be unambiguous in both directions. An address that belongs to another
    /// saved or rediscovered TV is never a relocation destination.
    static func relocation(of tv: TVDevice, from originals: [TVDevice], to candidates: [TVDevice]) -> TVDevice? {
        guard !candidates.contains(where: { $0.host == tv.host }) else { return nil }
        let matches = matching(tv, in: candidates)
        guard matches.count == 1, let moved = matches.first,
              !originals.contains(where: { $0.host == moved.host }) else { return nil }
        let reverse = matching(moved, in: originals)
        return reverse.count == 1 && reverse.first?.id == tv.id ? moved : nil
    }

    private static func matching(_ tv: TVDevice, in devices: [TVDevice]) -> [TVDevice] {
        let sameBrand = devices.filter { $0.brand == tv.brand }
        let sameHardware = sameBrand.filter { tv.hardwareMatches($0) == true }
        if !sameHardware.isEmpty { return sameHardware }
        guard allowsLegacyNameMatch(tv) else { return [] }
        return sameBrand.filter { $0.name == tv.name && allowsLegacyNameMatch($0) && tv.hardwareMatches($0) == nil }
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
