import Foundation

public struct GuestNews: Equatable, Sendable {
    public enum Detail: Sendable {
        case title, time, place, notes, videoLink, guests
    }

    public let guests: Int
    public let details: [Detail]
}

extension EventEdit {
    var guestDetails: [GuestNews.Detail] {
        var details: [GuestNews.Detail] = []
        if title != nil { details.append(.title) }
        if movesTime || repeats { details.append(.time) }
        if location != nil { details.append(.place) }
        if description != nil { details.append(.notes) }
        if meet != nil { details.append(.videoLink) }
        if !guests.isEmpty || !optionalGuests.isEmpty || !removeGuests.isEmpty { details.append(.guests) }
        return details
    }
}

extension Event {
    var organizedByMe: Bool { organizer == nil || organizer?.me == true }
}
