public struct Identifier<Kind>: Sendable, Hashable, Codable, LosslessStringConvertible {
    public let rawValue: String

    public init?(_ description: String) {
        guard !description.isEmpty, !description.contains(where: \.isWhitespace) else { return nil }
        rawValue = description
    }

    public init(from decoder: any Decoder) throws { self = try decoder.decodeString(Self.init) }
    public func encode(to encoder: any Encoder) throws { try encoder.encodeString(rawValue) }
    public var description: String { rawValue }
}

public enum IdentifierKind {
    public enum Account {}
    public enum Todo {}
    public enum TodoList {}
    public enum Label {}
    public enum Receipt {}
}

public typealias AccountID = Identifier<IdentifierKind.Account>
public typealias TodoID = Identifier<IdentifierKind.Todo>
public typealias TodoListID = Identifier<IdentifierKind.TodoList>
public typealias LabelID = Identifier<IdentifierKind.Label>
public typealias ReceiptID = Identifier<IdentifierKind.Receipt>
