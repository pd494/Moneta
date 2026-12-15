import Testing

@testable import Moneta

private let rows = MonthRows(height: 107.4285714)

@Test func eachRowStartsWhereTheRowAboveEnds() {
    for week in [-10_000, -1, 0, 2_676, 2_677, 2_678, 9_999] {
        #expect(abs(rows.top(of: week + 1) - rows.top(of: week) - rows.height) < 1e-6)
        #expect(rows.week(at: rows.top(of: week)) == week)
        #expect(rows.week(at: rows.top(of: week + 1) - 0.01) == week)
    }
}

@Test func theFarthestRowSitsAtItsExactPlace() {
    let far = MonthRows(height: 210.123)
    #expect(far.week(at: far.top(of: 10_000) + far.height / 2) == 10_000)
    #expect(far.total == far.top(of: 10_000) + far.height)
}

@Test func theVisibleRowsCoverThePartlyShownRowsAtBothEdges() {
    let offset = rows.top(of: 2_676) + 30
    #expect(rows.visible(offset: offset, viewport: 7 * rows.height) == 2_676...2_683)
    #expect(rows.drawn(offset: offset, viewport: 7 * rows.height) == 2_675...2_684)
}

@Test func theRowsStopAtTheEndsOfTheRange() {
    #expect(rows.drawn(offset: 0, viewport: 500) == -10_000...(-9_995))
    #expect(rows.visible(offset: rows.total, viewport: 500) == 10_000...10_000)
}

@Test func aPinchKeepsThePointUnderTheFingerInPlace() {
    let offset = rows.top(of: 2_676) + 40
    let finger = 300.0
    let point = (offset + finger) / rows.height
    let zoomed = MonthRows.offset(keeping: finger, from: offset, zoom: 1, to: 1.75)
    #expect(abs((zoomed + finger) / (rows.height * 1.75) - point) < 1e-9)
    #expect(MonthRows.offset(keeping: finger, from: 0, zoom: 1.75, to: 1) == 0)
}
