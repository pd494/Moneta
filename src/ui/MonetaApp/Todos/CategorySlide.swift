import SwiftUI

extension TodoStore {
    struct Slide {
        let id: String
        let from: Int
        let last: Int
        let origin: CGFloat
        var start: CGFloat
        let lead: CGFloat
        var finger: CGFloat
        var slot: Int
        var settled = false

        var shift: CGFloat {
            let rows = min(max((finger - start) / TodoHeader.height, -0.5 - CGFloat(from)), CGFloat(last - from) + 0.5)
            return (rows - CGFloat(slot - from)) * TodoHeader.height
        }
    }

    var slid: [Category] { sliding.map { ordered(moving: $0.id, to: $0.slot) } ?? lists }

    func slide(from point: CGPoint) -> Bool {
        guard headed, lists.count > 1,
              let held = entries.first(where: { $0.category?.list != nil && layout.frame(of: $0.id)?.contains(point) == true }),
              let index = lists.firstIndex(where: { $0.id == held.section }) else { return false }
        let lead = point.y - layout.viewport.minY - (CGFloat(index) + 0.5) * TodoHeader.height
        sliding = Slide(id: held.section, from: index, last: lists.count - 1, origin: point.y, start: point.y, lead: lead, finger: point.y, slot: index)
        return true
    }

    func slide(to y: CGFloat, animation: Animation?) {
        guard let held = sliding else { return }
        sliding?.finger = y
        let slot = min(max(held.from + Int(((y - held.start) / TodoHeader.height).rounded()), 0), lists.count - 1)
        if slot != held.slot { withAnimation(animation) { sliding?.slot = slot } }
    }

    func settleSlide(_ id: String?, animation: Animation?) {
        guard id != nil, sliding?.id == id else { return }
        sliding?.settled = true
        withAnimation(animation) { followSlide(animation: animation) }
    }

    func followSlide(animation: Animation?) {
        guard let held = sliding, held.settled else { return }
        sliding?.start = layout.content.minY + (CGFloat(held.from) + 0.5) * TodoHeader.height
        slide(to: held.finger, animation: animation)
    }

    func endSlide(keep: Bool) {
        guard let held = sliding else { return }
        sliding = nil
        if keep { reorder(held.id, to: held.slot) }
    }

    func isFolded(_ category: Category) -> Bool { folded.contains(category.id) }

    func fold(_ category: Category) {
        if folded.remove(category.id) == nil { folded.insert(category.id) }
    }
}
