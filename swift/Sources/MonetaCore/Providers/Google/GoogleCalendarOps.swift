import Foundation

extension GoogleCalendarProvider {
    func perform(_ op: CalendarOp) async throws(ProviderError) -> ProviderOutcome {
        switch op {
        case .create(let draft):
            _ = try await api.send("POST", ["calendars"], body: GoogleCalendarWrite.create(draft))
        case .update(let id, let patch):
            if let body = GoogleCalendarWrite.shared(patch) {
                _ = try await api.send("PATCH", ["calendars", id.remote], body: body)
            }
            if let body = GoogleCalendarWrite.personal(patch) {
                _ = try await api.send("PATCH", listEntry(id), query: GoogleCalendarWrite.personalQuery, body: body)
            }
        case .delete(let id):
            try await remove(["calendars", id.remote])
        case .clear:
            _ = try await api.send("POST", ["calendars", "primary", "clear"])
        case .subscribe(let id):
            do {
                _ = try await api.send("POST", ["users", "me", "calendarList"], body: GoogleCalendarWrite.subscribe(id))
            } catch .alreadyExists {}
        case .unsubscribe(let id):
            try await remove(listEntry(id))
        case .share(let id, let rule):
            try await grant(rule, on: id)
        case .unshare(let id, let scope):
            try await remove(aclPath(of: id) + [GoogleAclWrite.ruleID(scope)])
        case .transferOwnership(let id, let email):
            try await grant(AclRule(scope: .user(email), role: .owner), on: id)
        }
        return .calendars(try await calendars(), account: account)
    }

    private func grant(_ rule: AclRule, on calendar: CalendarID) async throws(ProviderError) {
        let notify = [Self.sendNotifications]
        do {
            _ = try await api.send("POST", aclPath(of: calendar), query: notify, body: GoogleAclWrite.insert(rule))
        } catch .alreadyExists {
            _ = try await api.send(
                "PATCH", aclPath(of: calendar) + [GoogleAclWrite.ruleID(rule.scope)], query: notify, body: GoogleAclWrite.role(rule.role)
            )
        }
    }

    private func remove(_ path: [String]) async throws(ProviderError) {
        do {
            _ = try await api.send("DELETE", path)
        } catch .notFound {
        } catch .gone {
        }
    }

    private func listEntry(_ id: CalendarID) -> [String] {
        ["users", "me", "calendarList", id.remote]
    }

    private static let sendNotifications = URLQueryItem(name: "sendNotifications", value: "true")
}
