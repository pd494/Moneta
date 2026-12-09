public struct CalendarHint: Sendable, Hashable {
    public let id: CalendarID
    public let name: String
    public let isDefault: Bool

    public init(id: CalendarID, name: String, isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
    }
}
