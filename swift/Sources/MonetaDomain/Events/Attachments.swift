import Foundation

public struct AttachmentList: Sendable, Hashable, Codable {
    public static let maximumCount = 25

    public let items: [Attachment]

    public init() { items = [] }

    public init(_ items: [Attachment]) throws(DomainError) {
        guard items.count <= Self.maximumCount else { throw .tooManyAttachments(items.count) }
        self.items = items
    }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode([Attachment].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(items)
    }
}

public struct Attachment: Sendable, Hashable, Codable {
    public let url: URL
    public var title: String?
    public var mimeType: String?

    public init(url: URL, title: String? = nil, mimeType: String? = nil) {
        self.url = url
        self.title = title
        self.mimeType = mimeType
    }
}
