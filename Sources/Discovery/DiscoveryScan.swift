import Foundation

struct DiscoveredTV: Identifiable, Hashable {
    var id: String { "\(brand.rawValue)@\(host)" }
    var name: String
    let brand: TVBrand
    let host: String
    var model: String?
    var macAddress: String?
    var rokuIdentity: TVDevice.RokuIdentity?

    var device: TVDevice { TVDevice(name: name, brand: brand, host: host, model: model, macAddress: macAddress, rokuIdentity: rokuIdentity) }
}

/// Only the current scan may publish results or resolve Bonjour services.
struct DiscoveryScan {
    private(set) var id: UUID?
    private(set) var found: [DiscoveredTV] = []
    private var probesFinished = false
    private var resolving: Set<String> = []
    var completed: Bool { id != nil && probesFinished && resolving.isEmpty }

    mutating func begin() -> UUID {
        let id = UUID()
        self.id = id
        found.removeAll(keepingCapacity: true)
        probesFinished = false
        resolving.removeAll()
        return id
    }

    mutating func stop() {
        id = nil
        probesFinished = false
        resolving.removeAll()
    }

    mutating func finish(_ id: UUID) {
        guard self.id == id else { return }
        probesFinished = true
    }

    mutating func startResolving(_ name: String, from id: UUID) -> Bool {
        guard self.id == id else { return false }
        return resolving.insert(name).inserted
    }

    mutating func endResolving(_ name: String, from id: UUID) {
        guard self.id == id else { return }
        resolving.remove(name)
    }

    mutating func add(_ tv: DiscoveredTV, from id: UUID) {
        guard self.id == id else { return }
        if let i = found.firstIndex(where: { $0.id == tv.id }) {
            // Prefer a real name over a placeholder.
            if found[i].name.hasPrefix(found[i].brand.shortName) && !tv.name.hasPrefix(tv.brand.shortName) {
                found[i].name = tv.name
            }
            if found[i].model == nil { found[i].model = tv.model }
            if found[i].macAddress == nil { found[i].macAddress = tv.macAddress }
            if let identity = tv.rokuIdentity { found[i].rokuIdentity = identity.preservingMissingFields(from: found[i].rokuIdentity) }
        } else {
            found.append(tv)
            found.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }
}
