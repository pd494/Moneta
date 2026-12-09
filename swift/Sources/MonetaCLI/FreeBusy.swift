import ArgumentParser
import Foundation
import MonetaCore

struct FreeBusy: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "freebusy", abstract: "Show when people or calendars are busy.")

    @OptionGroup var global: GlobalOptions
    @Argument(help: "Email addresses, or calendar names or ids.") var who: [String]
    @OptionGroup var window: WindowOptions

    func run() async throws {
        let range = try window.interval()
        let moneta = try await global.open()
        let calendars = await moneta.currentCalendars()
        let query = try FreeBusyQuery(subjects: who.map { try subject($0, among: calendars) }, window: range)
        global.output.freeBusy(try await moneta.freeBusy(query))
    }

    private func subject(_ reference: String, among calendars: [CalendarEntry]) throws -> FreeBusySubject {
        if let calendar = try? calendars.resolving(reference) { return .calendar(calendar.id) }
        guard let email = EmailAddress(reference) else { throw ValidationError("\(reference) is not an email address or a calendar.") }
        return .person(email)
    }
}

extension Output {
    func freeBusy(_ entries: [FreeBusyEntry]) {
        if json { return emit(entries.map(FreeBusyJSON.init)) }
        for entry in entries {
            switch entry.outcome {
            case .busy(let intervals):
                print("\(entry.subject.remote)  \(intervals.isEmpty ? "free" : "busy \(intervals.count)")")
                for interval in intervals { print("  \(span(interval))") }
            case .unavailable(let failure):
                print("\(entry.subject.remote)  unavailable: \(failure.reason)")
            }
        }
    }

    private func span(_ interval: DateInterval) -> String {
        let sameDay = Calendar.current.isDate(interval.start, inSameDayAs: interval.end)
        return format(interval.start, "EEE MMM d HH:mm") + "–" + format(interval.end, sameDay ? "HH:mm" : "EEE MMM d HH:mm")
    }
}

private extension FreeBusyFailure {
    var reason: String {
        switch self {
        case .notFound: "calendar not found or not shared"
        case .groupTooBig: "group too big"
        case .tooManyCalendarsRequested: "too many calendars requested"
        case .other(let reason): reason
        }
    }
}

private struct FreeBusyJSON: Encodable {
    struct Interval: Encodable {
        let start: String
        let end: String
    }

    let subject: String
    let busy: [Interval]?
    let error: String?

    init(_ entry: FreeBusyEntry) {
        subject = entry.subject.remote
        switch entry.outcome {
        case .busy(let intervals):
            busy = intervals.map { Interval(start: $0.start.ISO8601Format(), end: $0.end.ISO8601Format()) }
            error = nil
        case .unavailable(let failure):
            busy = nil
            error = failure.reason
        }
    }
}
