import Foundation

public enum ConferenceKind: String, Sendable, Hashable, Codable, CaseIterable { case googleMeet, teams, addOn }

public enum Conference: Sendable, Hashable, Codable {
    case requested(ConferenceKind)
    case ready(ConferenceKind, join: URL, entryPoints: [EntryPoint], notes: String?)
    case failed(ConferenceKind)
    case link(URL)
}

public struct EntryPoint: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable { case video, phone, sip, more }

    public let kind: Kind
    public let uri: URL
    public let label: String?
    public let pin: String?

    public init(kind: Kind, uri: URL, label: String? = nil, pin: String? = nil) {
        self.kind = kind
        self.uri = uri
        self.label = label
        self.pin = pin
    }
}
