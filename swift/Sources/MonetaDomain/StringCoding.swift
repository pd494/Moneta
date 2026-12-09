extension Decoder {
    func decodeString<Value>(_ parse: (String) -> Value?) throws -> Value {
        let raw = try singleValueContainer().decode(String.self)
        guard let value = parse(raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: "Invalid value \(raw)"))
        }
        return value
    }
}

extension Encoder {
    func encodeString(_ value: String) throws {
        var container = singleValueContainer()
        try container.encode(value)
    }
}
