enum AndroidTVPairingCode {
    static func bytes(from raw: String) -> [UInt8]? {
        let code = raw.uppercased().filter { !$0.isWhitespace }
        guard code.count == 6 else { return nil }

        let digits = code.compactMap(\.hexDigitValue)
        guard digits.count == code.count else { return nil }

        return stride(from: 0, to: digits.count, by: 2).map { index in
            UInt8(digits[index] * 16 + digits[index + 1])
        }
    }
}
