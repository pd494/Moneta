import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "todos")

private let patchesPerRequest = 200
private let conversionsPerRequest = 20
private let longestOutage: TimeInterval = 3600

struct TodoChanges: Decodable {
    let seq: Int
    let records: [TodoRecord]
    let more: Bool
}

extension Todos {
    public struct Synced: Sendable {
        public var changed = false
        public var refused: [any Error] = []
    }

    public var saved: Bool {
        get async throws { try await cache?.seq() != nil }
    }

    public var hasUnsent: Bool {
        get async throws { try await cache?.unsent().isEmpty == false }
    }

    public static func isMissingKey(_ error: any Error) -> Bool { (error as? HTTPError)?.reason == TodoLock.missingKey.reason }

    public var recoveryCode: String? {
        get async throws { try await lock.key()?.code }
    }

    public func unlock(with code: String) async throws { try await lock.unlock(with: code) }

    public func startOver() async throws {
        try await lock.startOver()
        try await cache?.startOver()
    }

    public func sync() async throws -> Synced {
        guard let cache else { return Synced() }
        _ = try await lock.key()
        var synced = Synced()
        while let (id, write) = try await cache.unsent().first(where: { !$0.write.patches.isEmpty }) {
            do {
                try await sendPatches(of: write, id, in: cache)
            } catch let error as HTTPError where [400, 413, 422].contains(error.status) {
                try await cache.dropRefused(id, write)
                synced.refused.append(error)
            }
        }
        synced.changed = try await pull(into: cache) || !synced.refused.isEmpty
        if await lock.hasReadable {
            do {
                try await lockOlder()
            } catch {
                log.error("Locking older to-dos failed: \(error.localizedDescription)")
                if let status = (error as? HTTPError)?.status, 400..<500 ~= status { await lock.madeUnreadable() }
            }
        }
        for (id, write) in try await cache.unsent() where write.patches.isEmpty {
            do {
                synced.refused += try await performEffects(of: write, id, in: cache)
            } catch {
                log.info("Keeping a time block or issue update for later: \(error.localizedDescription)")
                break
            }
        }
        return synced
    }

    public func clear() throws {
        try cache?.clear()
    }

    private func sendPatches(of write: TodoWrite, _ id: Int, in cache: TodoCache) async throws {
        var write = write
        while !write.patches.isEmpty {
            let batch = Array(write.patches.prefix(patchesPerRequest))
            try await send(batch)
            write.patches.removeFirst(batch.count)
            try await cache.update(id, to: write, saved: batch)
        }
    }

    private func performEffects(of write: TodoWrite, _ id: Int, in cache: TodoCache) async throws -> [any Error] {
        var write = write
        var refused: [any Error] = []
        while let effect = write.effects.first {
            do {
                try await perform(effect)
            } catch where Events.gone(error) {
            } catch where isOffline(error) || isSignedOut(error) || error is CancellationError {
                throw error
            } catch {
                if let status = (error as? HTTPError)?.status, status >= 500 || [401, 408, 429].contains(status) {
                    let since = write.failingSince ?? .now
                    write.failingSince = since
                    try await cache.update(id, to: write)
                    if Date.now.timeIntervalSince(since) < longestOutage { throw error }
                }
                refused.append(error)
            }
            write.failingSince = nil
            write.effects.removeFirst()
            try await cache.update(id, to: write)
        }
        return refused
    }

    private func pull(into cache: TodoCache) async throws -> Bool {
        var since = try await cache.seq() ?? 0
        var changed = false
        while true {
            let page = try await changes(since: since)
            if page.seq < since {
                since = 0
                continue
            }
            if try await cache.save(page.records, seq: page.seq, replacing: since == 0) || since == 0 { changed = true }
            since = page.seq
            if !page.more { return changed }
        }
    }

    private func lockOlder() async throws {
        guard let key = try await lock.key() else { return }
        var since = 0
        var more = true
        while more {
            let page = try await stored(since: since, key: key)
            try await post(page.records.compactMap { try TodoLock.conversion(of: $0, with: key) }, key: key, perRequest: conversionsPerRequest)
            since = page.seq
            more = page.more
        }
        await lock.madeUnreadable()
    }

    func changes(since: Int) async throws -> TodoChanges {
        let key = try await lock.key()
        let page = try await stored(since: since, key: key)
        guard let key else { return page }
        return TodoChanges(seq: page.seq, records: page.records.compactMap { TodoLock.unlocked($0, with: key) }, more: page.more)
    }

    func send(_ patches: [JSON]) async throws {
        let key = try await lock.key()
        try await post(try key.map { key in try patches.map { try TodoLock.locked($0, with: key) } } ?? patches, key: key, perRequest: patchesPerRequest)
    }

    private func stored(since: Int, key: TodoKey?) async throws -> TodoChanges {
        var query = ["since": String(since)]
        if let key { query["key"] = key.id }
        return try await forgettingRefusedKey { try await backend.request("GET", "v1/records", query: query, as: TodoChanges.self) }
    }

    private func post(_ patches: [JSON], key: TodoKey?, perRequest: Int) async throws {
        for start in stride(from: 0, to: patches.count, by: perRequest) {
            var body: [String: JSON] = ["patches": .array(Array(patches[start..<min(start + perRequest, patches.count)]))]
            if let key { body["key"] = .string(key.id) }
            _ = try await forgettingRefusedKey { try await backend.request("POST", "v1/records/patches", body: .object(body), as: JSON.self) }
        }
    }

    private func forgettingRefusedKey<Reply>(_ request: () async throws -> Reply) async throws -> Reply {
        do {
            return try await request()
        } catch let error as HTTPError where error.reason == TodoLock.refusal {
            await lock.forget()
            throw error
        }
    }

    func perform(_ effect: TodoWrite.Effect) async throws {
        switch effect {
        case .setIssue(let source, let open): try await setSource(source, open: open)
        case .markBlocks(let todo, let done): try await timeBlocking.markBlocks(todo, done: done)
        case .updateBlocks(let todo, let old): try await timeBlocking.updateBlocks(todo, from: old)
        case .unblock(let todos): try await timeBlocking.unblock(todos)
        }
    }

    private func setSource(_ source: IssueSource, open: Bool) async throws {
        guard let reference = Issue.Reference(argument: source.url) else { throw HTTPError(400, "cannot read the issue link \(source.url)") }
        do {
            _ = try await issues.issue(reference, open: open)
        } catch where Events.gone(error) {}
    }
}
