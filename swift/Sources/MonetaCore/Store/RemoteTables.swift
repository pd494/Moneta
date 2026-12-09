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

    init(cancelled key: OccurrenceKey, in calendar: CalendarID) {
        let start = switch key.originalStart {
        case .day(let day): day.description
        case .instant(let instant): instant.ISO8601Format()
        }
        id = "\(key.series)@\(start)"
        remoteId = id
        account = calendar.account
        self.calendar = calendar.remote
        seriesId = key.series.rawValue
        startUtc = nil
        seriesEndUtc = nil
        todoId = nil
        cancelled = true
        body = nil
    }
}

struct CursorRow: StoredRecord {
    static let databaseTableName = "sync_cursor"

    let account: AccountID
    let calendar: String
    let token: String
    let pulledAt: Date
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

    func cursor(of calendar: CalendarID) throws -> SyncCursor? {
        try CursorRow.fetchOne(db, key: ["account": calendar.account.rawValue, "calendar": calendar.remote])
            .map { SyncCursor(rawValue: $0.token) }
    }

    func lastPulls() throws -> [CalendarID: Date] {
        try Dictionary(CursorRow.fetchAll(db).map { (CalendarID(account: $0.account, remote: $0.calendar), $0.pulledAt) }) { $1 }
    }
}

extension SyncTransaction {
    func replaceCalendars(_ calendars: [CalendarEntry], of account: AccountID) throws {
        try CalendarRow.filter(Column("account") == account.rawValue).deleteAll(db)
        for calendar in calendars {
            try CalendarRow(calendar).insert(db)
        }
        let kept = calendars.map(\.id.remote)
        try RemoteEventRow
            .filter(Column("account") == account.rawValue && !kept.contains(Column("calendar")))
            .deleteAll(db)
        try CursorRow
            .filter(Column("account") == account.rawValue && !kept.contains(Column("calendar")))
            .deleteAll(db)
    }

    func discardEvents(of calendar: CalendarID) throws {
        let inCalendar = Column("account") == calendar.account.rawValue && Column("calendar") == calendar.remote
        try RemoteEventRow.filter(inCalendar).deleteAll(db)
        try CursorRow.filter(inCalendar).deleteAll(db)
    }

    func apply(_ changes: EventChanges, to calendar: CalendarID, pulledAt: Date) throws {
        if changes.isFullResync {
            try RemoteEventRow
                .filter(Column("account") == calendar.account.rawValue && Column("calendar") == calendar.remote)
                .deleteAll(db)
        }
        for change in changes.changes {
            switch change {
            case .upsert(let event, let remoteID):
                try RemoteEventRow(event, remoteID: remoteID).upsert(db)
            case .removal(let id):
                try RemoteEventRow
                    .filter(
                        Column("account") == calendar.account.rawValue && Column("calendar") == calendar.remote
                            && (Column("id") == id.rawValue || Column("series_id") == id.rawValue)
                    )
                    .deleteAll(db)
            case .cancelledOccurrence(let key):
                try RemoteEventRow(cancelled: key, in: calendar).upsert(db)
            }
        }
        try CursorRow(account: calendar.account, calendar: calendar.remote, token: changes.cursor.rawValue, pulledAt: pulledAt)
            .upsert(db)
    }
}
