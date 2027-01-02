import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "todos")

private let patchesPerRequest = 200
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
        public var refusedBlocks = BlockChanges()
    }

    public var saved: Bool {
        get async throws { try await cache?.seq() != nil }
    }

    public var waitingBlocks: BlockChanges {
        get async throws { BlockChanges(waiting: try await cache?.unsent().flatMap(\.write.effects) ?? []) }
    }

    public var hasUnsent: Bool {
        get async throws { try await cache?.unsent().isEmpty == false }
    }

    public func sync() async throws -> Synced {
        guard let cache else { return Synced() }
        var synced = Synced()
        try await sendPatches(in: cache, refusing: &synced)
        synced.changed = try await pull(into: cache)
        do {
            if try await releaseIssues() {
                try await sendPatches(in: cache, refusing: &synced)
                synced.changed = true
            }
        } catch {
            log.info("Keeping the to-dos made from issues for now: \(error.localizedDescription)")
        }
        if !synced.refused.isEmpty { synced.changed = true }
        for (id, write) in try await cache.unsent() where write.patches.isEmpty {
            do {
                try await performEffects(of: write, id, in: cache, refusing: &synced)
            } catch {
                log.info("Keeping a time block for later: \(error.localizedDescription)")
                break
            }
        }
        return synced
    }

    public func clear() throws {
        try cache?.clear()
    }

    private func sendPatches(in cache: TodoCache, refusing synced: inout Synced) async throws {
        var full = false
        while let (id, write) = try await cache.unsent().first(where: { !$0.write.patches.isEmpty && (!full || $0.write.onlyDeletes) }) {
            do {
                try await sendPatches(of: write, id, in: cache)
            } catch let error as HTTPError where [400, 413, 422].contains(error.status) {
                try await cache.dropRefused(id, write)
                synced.refused.append(error)
                synced.refusedBlocks.add(BlockChanges(waiting: write.effects))
            } catch let error as HTTPError where error.status == 507 && !full {
                log.error("Keeping changes until there is space on the server: \(error.localizedDescription)")
                full = true
            }
        }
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

    private func performEffects(of write: TodoWrite, _ id: Int, in cache: TodoCache, refusing synced: inout Synced) async throws {
        var write = write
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
                synced.refused.append(error)
                synced.refusedBlocks.add(BlockChanges(waiting: [effect]))
            }
            write.failingSince = nil
            write.effects.removeFirst()
            try await cache.update(id, to: write)
        }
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

    func changes(since: Int) async throws -> TodoChanges {
        try await backend.request("GET", "v1/records", query: ["since": String(since)], as: TodoChanges.self)
    }

    func send(_ patches: [JSON]) async throws {
        for start in stride(from: 0, to: patches.count, by: patchesPerRequest) {
            let batch = Array(patches[start..<min(start + patchesPerRequest, patches.count)])
            _ = try await backend.request("POST", "v1/records/patches", body: ["patches": .array(batch)], as: JSON.self)
        }
    }

    func perform(_ effect: TodoWrite.Effect) async throws {
        switch effect {
        case .markBlocks(let todo, let done, let ids): try await timeBlocking.markBlocks(todo, done: done, only: ids)
        case .updateBlocks(let todo, let old): try await timeBlocking.updateBlocks(todo, from: old)
        case .unblock(let todos): try await timeBlocking.unblock(todos)
        }
    }
}
