extension Event {
    var selfAttendee: Attendee? { attendees.first(where: \.isSelf) }

    func responding(_ response: Response) -> Event {
        var copy = self
        if let index = copy.attendees.firstIndex(where: \.isSelf) { copy.attendees[index].response = response }
        return copy
    }
}
