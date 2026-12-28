import Foundation
import Testing

@testable import Moneta

@Test(arguments: [
    ("2027-01-19", ["3TU"], ["third Tuesday"]),
    ("2027-01-29", ["-1FR"], ["last Friday"]),
    ("2027-02-26", ["4FR", "-1FR"], ["fourth Friday", "last Friday"]),
    ("2027-01-22", ["4FR"], ["fourth Friday"]),
])
func aDateOffersItsWeekdaysOfTheMonth(date: String, rules: [String], names: [String]) {
    let choices = WeekdayOfMonth.choices(for: at("\(date) 21:00", losAngeles), in: losAngeles)
    #expect(choices.map(\.rule) == rules)
    #expect(choices.map(\.name) == names)
}

@Test func theWeekdayIsReadInTheZoneOfTheEvent() {
    #expect(WeekdayOfMonth.choices(for: at("2027-01-19 21:00", losAngeles), in: london).map(\.rule) == ["3WE"])
}

@Test func onlyOneNamedWeekdayIsAWeekdayOfTheMonth() {
    #expect(WeekdayOfMonth(rule: "5MO")?.name == "fifth Monday")
    for rule in ["MO", "-2MO", "0MO", "6MO", "1MO,3MO", "3XX", ""] { #expect(WeekdayOfMonth(rule: rule) == nil) }
}
