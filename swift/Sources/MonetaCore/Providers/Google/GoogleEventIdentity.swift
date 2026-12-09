enum GoogleEventIdentity {
    private static let digits = Array("0123456789abcdefghijklmnopqrstuv")
    private static let foreignMark = "vvvvvvvv"

    static func eventID(remote: String) -> EventID? {
        EventID(remote) ?? EventID(foreignMark + encoded(Array(remote.utf8)))
    }

    static func remoteID(_ id: EventID) -> String {
        guard id.rawValue.hasPrefix(foreignMark), let bytes = decoded(id.rawValue.dropFirst(foreignMark.count)),
              let remote = String(bytes: bytes, encoding: .utf8), EventID(remote) == nil else { return id.rawValue }
        return remote
    }

    static func remoteID(_ target: OccurrenceID) -> String {
        switch target {
        case .event(let id): remoteID(id)
        case .instance(let key): remoteID(key.series) + target.stableID.dropFirst(key.series.rawValue.count)
        }
    }

    private static func encoded(_ bytes: [UInt8]) -> String {
        var text = ""
        var buffer = 0
        var bits = 0
        for byte in bytes {
            buffer = (buffer << 8 | Int(byte)) & 0xFFF
            bits += 8
            while bits >= 5 {
                bits -= 5
                text.append(digits[buffer >> bits & 31])
            }
        }
        if bits > 0 { text.append(digits[buffer << (5 - bits) & 31]) }
        return text
    }

    private static func decoded(_ text: Substring) -> [UInt8]? {
        var bytes: [UInt8] = []
        var buffer = 0
        var bits = 0
        for character in text {
            guard let value = digits.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5 | value) & 0xFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(buffer >> bits & 0xFF))
            }
        }
        return bytes
    }
}
