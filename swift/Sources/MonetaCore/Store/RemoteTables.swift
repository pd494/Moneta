import Foundation
import GRDB

struct RemoteEventRow: StoredRecord {
    static let databaseTableName = "remote_event"

    let id: String
    let remoteId: String
    let account: AccountID
    let calendar: String
    let seriesId: String?
    let originalStart: OriginalStart?
    let startUtc: Double?
    let seriesEndUtc: Double?
    let todoId: TodoID?
    let cancelled: Bool
    let body: Event?

    init(_ event: Event, remoteID: String) {
        let span = event.time.anyZoneInterval
        let key: OccurrenceKey? = if case .instance(let key) = event.occurrenceID { key } else { nil }
        id = event.occurrenceID.stableID
        remoteId = remoteID
        account = event.calendar.account
        calendar = event.calendar.remote
        seriesId = key?.series.rawValue
        originalStart = key?.originalStart
        startUtc = span.start.timeIntervalSince1970
        seriesEndUtc = (event.seriesEnd ?? span.end).timeIntervalSince1970
        todoId = event.todo?.todo
        cancelled = false
        body = event
    }

    init(cancelled key: OccurrenceKey, in calendar: CalendarID) {
        id = OccurrenceID.instance(key).stableID
        remoteId = id
        account = calendar.account
        self.calendar = calendar.remote
        seriesId = key.series.rawValue
        originalStart = key.originalStart
        startUtc = nil
        seriesEndUtc = nil
        todoId = nil
        cancelled = true
        body = nil
    }

    var record: RemoteRecord? {
        if let body { return .event(body) }
        guard let series = seriesId.flatMap(EventID.init), let originalStart else { return nil }
        return .cancelled(OccurrenceKey(series: series, originalStart: originalStart))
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

    func calendar(_ id: CalendarID) throws -> CalendarEntry? {
        try CalendarRow.fetchOne(db, key: ["account": id.account.rawValue, "remote": id.remote])?.body
    }

    func remoteRecords(overlapping range: DateInterval, or ids: [EventID]) throws -> [RemoteRecord] {
        let overlaps = Column("start_utc") < range.end.timeIntervalSince1970
            && Column("series_end_utc") > range.start.timeIntervalSince1970
        let rows = try RemoteEventRow
            .filter(Column("cancelled") == false && (overlaps || ids.map(\.rawValue).contains(Column("id"))))
            .fetchAll(db)
        return try remoteRecords(of: rows.map { $0.seriesId ?? $0.id })
    }

    func remoteRecords(of ids: [String]) throws -> [RemoteRecord] {
        try RemoteEventRow
            .filter(ids.contains(Column("id")) || ids.contains(Column("series_id")))
            .fetchAll(db)
            .compactMap(\.record)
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
