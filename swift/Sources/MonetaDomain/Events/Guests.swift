public struct Person: Sendable, Hashable, Codable {
    public let email: EmailAddress
    public let name: String?

    public init(email: EmailAddress, name: String? = nil) {
        self.email = email
        self.name = name
    }
}

public struct Attendee: Sendable, Hashable, Codable {
    public let email: EmailAddress
    public var name: String?
    public var response: Response
    public var isOptional: Bool
    public var additionalGuests: Int
    public let isResource: Bool
    public let isOrganizer: Bool
    public let isSelf: Bool

    public init(
        email: EmailAddress,
        name: String? = nil,
        response: Response = Response(.needsAction),
        isOptional: Bool = false,
        additionalGuests: Int = 0,
        isResource: Bool = false,
        isOrganizer: Bool = false,
        isSelf: Bool = false
    ) {
        self.email = email
        self.name = name
        self.response = response
        self.isOptional = isOptional
        self.additionalGuests = additionalGuests
        self.isResource = isResource
        self.isOrganizer = isOrganizer
        self.isSelf = isSelf
    }
}

public struct Response: Sendable, Hashable, Codable {
    public enum Answer: String, Sendable, Hashable, Codable, CaseIterable { case needsAction, accepted, tentative, declined }

    public var answer: Answer
    public var note: String?

    public init(_ answer: Answer, note: String? = nil) {
        self.answer = answer
        self.note = note
    }
}

public struct GuestPermissions: Sendable, Hashable, Codable {
    public var canModify = false
    public var canInviteOthers = true
    public var canSeeGuestList = true

    public init() {}
}

public enum GuestNotice: String, Sendable, Hashable, Codable, CaseIterable { case all, externalOnly, none }
