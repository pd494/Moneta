import Foundation

public struct PhoneReminder: Codable, Sendable {
    public var item: String
    public var list: String
    public var title: String
    public var notes: String?
    public var due: Due?
    public var `repeat`: Repeat?
    public var priority: Priority?
    public var completedAt: Date?

    public init(item: String, list: String, title: String, notes: String? = nil, due: Due? = nil, repeat: Repeat? = nil, priority: Priority? = nil, completedAt: Date? = nil) {
        self.item = item
        self.list = list
        self.title = title.allSatisfy(\.isWhitespace) ? "Untitled" : title
        self.notes = notes?.isEmpty == false ? notes : nil
        self.due = if case .day(let day) = due { .day(DateComponents(year: day.year, month: day.month, day: day.day)) } else { due }
        self.repeat = `repeat`
        self.priority = priority
        self.completedAt = completedAt
    }

    init(_ todo: Todo, like reminder: PhoneReminder? = nil) {
        self.init(item: reminder?.item ?? "", list: reminder?.list ?? "", title: todo.title, notes: todo.notes, due: todo.due, repeat: todo.repeat, priority: todo.priority, completedAt: todo.completedAt)
    }

    func matches(_ other: PhoneReminder) -> Bool {
        title == other.title && notes == other.notes && due == other.due && `repeat` == other.repeat && priority == other.priority
            && (completedAt == nil) == (other.completedAt == nil)
    }
}

public struct PhoneReminderChange: Sendable {
    public let todo: String
    public let old: PhoneReminder?
    public let new: PhoneReminder?
}

extension Todos {
    public func follow(_ found: [PhoneReminder], in lists: Set<String>) async throws -> (changed: Bool, sending: [PhoneReminderChange]) {
        guard let cache else { return (false, []) }
        var links = try await cache.bodies(TodoCache.link).mapValues { try Self.decoded($0, kind: TodoCache.link, id: "") as PhoneReminder }
        var waiting = Dictionary(found.map { ($0.item, $0) }) { first, _ in first }
        let all = try await records("todo", as: Todo.self)
        var patches: [JSON] = [], effects: [TodoWrite.Effect] = [], sending: [PhoneReminderChange] = []
        for (id, link) in links where waiting[link.item] == nil {
            guard let moved = waiting.values.first(where: { new in new.title == link.title && new.due == link.due && !links.values.contains { $0.item == new.item } }) else { continue }
            links[id]?.item = moved.item
            links[id]?.list = moved.list
            patches.append(set(TodoCache.link, id, try fields(links[id]!)))
        }
        for todo in all where todo.listId == Todo.reminders && todo.parentId == nil {
            guard let link = links.removeValue(forKey: todo.id) else {
                sending.append(PhoneReminderChange(todo: todo.id, old: nil, new: PhoneReminder(todo)))
                continue
            }
            guard let now = waiting.removeValue(forKey: link.item) else {
                guard lists.contains(link.list) else { continue }
                let family = [todo] + subtodos(of: todo.id, in: all)
                patches += family.map { remove(TodoCache.reminder, $0.id) } + [remove(TodoCache.link, todo.id)]
                if link.completedAt == nil { effects.append(.unblock(family)) }
                continue
            }
            let (new, changes) = try await changed(todo, in: all) { $0.take(now, over: link) }
            for change in changes {
                if case .object(let fields)? = change["set"] { patches.append(set(TodoCache.reminder, todo.id, fields)) }
            }
            effects += self.effects(of: new, from: todo)
            let wanted = PhoneReminder(new, like: now)
            if !wanted.matches(now) {
                sending.append(PhoneReminderChange(todo: todo.id, old: now, new: wanted))
            } else if !now.matches(link) || now.list != link.list {
                patches.append(set(TodoCache.link, todo.id, try fields(now)))
            }
        }
        for (id, link) in links {
            if let now = waiting.removeValue(forKey: link.item) {
                sending.append(PhoneReminderChange(todo: id, old: now, new: nil))
            } else {
                patches.append(remove(TodoCache.link, id))
            }
        }
        let fresh = waiting.values.sorted { ($0.due?.date(in: .current) ?? .distantFuture, $0.title) > ($1.due?.date(in: .current) ?? .distantFuture, $1.title) }
            .map { reminder in (todo: Todo(reminder), reminder: reminder) }
        if !fresh.isEmpty {
            var keys = try appendedKeys(fresh.map(\.todo.id), to: all.map { ($0.id, $0.orderKey) })
            for (todo, reminder) in fresh {
                var todo = todo
                todo.orderKey = keys.removeValue(forKey: todo.id)!
                patches += [set("todo", todo.id, try fields(todo)), set(TodoCache.link, todo.id, try fields(reminder))]
            }
            patches += keyPatches("todo", keys)
        }
        try await write(patches, then: effects)
        return (!patches.isEmpty, sending)
    }

    public func link(_ todo: String, to reminder: PhoneReminder?) async throws {
        try await write([try reminder.map { set(TodoCache.link, todo, try fields($0)) } ?? remove(TodoCache.link, todo)])
    }
}

private extension Todo {
    init(_ reminder: PhoneReminder) {
        self.init(title: reminder.title, listId: Todo.reminders)
        (notes, due, `repeat`, priority, completedAt) = (reminder.notes, reminder.due, reminder.repeat, reminder.priority, reminder.completedAt)
    }

    mutating func take(_ now: PhoneReminder, over link: PhoneReminder) {
        let mine = PhoneReminder(self)
        if now.title != link.title, mine.title == link.title { title = now.title }
        if now.notes != link.notes, mine.notes == link.notes { notes = now.notes }
        if now.due != link.due, mine.due == link.due { due = now.due }
        if now.repeat != link.repeat, mine.repeat == link.repeat { `repeat` = now.repeat }
        if now.priority != link.priority, mine.priority == link.priority { priority = now.priority }
        let done = link.completedAt != nil
        if (now.completedAt != nil) != done, (mine.completedAt != nil) == done { completedAt = now.completedAt }
    }
}
