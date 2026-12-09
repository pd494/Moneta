import Foundation

enum FakeGoogleRules {
    static let me = Person(email: EmailAddress("me@example.com")!, name: "Me")

    static func accept(
        _ event: Event, existing: Event?, guestsChanged: Bool, in calendars: [CalendarEntry]
    ) throws(ProviderError) -> Event {
        try validate(event, in: calendars)
        var accepted = event
        if guestsChanged { accepted.attendees = reconciled(event.attendees, with: existing?.attendees ?? []) }
        accepted.organizer = existing?.organizer ?? (accepted.attendees.isEmpty ? nil : me)
        accepted.conference = try resolved(event.conference, for: event.id)
        return accepted
    }

    private static func validate(_ event: Event, in calendars: [CalendarEntry]) throws(ProviderError) {
        guard let calendar = calendars.first(where: { $0.id == event.calendar }) else { throw .notFound }
        let kind = event.kind
        if ![.standard, .fromGmail].contains(kind.name), !calendar.isPrimary {
            throw .rejected("Only the primary calendar can hold \(kind.name) events.")
        }
        guard kind.accepts(event.time) else { throw .rejected("A \(kind.name) event cannot use this time.") }
        guard event.attendees.count <= Planner.maximumGuests else { throw .rejected("An event holds at most 200 guests.") }
        if let forced = kind.forcedAvailability, event.availability != forced {
            throw .rejected("A \(kind.name) event must be \(forced).")
        }
        if let forced = kind.forcedVisibility, event.visibility != forced {
            throw .rejected("A \(kind.name) event must be \(forced).")
        }
    }

    private static func reconciled(_ requested: [Attendee], with existing: [Attendee]) -> [Attendee] {
        guard !requested.isEmpty else { return [] }
        var guests = requested.map { guest in
            guard let known = existing.first(where: { $0.email == guest.email }) else {
                return Attendee(
                    email: guest.email, name: guest.name, isOptional: guest.isOptional,
                    additionalGuests: guest.additionalGuests, isResource: guest.isResource
                )
            }
            return Attendee(
                email: known.email, name: guest.name ?? known.name, response: known.response, isOptional: guest.isOptional,
                additionalGuests: guest.additionalGuests, isResource: known.isResource, isOrganizer: known.isOrganizer,
                isSelf: known.isSelf
            )
        }
        if !guests.contains(where: \.isSelf) {
            let organizer = Attendee(email: me.email, name: me.name, response: Response(.accepted), isOrganizer: true, isSelf: true)
            guests.insert(organizer, at: 0)
        }
        return guests
    }

    private static func resolved(_ conference: Conference?, for id: EventID) throws(ProviderError) -> Conference? {
        guard case .requested(let kind) = conference else { return conference }
        guard kind == .googleMeet else { throw .rejected("Google creates only Meet conferences.") }
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        let code = id.rawValue.suffix(10).map { letters[Int($0.asciiValue ?? 0) % letters.count] }
        let room = "\(String(code[0..<3]))-\(String(code[3..<7]))-\(String(code[7..<10]))"
        return .ready(
            .googleMeet,
            join: URL(string: "https://meet.google.com/\(room)")!,
            entryPoints: [
                EntryPoint(kind: .video, uri: URL(string: "https://meet.google.com/\(room)")!),
                EntryPoint(kind: .phone, uri: URL(string: "tel:+1-555-010-0100")!, label: "US +1 555-010-0100", pin: "123456789"),
            ],
            notes: nil
        )
    }
}
