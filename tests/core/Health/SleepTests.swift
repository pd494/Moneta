import Foundation
import Testing

@testable import Moneta

private func sample(_ stage: SleepSample.Stage, _ start: String, _ end: String, app: String = "watch") throws -> SleepSample {
    try SleepSample(stage, start: at(start, newYork), end: at(end, newYork), app: app, source: app)
}

@Test func aNightWithShortBreaksIsOneSleep() throws {
    let nights = try Sleep.sessions(from: [
        sample(.inBed, "2041-03-04 22:30", "2041-03-05 07:30"),
        sample(.awake, "2041-03-04 22:40", "2041-03-04 23:00"),
        sample(.core, "2041-03-04 23:00", "2041-03-05 02:00"),
        sample(.awake, "2041-03-05 02:00", "2041-03-05 02:10"),
        sample(.deep, "2041-03-05 02:10", "2041-03-05 04:00"),
        sample(.rem, "2041-03-05 04:40", "2041-03-05 07:00"),
        sample(.awake, "2041-03-05 07:00", "2041-03-05 07:20"),
    ])
    #expect(nights.count == 1)
    let night = try #require(nights.first)
    #expect(try night.start == at("2041-03-04 23:00", newYork))
    #expect(try night.end == at("2041-03-05 07:00", newYork))
    #expect(night.asleep == 7 * 3600 + 10 * 60)
    #expect(night.time(in: .awake) == 600)
    #expect(night.hasStages)
    #expect(night.inBed == TimeInterval(9 * 3600))
}

@Test func theSourceWithStagesWinsOverAnotherOfTheSameNight() throws {
    let nights = try Sleep.sessions(from: [
        sample(.asleep, "2041-03-04 22:00", "2041-03-05 08:00", app: "phone"),
        sample(.core, "2041-03-04 23:00", "2041-03-05 07:00"),
        sample(.inBed, "2041-03-04 21:30", "2041-03-05 08:30", app: "clock"),
    ])
    #expect(nights.map(\.source) == ["watch"])
    #expect(nights.map(\.inBed) == [11 * 3600])
}

@Test func aShortSleepWithStagesDoesNotReplaceAWholeNight() throws {
    let nights = try Sleep.sessions(from: [
        sample(.asleep, "2041-03-04 23:00", "2041-03-05 07:00", app: "ring"),
        sample(.core, "2041-03-05 06:40", "2041-03-05 07:00"),
    ])
    #expect(nights.map(\.source) == ["ring"])
}

@Test func samplesWithoutLengthAreIgnored() throws {
    let nights = try Sleep.sessions(from: [
        sample(.asleep, "2041-03-04 23:00", "2041-03-04 23:00"),
        sample(.asleep, "2041-03-04 23:15", "2041-03-04 23:15"),
    ])
    #expect(nights.isEmpty)
}

@Test func timeInBedShowsOnlyWithoutMeasuredSleep() throws {
    let nights = try Sleep.sessions(from: [sample(.inBed, "2041-03-04 22:00", "2041-03-05 06:00")])
    #expect(nights.map(\.onlyInBed) == [true])
    #expect(try nights.first?.end == at("2041-03-05 06:00", newYork))
}

@Test func overlappingSamplesCountOnce() throws {
    let nights = try Sleep.sessions(from: [
        sample(.asleep, "2041-03-04 23:00", "2041-03-05 03:00"),
        sample(.asleep, "2041-03-05 01:00", "2041-03-05 05:00"),
    ])
    #expect(nights.map(\.asleep) == [6 * 3600])
}

@Test func aShortAfternoonSleepIsANap() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = newYork
    let sleeps = try Sleep.sessions(from: [
        sample(.core, "2041-03-04 14:00", "2041-03-04 14:40"),
        sample(.core, "2041-03-04 23:00", "2041-03-05 01:00"),
        sample(.core, "2041-03-05 10:00", "2041-03-05 10:05"),
    ])
    #expect(sleeps.map { $0.isNap(in: calendar) } == [true, false])
}

@Test func timeInBedLeavesOutGapsAndBelongsToOneSleep() throws {
    let sleeps = try Sleep.sessions(from: [
        sample(.inBed, "2041-03-04 22:00", "2041-03-04 23:00"),
        sample(.inBed, "2041-03-04 23:30", "2041-03-05 11:00"),
        sample(.core, "2041-03-04 23:45", "2041-03-05 07:00"),
        sample(.core, "2041-03-05 09:30", "2041-03-05 10:30"),
    ])
    #expect(sleeps.map(\.inBed) == [11.5 * 3600, nil])
}
