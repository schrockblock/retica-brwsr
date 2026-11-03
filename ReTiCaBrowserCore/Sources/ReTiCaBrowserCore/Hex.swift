import Foundation

extension Data {
    /// Parses a non-delimited hex string. Nil for odd length or a non-hex character.
    public init?(hex: String) {
        let chars = Array(hex)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let high = chars[i].hexDigitValue, let low = chars[i + 1].hexDigitValue else { return nil }
            bytes.append(UInt8(high << 4 | low))
            i += 2
        }
        self = Data(bytes)
    }

    /// Lowercase hex, as RNS prints destination hashes.
    public var hex: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
