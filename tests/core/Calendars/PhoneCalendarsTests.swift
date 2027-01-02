import Foundation
import Testing

@testable import Moneta

private let home = PhoneCalendars.Calendar(id: "home", name: "Home", color: "#111111", source: "iCloud", mine: true)
private let work = PhoneCalendars.Calendar(id: "work", name: "Me@Example.com", color: "#222222", source: "Gmail", mine: true)
private let holidays = PhoneCalendars.Calendar(id: "days", name: "Holidays", color: "#333333", source: "Gmail", mine: false)

private func item(
    _ id: String, _ calendar: String = "home", from start: String = "2027-01-04 09:00", to end: String = "2027-01-04 10:00", allDay: Bool = false,
    guests: [PhoneCalendars.Guest] = [], organizer: PhoneCalendars.Guest? = nil, slot: PhoneCalendars.Slot? = nil
) -> PhoneCalendars.Item {
    PhoneCalendars.Item(
        id: id, uid: "uid-\(id)", calendar: calendar, title: id, start: at(start, newYork), end: at(end, newYork), allDay: allDay, zone: allDay ? nil : newYork,
        place: "Cafe", notes: "", free: false, alerts: [10], guests: guests, organizer: organizer, slot: slot)
}

@Test func calendarsOfThePhoneKeepTheirAccess() throws {
    var loaded = LoadedCalendars()
    let me = PhoneCalendars.Guest(email: "me@example.com", name: nil, answer: .accepted, me: true)
    PhoneCalendars([home, holidays], items: [item("run", guests: [me]), item("trip", from: "2027-01-05 00:00", to: "2027-01-06 23:59", allDay: true)], zone: newYork).add(to: &loaded)
    let calendar = try #require(loaded.calendars.first)
    #expect(loaded.calendars.map(\.writable) == [true, false])
    #expect(!calendar.owned && calendar.account == PhoneCalendars.account && calendar.selected == true)
    let run = try #require(loaded.events.first { $0.summary == "run" }), trip = try #require(loaded.events.first { $0.summary == "trip" })
    #expect(run.start.instant(in: newYork) == at("2027-01-04 09:00", newYork) && run.start.zone == newYork)
    #expect(run.location == "Cafe" && run.description == nil && run.color == "#111111" && run.myAnswer == .accepted)
    #expect(trip.start.isDay && trip.end.instant(in: newYork) == at("2027-01-07 00:00", newYork))
}

@Test func anAccountAlreadyConnectedIsNotShownTwice() {
    let phone = PhoneCalendars([home, work, holidays], items: [item("a"), item("b", "work"), item("c", "days")])
    var loaded = LoadedCalendars()
    phone.without(["me@example.com"]).add(to: &loaded)
    #expect(loaded.events.map(\.summary) == ["a"])
    #expect(phone.without([]).mine.count == 2)
}

private let monday = at("2027-01-04 09:00", newYork)
private let window = DateInterval(start: at("2026-12-28 00:00", newYork), end: at("2027-01-18 00:00", newYork))

private func gym(_ day: Int, changedTo hour: Int? = nil) -> PhoneCalendars.Item {
    let date = String(format: "2027-01-%02d", day), start = String(format: "%02d:00", hour ?? 9), end = String(format: "%02d:00", (hour ?? 9) + 1)
    return item("gym", from: "\(date) \(start)", to: "\(date) \(end)", slot: PhoneCalendars.Slot(series: "gym", date: at("\(date) 09:00", newYork), changed: hour != nil))
}

private func repeating(_ items: [PhoneCalendars.Item], rules: [String] = ["RRULE:FREQ=DAILY;COUNT=6"]) -> LoadedCalendars {
    var loaded = LoadedCalendars()
    PhoneCalendars([home, work], items: items, series: [PhoneCalendars.Series(first: item("gym"), rules: rules)], in: window, zone: newYork).add(to: &loaded)
    return loaded
}

private func starts(_ loaded: LoadedCalendars) -> [Date] {
    Occurrences(loaded.events, zone: newYork).occurrences(in: window).map(\.start)
}

private func occurrence(_ loaded: LoadedCalendars, _ date: Date) throws -> Event {
    let occurrences = Occurrences(loaded.events, zone: newYork)
    return try #require(occurrences.occurrences(in: window).first { $0.start == date }.map(occurrences.event))
}

@Test func aRepeatingPhoneEventKeepsItsDeletedAndMovedDays() throws {
    let items = [gym(4), gym(5), gym(7, changedTo: 12), gym(8), gym(9)], loaded = repeating(items)
    #expect(starts(loaded) == items.map(\.start))
    let moved = try occurrence(loaded, at("2027-01-07 12:00", newYork))
    #expect(moved.id == "gym_20270107T140000Z" && moved.recurringEventId == "gym")
    #expect(loaded.scopes(for: try occurrence(loaded, items[1].start), edit: nil, zone: newYork) == [.this, .following, .all])
}

@Test func aRuleThePhoneReadsDifferentlyFallsBackToItsDays() throws {
    let items = [gym(4), gym(6)], loaded = repeating(items, rules: ["RRULE:FREQ=WEEKLY"])
    #expect(starts(loaded) == items.map(\.start) && loaded.events.allSatisfy { $0.recurrence == nil })
}

private extension EventEdit {
    func moved(to start: Date) -> EventEdit {
        var edit = self
        edit.setTimes(start: start, end: start + 3600, allDay: false, from: (start - 3600, start, false), zone: newYork)
        return edit
    }
}

private func change(_ loaded: LoadedCalendars, _ event: Event, _ scope: Scope, _ edit: EventEdit) throws -> PhoneChange {
    let change = try loaded.editing(event, scope: scope, edit, zone: newYork)
    return try PhoneChange(EventWrite(.edit(event.id, calendar: "phone:home", scope: scope, edit), change: change), zone: newYork)
}

@Test func aMoveReachesThePhone() throws {
    let loaded = repeating((4...9).map { gym($0) }), wednesday = at("2027-01-06 09:00", newYork)
    let event = try occurrence(loaded, wednesday)
    var edit = EventEdit()
    edit.setTimes(start: wednesday + 3600, end: wednesday + 7200, allDay: false, from: (wednesday, wednesday + 3600, false), zone: newYork)
    edit.id = "tail"

    let this = try change(loaded, event, .this, edit)
    #expect(this.target == .occurrence("gym", wednesday) && this.onlyThis && this.rules == nil && this.title == nil)
    #expect(this.times == PhoneChange.Times(start: wednesday + 3600, end: wednesday + 7200, allDay: false, zone: newYork))

    let tuesday = gym(5, changedTo: 12), changed = repeating([gym(4), tuesday] + (7...9).map { gym($0) })
    let preview = try changed.editing(occurrence(changed, at("2027-01-07 09:00", newYork)), scope: .all, edit.moved(to: at("2027-01-07 10:00", newYork)), zone: newYork)
    var shown = changed
    shown.apply(preview)
    #expect(starts(shown) == [monday + 3600, tuesday.start] + [7, 8, 9].map { at("2027-01-0\($0) 10:00", newYork) })

    let all = try change(loaded, event, .all, edit)
    #expect(all.target == .item("gym") && !all.onlyThis && all.times?.start == monday + 3600 && all.rules == nil)

    let following = try change(loaded, event, .following, edit)
    #expect(following.target == .occurrence("gym", wednesday) && following.following == "tail" && following.times?.start == wednesday + 3600)
    #expect(following.rules == nil)
}

@Test func aNewPhoneEventLeavesOutWhatAppleCannotSave() throws {
    var edit = EventEdit()
    (edit.id, edit.title, edit.location, edit.start, edit.end, edit.allDay) = ("new", "Trip", "Rome", at("2027-01-05 00:00", newYork), at("2027-01-07 00:00", newYork), true)
    (edit.meet, edit.colorId, edit.visibility, edit.recurrence) = (true, "3", .private, ["RRULE:FREQ=YEARLY"])
    edit.invite(["a@example.com"])
    edit = edit.forPhone
    let added = try repeating([]).creating(edit, in: "phone:work", zone: newYork)
    #expect(added.added[0].attendees == nil && added.added[0].videoLink == nil && added.added[0].account == PhoneCalendars.account)
    let change = try PhoneChange(EventWrite(.create(edit, calendar: "phone:work"), change: added), zone: newYork)
    #expect(change.target == .new("new") && change.calendar == "work" && change.title == "Trip" && change.place == "Rome" && change.free == true)
    #expect(change.times == PhoneChange.Times(start: at("2027-01-05 00:00", newYork), end: at("2027-01-07 00:00", newYork), allDay: true, zone: nil))
    #expect(change.rules == ["RRULE:FREQ=YEARLY"])
}

@Test func deletingReachesTheChosenDays() throws {
    func target(_ id: String, _ scope: Scope) throws -> PhoneChange {
        try PhoneChange(EventWrite(.delete(id, calendar: "phone:home", scope: scope, notify: .none), change: .init(removed: [], added: [])), zone: newYork)
    }
    let this = try target("gym_20270105T140000Z", .this), all = try target("gym_20270105T140000Z", .all), following = try target("trip_20270105", .following)
    #expect(this.deletes && this.onlyThis && this.target == .occurrence("gym", at("2027-01-05 09:00", newYork)))
    #expect(all.target == .item("gym") && !all.onlyThis)
    #expect(following.target == .occurrence("trip", at("2027-01-05 00:00", newYork)) && !following.onlyThis)
}

@Test func onlyEventsIOrganizeCanBeChangedOnThePhone() throws {
    let me = PhoneCalendars.Guest(email: "me@example.com", name: nil, answer: .accepted, me: true)
    let friend = PhoneCalendars.Guest(email: "friend@example.com", name: nil, answer: .accepted, me: false)
    var loaded = LoadedCalendars()
    PhoneCalendars([home], items: [item("mine", guests: [me, friend], organizer: me), item("theirs", guests: [me, friend], organizer: friend)]).add(to: &loaded)
    let calendar = try #require(loaded.calendars.first), mine = try #require(loaded.events.first { $0.summary == "mine" })
    var edit = EventEdit()
    edit.availability = .free
    #expect(loaded.guestNews(of: mine, scope: .this, edit: edit, zone: newYork, now: .distantFuture) != nil)
    #expect(loaded.events.filter(calendar.canEdit).map(\.summary) == ["mine"])
}
