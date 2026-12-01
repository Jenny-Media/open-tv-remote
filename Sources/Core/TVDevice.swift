import CryptoKit
import Foundation

enum TVBrand: String, Codable, CaseIterable, Identifiable, Sendable {
    case androidTV
    case roku
    case samsung
    case lg

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .androidTV: "Google TV / Android TV"
        case .roku: "Roku"
        case .samsung: "Samsung"
        case .lg: "LG webOS"
        }
    }

    var shortName: String {
        switch self {
        case .androidTV: "Google TV"
        case .roku: "Roku"
        case .samsung: "Samsung"
        case .lg: "LG"
        }
    }

    /// Shown before pairing so people know what's about to appear on their TV.
    var pairingExplanation: String {
        switch self {
        case .androidTV: String(localized: "Choose Pair, then enter the code shown on your TV.")
        case .roku: String(localized: "Connects directly over your local network.")
        case .samsung: String(localized: "Choose Pair, then select Allow on your TV.")
        case .lg: String(localized: "Choose Pair, then use your TV remote to accept the connection on the TV.")
        }
    }

    var examples: String {
        switch self {
        case .androidTV: "Sony, TCL, Hisense, Philips, Sharp, Chromecast with Google TV, Nvidia Shield"
        case .roku: String(localized: "Roku TVs, Roku sticks and boxes")
        case .samsung: String(localized: "Samsung Tizen smart TVs (2016+)")
        case .lg: String(localized: "LG smart TVs running webOS")
        }
    }
}

struct TVDevice: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(brand.rawValue)@\(host)" }
    var name: String
    var brand: TVBrand
    var host: String
    var model: String?
    /// Samsung access token or LG client key, issued by the TV when the user allows us.
    var token: String?
    /// The name used to authorize this Samsung connection. Older records omit it.
    var samsungClientName: String? = nil
    /// Android TV: the TV has accepted our client certificate.
    var isPaired: Bool = false
    /// Samsung: Wi-Fi/Ethernet MAC, so we can wake the TV with a Wake-on-LAN packet.
    var macAddress: String?
    var rokuIdentity: RokuIdentity?

    struct RokuIdentity: Codable, Hashable, Sendable {
        private var serialFingerprint: String?
        private var deviceFingerprint: String?

        init?(serialNumber: String?, deviceID: String?) {
            func fingerprint(_ value: String?, field: String) -> String? {
                guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                      value != "UNKNOWN", value != "NONE", value != "UNAVAILABLE",
                      value.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
                      value.contains(where: { $0.isLetter || ($0.isNumber && $0 != "0") }) else { return nil }
                let scoped = "media.jenny.remotelab/roku/v1/\(field)/\(value)"
                return Data(SHA256.hash(data: Data(scoped.utf8))).base64EncodedString()
            }
            serialFingerprint = fingerprint(serialNumber, field: "serial-number")
            deviceFingerprint = fingerprint(deviceID, field: "device-id")
            if serialFingerprint == nil && deviceFingerprint == nil { return nil }
        }

        func matches(_ other: Self) -> Bool? {
            let fields = [(serialFingerprint, other.serialFingerprint), (deviceFingerprint, other.deviceFingerprint)]
            var match: Bool?
            for (saved, reported) in fields {
                guard let saved, let reported else { continue }
                guard saved == reported else { return false }
                match = true
            }
            return match
        }

        func preservingMissingFields(from old: Self?) -> Self {
            guard let old, matches(old) != false else { return self }
            var combined = self
            combined.serialFingerprint = serialFingerprint ?? old.serialFingerprint
            combined.deviceFingerprint = deviceFingerprint ?? old.deviceFingerprint
            return combined
        }
    }

    /// Only a nonzero unicast address can identify one TV across network address changes.
    static func normalizedMACAddress(_ address: String?) -> String? {
        guard let address else { return nil }
        let parts = address.lowercased().split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6, parts.allSatisfy({ $0.utf8.count == 2 && $0.allSatisfy(\.isHexDigit) }),
              let first = UInt8(parts[0], radix: 16), first & 1 == 0,
              parts.contains(where: { $0 != "00" }) else { return nil }
        return parts.joined(separator: ":")
    }

    func hardwareMatches(_ other: TVDevice) -> Bool? {
        if brand == .roku {
            guard let rokuIdentity, let otherIdentity = other.rokuIdentity else { return nil }
            return rokuIdentity.matches(otherIdentity)
        }
        guard let mac = Self.normalizedMACAddress(macAddress),
              let otherMAC = Self.normalizedMACAddress(other.macAddress) else { return nil }
        return mac == otherMAC
    }

    /// What another device may know about this TV: pairing is between one device and the TV.
    var withoutCredentials: TVDevice {
        var shared = self
        shared.token = nil
        shared.samsungClientName = nil
        shared.isPaired = false
        return shared
    }

    var hasCredentials: Bool {
        switch brand {
        case .roku: true
        case .androidTV: isPaired
        case .samsung, .lg: token != nil
        }
    }
}
