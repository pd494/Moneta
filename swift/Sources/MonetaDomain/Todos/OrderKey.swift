public struct OrderKey: Sendable, Hashable, Comparable, LosslessStringConvertible {
    public static let maximumLength = 64
    public static let middle = OrderKey(places: [31])

    private static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)
    private static let lowestPlace = 0
    private static let highestPlace = 61

    public let rawValue: String

    public init?(_ description: String) {
        guard (1...Self.maximumLength).contains(description.utf8.count), description.utf8.allSatisfy(Self.digits.contains) else {
            return nil
        }
        rawValue = description
    }

    private init(places: [Int]) {
        rawValue = String(decoding: places.map { Self.digits[$0] }, as: UTF8.self)
    }

    public var description: String { rawValue }

    public static func < (lhs: OrderKey, rhs: OrderKey) -> Bool {
        lhs.rawValue.utf8.lexicographicallyPrecedes(rhs.rawValue.utf8)
    }

    public static func between(_ low: OrderKey?, _ high: OrderKey?) -> OrderKey? {
        let places = switch (low, high) {
        case (nil, nil): middle.places
        case (let low?, nil): after(low.places)
        case (nil, let high?): before(high.places)
        case (let low?, let high?): midpoint(low.places, high.places)
        }
        let key = OrderKey(places: places)
        guard places.count <= maximumLength, low.map({ $0 < key }) ?? true, high.map({ key < $0 }) ?? true else { return nil }
        return key
    }

    private var places: [Int] {
        rawValue.utf8.compactMap { Self.digits.firstIndex(of: $0) }
    }

    private static func after(_ low: [Int]) -> [Int] {
        guard let index = low.firstIndex(where: { $0 < highestPlace }) else { return low + [lowestPlace + 1] }
        return low[..<index] + [low[index] + 1]
    }

    private static func before(_ high: [Int]) -> [Int] {
        guard let index = high.firstIndex(where: { $0 > lowestPlace + 1 }) else { return midpoint([], high) }
        return high[..<index] + [high[index] - 1]
    }

    private static func midpoint(_ low: [Int], _ high: [Int]?) -> [Int] {
        if let high {
            let padded = low + repeatElement(lowestPlace, count: max(0, high.count - low.count))
            let shared = zip(padded, high).prefix { $0 == $1 }.count
            if shared > 0 {
                return Array(high[..<shared]) + midpoint(Array(low.dropFirst(shared)), Array(high.dropFirst(shared)))
            }
        }
        let first = low.first ?? lowestPlace
        let limit = high?.first ?? highestPlace + 1
        if limit - first > 1 { return [(first + limit + 1) / 2] }
        if let high, high.count > 1 { return [high[0]] }
        return [first] + midpoint(Array(low.dropFirst()), nil)
    }
}
