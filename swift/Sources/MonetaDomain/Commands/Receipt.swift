public struct Receipt: Sendable, Hashable {
    public let id: ReceiptID
    public let created: [CreatedEntity]
    public let canUndo: Bool

    public init(id: ReceiptID, created: [CreatedEntity], canUndo: Bool) {
        self.id = id
        self.created = created
        self.canUndo = canUndo
    }
}

public enum CreatedEntity: Sendable, Hashable {
    case event(EventID)
    case todo(TodoID)
}
