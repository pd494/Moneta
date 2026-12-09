import Foundation

public struct IssueLink: Sendable, Hashable {
    public enum Provider: String, Sendable, Hashable { case github, linear }
    public enum State: String, Sendable, Hashable { case open, closed }

    public let provider: Provider
    public let ref: String
    public let url: URL
    public let title: String
    public let state: State
    public let closeOnDone: Bool

    public init(provider: Provider, ref: String, url: URL, title: String, state: State, closeOnDone: Bool) {
        self.provider = provider
        self.ref = ref
        self.url = url
        self.title = title
        self.state = state
        self.closeOnDone = closeOnDone
    }
}
