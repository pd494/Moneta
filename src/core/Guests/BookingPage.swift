import Foundation

public struct BookingPage: Codable, Equatable, Sendable {
    public static let lengths = [15, 30, 45, 60, 90]
    public static let notices = [1, 4, 24, 48]
    public static let reaches = [7, 14, 30, 60]

    public let secret: String
    public var on: Bool
    public var title: String
    public var host: String
    public var minutes: Int
    public var noticeHours: Int
    public var daysAhead: Int
    public var meet: Bool

    public init(host: String) {
        secret = Backend.makeVerifier()
        on = true
        title = "Meeting"
        self.host = host
        minutes = 30
        noticeHours = 4
        daysAhead = 14
        meet = true
    }
}

extension Backend {
    public func address(of page: BookingPage) -> URL? {
        session.map { url.appending(path: "book/\(Self.person(of: $0).dropFirst("mt_".count)).\(page.secret)") }
    }
}
