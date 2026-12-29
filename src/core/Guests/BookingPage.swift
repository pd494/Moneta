import Foundation

public struct BookingPage: Codable, Equatable, Sendable {
    public static let lengths = [15, 30, 45, 60, 90]
    public static let notices = [1, 4, 24, 48]
    public static let reaches = [7, 14, 30, 60]

    private static let endingLengths = 3...40

    public private(set) var secret = Backend.makeVerifier()
    public var on = true
    public var title = "Meeting"
    public var host: String
    public var minutes = 30
    public var noticeHours = 4
    public var daysAhead = 14
    public var meet = true
    public var hours: WorkingHours?

    public init(host: String) {
        self.host = host
    }

    public var ending: String { Self.endingLengths.contains(secret.count) ? secret : "" }

    public mutating func renewSecret() {
        secret = Backend.makeVerifier()
    }

    public mutating func end(in ending: String) {
        if ending.isEmpty { renewSecret() } else { secret = ending }
    }

    public static func ending(_ typed: String) -> String? {
        let words = typed.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let ending = words.joined(separator: "-")
        return ending.isEmpty || endingLengths.contains(ending.count) ? ending : nil
    }
}

extension Backend {
    public func address(of page: BookingPage) -> URL? {
        session.map { url.appending(path: "book/\(Self.person(of: $0).dropFirst("mt_".count)).\(page.secret)") }
    }
}
