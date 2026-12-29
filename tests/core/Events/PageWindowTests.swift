import Testing

@testable import Moneta

@Test func pagesNearTodayShareOneWindow() {
    let today = 9_492
    let window = PageWindow.pages(around: today, today: today)
    for page in today - 499...today + 499 {
        #expect(PageWindow.pages(around: page, today: today) == window)
    }
}

@Test func everyPageKeepsItsNeighborsInTheWindow() {
    for page in stride(from: -30_000, through: 30_000, by: 7) {
        let window = PageWindow.pages(around: page, today: 9_492)
        #expect(window.lowerBound <= page - 100 && page + 100 <= window.upperBound)
    }
}
