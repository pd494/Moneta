import Foundation
import GRDB

extension StoreReader {
    func blocks(zone: TimeZone) throws -> [TodoID: [Occurrence]] {
        let outbox = try outbox()
        let touched = outbox.compactMap { $0.op.address?.event.rawValue }
        let rows = try RemoteEventRow
            .filter(Column("cancelled") == false && (Column("todo_id") != nil || touched.contains(Column("id"))))
            .fetchAll(db)
        let projection = Projection(remote: rows.compactMap(\.record), outbox: outbox)
        let calendars = try Dictionary(calendars().map { ($0.id, $0) }) { $1 }
        var blocks: [TodoID: [Occurrence]] = [:]
        for item in projection.events.values where item.event.role == .single {
            guard let link = item.event.todo, let calendar = calendars[item.event.calendar] else { continue }
            let block = Occurrence(id: .event(item.event.id), event: item.event, time: item.event.time, calendar: calendar, sync: item.sync)
            blocks[link.todo, default: []].append(block)
        }
        return blocks.mapValues { $0.sorted { $0.sortKey(in: zone) < $1.sortKey(in: zone) } }
    }

    func todoItems(_ filter: TodoFilter, now: Date, zone: TimeZone) throws -> [TodoItem] {
        let blocks = try blocks(zone: zone)
        return try records().todos(filter, now: now, zone: zone).map { item in
            item.withNextBlock(blocks[item.id]?.first { $0.time.interval(in: zone).end > now })
        }
    }
}

private extension Occurrence {
    func sortKey(in zone: TimeZone) -> (Date, String) { (time.interval(in: zone).start, event.id.rawValue) }
}

extension TodoDue {
    func instant(in zone: TimeZone) -> Date {
        switch self {
        case .day(let day): day.start(in: zone)
        case .at(let instant): instant
        }
    }
}
