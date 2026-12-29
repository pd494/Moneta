public enum CategoryOrder {
    public static func arrange(_ usual: [String], lists: [String], like saved: [String]) -> [String] {
        var seen: Set<String> = []
        let known = saved.filter { usual.contains($0) && seen.insert($0).inserted }
        guard !known.isEmpty else { return usual }
        var waiting = lists[...]
        var order = known.compactMap { lists.contains($0) ? waiting.popFirst() : $0 }
        let end = order.lastIndex(where: lists.contains).map { $0 + 1 } ?? order.count
        order.insert(contentsOf: waiting, at: end)
        for (index, id) in usual.enumerated() where !order.contains(id) {
            let before = index > 0 ? order.firstIndex(of: usual[index - 1]) : nil
            order.insert(id, at: before.map { $0 + 1 } ?? 0)
        }
        return order
    }

    public static func move(_ id: String, to index: Int, among shown: [String], in order: [String]) -> [String] {
        let others = shown.filter { $0 != id }
        var moved = order.filter { $0 != id }
        guard moved.count < order.count, let last = others.last else { return order }
        let next = index < others.count ? moved.firstIndex(of: others[max(index, 0)]) : moved.firstIndex(of: last).map { $0 + 1 }
        moved.insert(id, at: next ?? moved.count)
        return moved
    }
}
