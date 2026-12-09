public enum AutoDecline: String, Sendable, Hashable, Codable, CaseIterable { case none, allConflicts, newConflicts }

public struct FocusTime: Sendable, Hashable, Codable {
    public var doNotDisturb: Bool
    public var autoDecline: AutoDecline
    public var declineMessage: String?

    public init(doNotDisturb: Bool, autoDecline: AutoDecline, declineMessage: String? = nil) {
        self.doNotDisturb = doNotDisturb
        self.autoDecline = autoDecline
        self.declineMessage = declineMessage
    }
}

public struct OutOfOffice: Sendable, Hashable, Codable {
    public var autoDecline: AutoDecline
    public var declineMessage: String?

    public init(autoDecline: AutoDecline, declineMessage: String? = nil) {
        self.autoDecline = autoDecline
        self.declineMessage = declineMessage
    }
}

public enum WorkingLocation: Sendable, Hashable, Codable {
    case home
    case office(label: String?, buildingID: String?, floorID: String?, floorSectionID: String?, deskID: String?)
    case custom(label: String?)
}

public struct Birthday: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable { case birthday, anniversary, custom, other, selfBirthday }

    public let kind: Kind
    public let contact: String?

    public init(kind: Kind, contact: String? = nil) {
        self.kind = kind
        self.contact = contact
    }
}
