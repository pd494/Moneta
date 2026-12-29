import Foundation

public struct BookingPage: Codable, Equatable, Sendable {
    public static let lengths = [15, 30, 45, 60, 90]
    public static let notices = [1, 4, 24, 48]
    public static let reaches = [7, 14, 30, 60]

    public private(set) var secret = Backend.makeVerifier()
    public var on = true
    public var title = "Meeting"
    public var host: String
    public var minutes = 30
    public var noticeHours = 4
    public var daysAhead = 14
    public var meet = true

    public init(host: String) {
        self.host = host
    }

    public mutating func renewSecret() {
        secret = Backend.makeVerifier()
    }
}

extension Backend {
    public func address(of page: BookingPage) -> URL? {
        session.map { url.appending(path: "book/\(Self.person(of: $0).dropFirst("mt_".count)).\(page.secret)") }
    }
}
