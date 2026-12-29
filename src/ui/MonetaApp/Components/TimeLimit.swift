@MainActor func work(atMost limit: Duration, on job: @escaping @MainActor () async -> Void) async {
    let (working, end) = AsyncStream.makeStream(of: Void.self)
    Task {
        await job()
        end.finish()
    }
    Task {
        try? await Task.sleep(for: limit)
        end.finish()
    }
    for await _ in working {}
}
