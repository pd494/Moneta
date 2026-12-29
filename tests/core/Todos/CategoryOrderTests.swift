import Testing

@testable import Moneta

private let ownLists = ["inbox", "work", "laundry"]
private let usual = ["all"] + ownLists + ["reminders", "completed"]

@Test func categoriesStartWithAllAndEndWithCompleted() {
    #expect(CategoryOrder.arrange(usual, lists: ownLists, like: []) == usual)
}

@Test(arguments: ["all", "work", "reminders", "completed"], 0...5)
func anyCategoryCanMoveToAnyPlace(id: String, index: Int) {
    let moved = CategoryOrder.move(id, to: index, among: usual, in: usual)
    #expect(moved.firstIndex(of: id) == index)
    #expect(moved.filter { $0 != id } == usual.filter { $0 != id })
    #expect(CategoryOrder.arrange(usual, lists: moved.filter(ownLists.contains), like: moved) == moved)
}

@Test func movingAmongTheSectionsLeavesAllWhereItIs() {
    let sections = usual.filter { $0 != "all" }
    #expect(CategoryOrder.move("completed", to: 0, among: sections, in: usual) == ["all", "completed", "inbox", "work", "laundry", "reminders"])
    #expect(CategoryOrder.move("inbox", to: 4, among: sections, in: usual) == ["all", "work", "laundry", "reminders", "completed", "inbox"])
}

@Test func theSavedOrderSurvivesNewRemovedAndMovedCategories() {
    let saved = ["completed", "inbox", "all", "work", "gone", "laundry", "laundry"]
    let now = ["all", "work", "inbox", "laundry", "new", "reminders", "completed"]
    #expect(CategoryOrder.arrange(now, lists: ["work", "inbox", "laundry", "new"], like: saved) == ["completed", "work", "all", "inbox", "laundry", "new", "reminders"])
}
