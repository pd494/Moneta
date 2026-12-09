import Foundation

extension FakeCalendarProvider {
    static let owner = EmailAddress("me@moneta.test")!

    func sharing(of calendar: CalendarID) async throws(ProviderError) -> [AclRule] {
        try state.withLock { state throws(ProviderError) in
            guard state.calendars.contains(where: { $0.id == calendar }) else { throw .notFound }
            return state.rules[calendar.remote] ?? []
        }
    }
}

extension FakeCalendarProvider.State {
    mutating func apply(_ op: CalendarOp) throws(ProviderError) {
        switch op {
        case .create(let draft):
            let id = CalendarID(account: FakeCalendarProvider.account, remote: "\(EventID.generate())@group.calendar.moneta.test")
            calendars.append(CalendarEntry(draft, id: id))
            rules[id.remote] = [AclRule(scope: .user(FakeCalendarProvider.owner), role: .owner)]
        case .update(let id, let patch):
            let index = try indexOfCalendar(id)
            calendars[index] = patch.applied(to: calendars[index])
        case .delete(let id), .unsubscribe(let id):
            calendars.removeAll { $0.id == id }
            events = events.filter { $0.value.event.calendar != id }
            rules[id.remote] = nil
        case .clear(let id):
            version += 1
            for (key, stored) in events where stored.event.calendar == id {
                events[key]?.isDeleted = true
                events[key]?.version = version
            }
        case .subscribe(let id):
            guard id.remote.contains("@") else { throw .rejected("No calendar has the id \(id.remote).") }
            if !calendars.contains(where: { $0.id == id }) {
                calendars.append(CalendarEntry(id: id, name: id.remote, timeZone: .current, access: .reader, isPrimary: false))
            }
        case .share(let id, let rule):
            _ = try indexOfCalendar(id)
            rules[id.remote] = (rules[id.remote] ?? []).filter { $0.scope != rule.scope } + [rule]
        case .unshare(let id, let scope):
            _ = try indexOfCalendar(id)
            rules[id.remote] = (rules[id.remote] ?? []).filter { $0.scope != scope }
        case .transferOwnership(let id, let email):
            let index = try indexOfCalendar(id)
            let previous = AclScope.user(FakeCalendarProvider.owner)
            rules[id.remote] = (rules[id.remote] ?? []).filter { $0.scope != previous && $0.scope != .user(email) }
                + [AclRule(scope: previous, role: .writer), AclRule(scope: .user(email), role: .owner)]
            calendars[index] = calendars[index].with(access: .writer)
        }
    }

    private func indexOfCalendar(_ id: CalendarID) throws(ProviderError) -> Int {
        guard let index = calendars.firstIndex(where: { $0.id == id }) else { throw .notFound }
        return index
    }
}
