import SwiftUI

extension TodoStore {
    struct Slide {
        let id: String
        let from: Int
        let origin: CGFloat
        var start: CGFloat
        let lead: CGFloat
        var finger: CGFloat
        var slot: Int

        var shift: CGFloat { finger - start - CGFloat(slot - from) * TodoHeader.height }
    }

    var slid: [Category] {
        guard let sliding, let from = lists.firstIndex(where: { $0.id == sliding.id }) else { return lists }
        var moved = lists
        moved.insert(moved.remove(at: from), at: min(sliding.slot, moved.count))
        return moved
    }

    func slide(from point: CGPoint) -> Bool {
        guard headed, lists.count > 1,
              let held = entries.first(where: { $0.category?.list != nil && layout.frame(of: $0.id)?.contains(point) == true }),
              let index = lists.firstIndex(where: { $0.id == held.section }) else { return false }
        let lead = point.y - layout.viewport.minY - (CGFloat(index) + 0.5) * TodoHeader.height
        sliding = Slide(id: held.section, from: index, origin: point.y, start: point.y, lead: lead, finger: point.y, slot: index)
        return true
    }

    func slide(to y: CGFloat, animation: Animation?) {
        guard let held = sliding else { return }
        sliding?.finger = y
        let slot = min(max(held.from + Int(((y - held.start) / TodoHeader.height).rounded()), 0), lists.count - 1)
        if slot != held.slot { withAnimation(animation) { sliding?.slot = slot } }
    }

    func endSlide(keep: Bool) {
        guard let held = sliding else { return }
        sliding = nil
        if keep, let category = lists.first(where: { $0.id == held.id }) { reorder(category, to: held.slot) }
    }

    func isFolded(_ category: Category) -> Bool { folded.contains(category.id) }

    func fold(_ category: Category) {
        if folded.remove(category.id) == nil { folded.insert(category.id) }
    }
}
