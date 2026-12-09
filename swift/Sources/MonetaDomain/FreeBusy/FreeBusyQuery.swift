import Foundation

public enum FreeBusySubject: Sendable, Hashable {
    case calendar(CalendarID)
    case person(EmailAddress)

    public var remote: String {
        switch self {
        case .calendar(let id): id.remote
        case .person(let email): email.rawValue
        }
    }
}

public struct FreeBusyQuery: Sendable, Hashable {
    public let subjects: [FreeBusySubject]
    public let window: DateInterval

    public init(subjects: [FreeBusySubject], window: DateInterval) throws(DomainError) {
        guard !subjects.isEmpty else { throw .noFreeBusySubjects }
        self.subjects = subjects
        self.window = window
    }
}
