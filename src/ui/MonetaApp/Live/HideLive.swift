import AppIntents

struct HideLive: LiveActivityIntent {
    static let title: LocalizedStringResource = "Close the Dynamic Island"
    static let isDiscoverable = false
    @MainActor static var hide: (@MainActor () async -> Void)?

    @MainActor func perform() async throws -> some IntentResult {
        await Self.hide?()
        return .result()
    }
}
