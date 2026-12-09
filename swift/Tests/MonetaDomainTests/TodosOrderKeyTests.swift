import MonetaDomain
import Testing

struct TodosOrderKeyTests {
    @Test func `keys inserted again and again between the same two neighbors stay ordered and short`() throws {
        let low = try #require(OrderKey("a0"))
        var high = try #require(OrderKey("a1"))
        var inserted: [OrderKey] = []
        for _ in 0..<250 {
            high = try #require(OrderKey.between(low, high))
            inserted.append(high)
        }

        #expect(inserted.allSatisfy { low < $0 })
        #expect(zip(inserted, inserted.dropFirst()).allSatisfy { $1 < $0 })
        #expect(inserted.map(\.rawValue.count).max()! <= OrderKey.maximumLength)
    }

    @Test func `a thousand appends stay ordered and short`() throws {
        var keys = [try #require(OrderKey.between(nil, nil))]
        for _ in 0..<1000 {
            keys.append(try #require(OrderKey.between(keys.last, nil)))
        }

        #expect(zip(keys, keys.dropFirst()).allSatisfy { $0 < $1 })
        #expect(keys.map(\.rawValue.count).max()! <= 20)
    }

    @Test(arguments: [("a0", "a1"), ("Z", "a0"), ("a0", "mj0abc12"), ("1", "2"), ("zz", "zzz1")])
    func `a key fits between keys written by other clients`(low: String, high: String) throws {
        let low = try #require(OrderKey(low)), high = try #require(OrderKey(high))
        let key = try #require(OrderKey.between(low, high))

        #expect(low < key && key < high)
        #expect(try #require(OrderKey.between(nil, low)) < low)
        #expect(high < (try #require(OrderKey.between(high, nil))))
    }

    @Test func `no key fits between a key and itself or a key and its zero extension`() throws {
        let key = try #require(OrderKey("a1"))

        #expect(OrderKey.between(key, key) == nil)
        #expect(OrderKey.between(key, OrderKey("a10")) == nil)
        #expect(OrderKey("a-1") == nil)
    }
}
