import Foundation
import GRDB

struct RemoteEventRow: StoredRecord {
    static let databaseTableName = "remote_event"

    let id: String
    let remoteId: String
    let account: AccountID
    let calendar: String
    let seriesId: String?
    let startUtc: Double?
    let seriesEndUtc: Double?
    let todoId: TodoID?
    let cancelled: Bool
    let body: Event?

    init(_ event: Event, remoteID: String) {
        let span = event.time.anyZoneInterval
        id = event.id.rawValue
        remoteId = remoteID
        account = event.calendar.account
        calendar = event.calendar.remote
        seriesId = if case .exception(let series, _) = event.role { series.rawValue } else { nil }
        startUtc = span.start.timeIntervalSince1970
        seriesEndUtc = span.end.timeIntervalSince1970
        todoId = event.todo?.todo
        cancelled = false
        body = event
    }
}

struct CalendarRow: StoredRecord {
    static let databaseTableName = "remote_calendar"

    let account: AccountID
    let remote: String
    let body: CalendarEntry

    init(_ calendar: CalendarEntry) {
        account = calendar.id.account
        remote = calendar.id.remote
        body = calendar
    }
}

extension StoreReader {
    func calendars() throws -> [CalendarEntry] {
        try CalendarRow.fetchAll(db).map(\.body)
    }

    func remoteEvents(overlapping range: DateInterval, or ids: [EventID]) throws -> [Event] {
        let overlaps = Column("start_utc") < range.end.timeIntervalSince1970
            && Column("series_end_utc") > range.start.timeIntervalSince1970
        return try RemoteEventRow
            .filter(Column("cancelled") == false && (overlaps || ids.map(\.rawValue).contains(Column("id"))))
            .fetchAll(db)
            .compactMap(\.body)
    }

    func remoteEvents(_ ids: [EventID]) throws -> [Event] {
        try RemoteEventRow.fetchAll(db, keys: ids.map(\.rawValue)).compactMap(\.body)
    }
}

extension SyncTransaction {
    func replaceCalendars(_ calendars: [CalendarEntry], of account: AccountID) throws {
        try CalendarRow.filter(Column("account") == account.rawValue).deleteAll(db)
        for calendar in calendars {
            try CalendarRow(calendar).insert(db)
        }
    }
}
