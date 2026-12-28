import Foundation

struct Graph: Sendable {
    typealias Transport = @Sendable (_ method: String, _ url: URL, _ query: [String: String], _ body: JSON?, _ prefer: String) async throws -> JSON

    static let base = URL(string: "https://graph.microsoft.com/v1.0/")!
    private static let batchSize = 20

    enum BodyFormat: String {
        case text, html
    }

    let email: @Sendable () async throws -> String
    let transport: Transport

    @discardableResult
    func call(_ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil, bodyFormat: BodyFormat = .text) async throws -> JSON {
        guard let url = URL(string: path, relativeTo: Self.base)?.absoluteURL, sameOrigin(url, Self.base) else {
            throw HTTPError(400, "cannot build an Outlook URL from \(path)")
        }
        do {
            return try await transport(method, url, query, body, Self.prefer(bodyFormat))
        } catch let error as HTTPError where error.reason == "ErrorInvalidIdMalformed" {
            throw HTTPError(404, error.message, reason: error.reason, provider: error.provider)
        }
    }

    func all(_ path: String, query: [String: String] = [:]) async throws -> [JSON] {
        var page = try await call("GET", path, query: query)
        var items = page["value"]?.list ?? []
        while let next = page["@odata.nextLink"]?.string {
            page = try await call("GET", next)
            items += page["value"]?.list ?? []
        }
        return items
    }

    func each(_ paths: [String], query: [String: String]) async throws -> [JSON?] {
        var replies = [JSON?](repeating: nil, count: paths.count)
        var waiting = Array(paths.indices)
        var attempt = 0
        while !waiting.isEmpty {
            let batch = waiting.prefix(Self.batchSize)
            let requests = batch.map { index in
                let url = withQuery(URL(string: paths[index], relativeTo: Self.base)!.absoluteURL, query)
                return JSON.object([
                    "id": .string(String(index)), "method": .string("GET"), "headers": ["Prefer": .string(Self.prefer(.text))],
                    "url": .string("/" + url.absoluteString.dropFirst(Self.base.absoluteString.count)),
                ])
            }
            let answered = try await call("POST", "$batch", body: ["requests": .array(requests)])["responses"]?.list ?? []
            let answers = Dictionary(answered.map { ($0["id"]?.string, $0) }) { $1 }
            var limited: [Int] = []
            var retryAfter: String?
            for index in batch {
                guard let answer = answers[String(index)], let status = answer["status"]?.whole else {
                    throw HTTPError(502, "a batched request has no reply", provider: "Outlook")
                }
                switch status {
                case 200..<300: replies[index] = answer["body"]
                case 404: break
                case 429:
                    limited.append(index)
                    retryAfter = answer["headers"]?["Retry-After"]?.string ?? retryAfter
                default: throw failure(status, try JSONEncoder().encode(answer["body"] ?? .null), provider: "Outlook")
                }
            }
            waiting = limited + waiting.dropFirst(Self.batchSize)
            guard !limited.isEmpty else {
                attempt = 0
                continue
            }
            guard let wait = rateLimitWait(429, nil, attempt: attempt, retryAfter: retryAfter) else {
                throw HTTPError(429, "too many requests", provider: "Outlook")
            }
            try await Task.sleep(for: wait)
            attempt += 1
        }
        return replies
    }

    private static func prefer(_ bodyFormat: BodyFormat) -> String {
        #"IdType="ImmutableId", outlook.timezone="UTC", outlook.body-content-type="\#(bodyFormat.rawValue)""#
    }
}

extension Graph {
    init(backend: Backend, account: String) {
        email = { try await backend.calendarAccount(account).email }
        transport = { method, url, query, body, prefer in
            func attempt(_ token: String) async throws -> JSON {
                try await send(method, url, query: query, bearer: token, provider: "Outlook", body: body, headers: ["Prefer": prefer], as: JSON.self)
            }
            let token = try await backend.accessToken(for: .microsoft, account: account)
            do {
                return try await attempt(token)
            } catch let error as HTTPError where error.status == 401 {
                return try await attempt(backend.accessToken(for: .microsoft, account: account, replacing: token))
            }
        }
    }
}

extension JSON {
    var list: [JSON] {
        if case .array(let value) = self { value } else { [] }
    }

    var fields: [String: JSON] {
        if case .object(let value) = self { value } else { [:] }
    }

    var whole: Int? {
        if case .number(let value) = self { Int(value) } else { nil }
    }

    var filled: String? {
        string.flatMap { $0.isEmpty ? nil : $0 }
    }

    func setting(_ key: String, to value: JSON?) -> JSON {
        var fields = fields
        fields[key] = value
        return .object(fields)
    }
}
