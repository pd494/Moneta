import Foundation

struct GoogleCalendarProvider: CalendarProvider {
    let account: AccountID
    let api: GoogleAPI

    init(account: AccountID, base: URL, tokens: AccessTokenCache, session: URLSession) {
        self.account = account
        api = GoogleAPI(base: base, account: account, tokens: tokens, session: session)
    }

    func calendars() async throws(ProviderError) -> [CalendarEntry] {
        var calendars: [CalendarEntry] = []
        var token: String?
        repeat {
            let query = [URLQueryItem(name: "showHidden", value: "true")] + (token.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            let page = try await GoogleCalendarListPage(json: api.send("GET", ["users", "me", "calendarList"], query: query), account: account)
            calendars += page.calendars
            token = page.nextPageToken
        } while token != nil
        return calendars
    }

    func changes(in calendar: CalendarID, after cursor: SyncCursor?) async throws(ProviderError) -> EventChanges {
        let first = [
            URLQueryItem(name: "showDeleted", value: "true"), URLQueryItem(name: "singleEvents", value: "false"),
            URLQueryItem(name: "maxResults", value: "2500"),
        ] + (cursor.map { [URLQueryItem(name: "syncToken", value: $0.rawValue)] } ?? [])
        var query = first
        var changes: [EventChanges.Change] = []
        while true {
            let data: Data
            do { data = try await api.send("GET", events(of: calendar), query: query) } catch .gone { throw .cursorExpired }
            let page = try GoogleEventPage(json: data, in: calendar)
            changes += page.changes
            switch page.next {
            case .page(let token): query = first + [URLQueryItem(name: "pageToken", value: token)]
            case .cursor(let next): return EventChanges(changes: changes, cursor: next, isFullResync: cursor == nil)
            }
        }
    }

    func perform(_ op: ProviderOp) async throws(ProviderError) -> ProviderOutcome {
        switch op {
        case .insert(let event, let notify):
            if case .instance = event.occurrenceID { return try await restore(event, notify: notify) }
            do {
                return try await write("POST", events(of: event.calendar), .insert(event), notify: notify, in: event.calendar)
            } catch .alreadyExists {
                return try await restore(event, notify: notify)
            }
        case .patch(let address, let patch, let notify):
            return try await write("PATCH", path(of: address), .patch(patch), notify: notify, in: address.calendar)
        case .delete(let address, let notify):
            _ = try await api.send("DELETE", path(of: address), query: [notify.sendUpdates])
            return address.removal
        case .respond(let address, let response):
            let reply = try await GoogleEventReply(json: api.send("GET", path(of: address)), in: address.calendar)
            guard case .event(let event, _) = reply.outcome, event.selfAttendee != nil else {
                throw .rejected("You are not a guest of this event.")
            }
            let patch = EventPatch(fields: [.attendees], values: event.responding(response))
            return try await write("PATCH", path(of: address), .patch(patch), notify: nil, in: address.calendar)
        case .move(let address, let destination, let notify):
            let query = [URLQueryItem(name: "destination", value: destination.remote), notify.sendUpdates]
            return try await GoogleEventReply(json: api.send("POST", path(of: address) + ["move"], query: query), in: destination).outcome
        case .calendar(let calendarOp):
            return try await perform(calendarOp)
        }
    }

    func sharing(of calendar: CalendarID) async throws(ProviderError) -> [AclRule] {
        var rules: [AclRule] = []
        var token: String?
        repeat {
            let query = token.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? []
            let page = try await GoogleAclPage(json: api.send("GET", aclPath(of: calendar), query: query))
            rules += page.rules
            token = page.nextPageToken
        } while token != nil
        return rules
    }

    func freeBusy(_ query: FreeBusyQuery) async throws(ProviderError) -> [FreeBusyEntry] {
        try await GoogleFreeBusyReply(json: api.send("POST", ["freeBusy"], body: GoogleFreeBusyWrite.body(query)), for: query).entries
    }

    func settings() async throws(ProviderError) -> ProviderSettings {
        let settings = try await api.send("GET", ["users", "me", "settings"])
        let primary = try await api.send("GET", ["calendars", "primary"])
        return try GoogleSettingsReply(settingsJSON: settings, primaryCalendarJSON: primary).settings
    }

    func colors() async throws(ProviderError) -> ColorPalette {
        try await GoogleColorsReply(json: api.send("GET", ["colors"])).palette
    }

    func aclPath(of calendar: CalendarID) -> [String] {
        ["calendars", calendar.remote, "acl"]
    }

    private func restore(_ event: Event, notify: GuestNotice) async throws(ProviderError) -> ProviderOutcome {
        try await write("PATCH", path(of: event.address), .restore(event), notify: notify, in: event.calendar)
    }

    private func write(
        _ method: String, _ path: [String], _ write: GoogleEventWrite, notify: GuestNotice?, in calendar: CalendarID
    ) async throws(ProviderError) -> ProviderOutcome {
        let query = write.query + (notify.map { [$0.sendUpdates] } ?? [])
        return try await GoogleEventReply(json: api.send(method, path, query: query, body: write.body), in: calendar).outcome
    }

    private func events(of calendar: CalendarID) -> [String] {
        ["calendars", calendar.remote, "events"]
    }

    private func path(of address: EventAddress) -> [String] {
        events(of: address.calendar) + [GoogleEventIdentity.remoteID(address.target)]
    }
}

private extension GuestNotice {
    var sendUpdates: URLQueryItem { URLQueryItem(name: "sendUpdates", value: rawValue) }
}
