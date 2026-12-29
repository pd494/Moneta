import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "zoom")

struct Zoom: Sendable {
    struct Meeting {
        let id: String
        let joinURL: String
    }

    private struct Created: Decodable {
        let id: Int
        let join_url: String
    }

    static let failed = "zoomFailed"
    static let property = "monetaZoom"
    private static let base = URL(string: "https://api.zoom.us/v2/")!
    private static let quiet = ["schedule_for_reminder": "false", "cancel_meeting_reminder": "false"]

    let backend: Backend

    func create(for event: Event) async throws -> Meeting {
        let created = try await request("POST", "users/me/meetings", body: Self.body(of: event), as: Created.self)
        return Meeting(id: String(created.id), joinURL: created.join_url)
    }

    func delete(_ id: String) async {
        do {
            _ = try await request("DELETE", "meetings/\(segment(id))", query: Self.quiet, as: JSON?.self)
        } catch {
            log.error("Deleting a Zoom meeting failed: \(error.localizedDescription)")
        }
    }

    func follow(_ write: EventWrite) async {
        let changes = Self.changes(of: write)
        for id in changes.deleted { await delete(id) }
        for (id, event) in changes.updated {
            do {
                _ = try await request("PATCH", "meetings/\(segment(id))", body: Self.body(of: event), as: JSON?.self)
            } catch {
                log.error("Changing a Zoom meeting failed: \(error.localizedDescription)")
            }
        }
    }

    static func changes(of write: EventWrite) -> (deleted: [String], updated: [String: Event]) {
        let before = meetings(in: write.change.removed), after = write.edit?.zoom == false ? [:] : meetings(in: write.change.added)
        return (before.keys.filter { after[$0] == nil }.sorted(), after.filter { id, event in before[id].map { body(of: $0) != body(of: event) } ?? false })
    }

    private static func meetings(in events: [Event]) -> [String: Event] {
        let own = events.filter { $0.recurringEventId == nil && $0.organizer?.me != false }
        return Dictionary(own.compactMap { event in event.zoomMeeting.map { ($0, event) } }) { first, _ in first }
    }

    static func body(of event: Event) -> JSON {
        let title = event.summary?.trimmingCharacters(in: .whitespaces) ?? ""
        var body: [String: JSON] = ["topic": .string(title.isEmpty ? "Meeting" : String(title.prefix(200))), "type": .number(3)]
        if event.recurrence == nil, !event.start.isDay {
            let start = event.start.instant(in: .gmt), end = event.end.instant(in: .gmt)
            body["type"] = .number(2)
            body["start_time"] = .string(start.formatted(.iso8601))
            body["duration"] = .number(max(1, (end.timeIntervalSince(start) / 60).rounded()))
            if let zone = event.start.zone { body["timezone"] = .string(zone.identifier) }
        }
        return .object(body)
    }

    private func request<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil, as type: T.Type) async throws -> T {
        try await backend.authorized(.zoom, account: nil) { token in
            try await send(method, URL(string: path, relativeTo: Self.base)!, query: query, bearer: token, provider: "Zoom", body: body, as: type)
        }
    }
}
