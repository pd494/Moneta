import Foundation

public enum FreeBusyFailure: Sendable, Hashable {
    case notFound
    case groupTooBig
    case tooManyCalendarsRequested
    case other(String)
}

public enum FreeBusyOutcome: Sendable, Hashable {
    case busy([DateInterval])
    case unavailable(FreeBusyFailure)
}

public struct FreeBusyEntry: Sendable, Hashable {
    public let subject: FreeBusySubject
    public let outcome: FreeBusyOutcome

    public init(subject: FreeBusySubject, outcome: FreeBusyOutcome) {
        self.subject = subject
        self.outcome = outcome
    }
}
