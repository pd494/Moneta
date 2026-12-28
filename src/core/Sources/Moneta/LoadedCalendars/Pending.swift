public struct Pending<Value: Sendable, Change: Sendable>: Sendable {
    public var saved: Value
    private var changes: [Change] = []
    private let applying: @Sendable (Value, Change) -> Value

    public init(_ saved: Value, applying: @escaping @Sendable (Value, Change) -> Value) {
        self.saved = saved
        self.applying = applying
    }

    public var shown: Value { changes.reduce(saved, applying) }

    public mutating func add(_ change: Change) {
        changes.append(change)
    }

    public mutating func finishFirst(kept: Bool) {
        let change = changes.removeFirst()
        if kept { saved = applying(saved, change) }
    }
}
