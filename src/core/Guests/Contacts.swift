import Foundation

public struct Contact: Encodable, Hashable, Sendable {
    public let person: String
    public let name: String?
    public let email: String
    public let photo: URL?

    public init(person: String, name: String?, email: String, photo: URL?) {
        self.person = person
        self.name = name
        self.email = email
        self.photo = photo
    }
}

private struct Person: Decodable {
    struct Name: Decodable {
        let displayName: String?
    }

    struct Email: Decodable {
        struct Metadata: Decodable {
            let primary: Bool?
        }

        let value: String
        let metadata: Metadata?
    }

    struct Photo: Decodable {
        let url: String
        let `default`: Bool?
    }

    let resourceName: String
    let names: [Name]?
    let emailAddresses: [Email]?
    let photos: [Photo]?

    func photo(size: Int?) -> URL? {
        guard let url = photos?.first(where: { $0.default != true })?.url else { return nil }
        return size.map { Contacts.resized(url, to: $0) } ?? URL(string: url)
    }
}

private struct Matches: Decodable {
    struct Result: Decodable {
        let person: Person
    }

    let results: [Result]?
    let people: [Person]?
}

public actor Contacts {
    private static let base = "https://people.googleapis.com/v1/"

    let google: Google
    private var warm: Set<String> = []

    init(google: Google) {
        self.google = google
    }

    public func search(_ text: String, photoSize: Int? = nil) async throws -> [Contact] {
        let accounts = try await google.backend.calendarAccounts().filter { $0.kind == .google }
        let active = accounts.filter { $0.status == .active }
        let asked = active.isEmpty ? accounts : active
        let replies = await withTaskGroup(of: (Int, Result<[Person], any Error>).self) { group in
            for (place, account) in asked.enumerated() {
                group.addTask {
                    do { return (place, .success(try await self.search(text, on: account.id))) } catch { return (place, .failure(error)) }
                }
            }
            var replies: [Int: Result<[Person], any Error>] = [:]
            for await (place, reply) in group { replies[place] = reply }
            return replies
        }
        var found: [Person] = []
        var failure: (any Error)?
        for place in asked.indices {
            switch replies[place] {
            case .success(let people): found += people
            case .failure(let error): failure = error
            case nil: break
            }
        }
        if found.isEmpty, let failure { throw failure }
        return Self.contacts(in: found, photoSize: photoSize)
    }

    private func search(_ text: String, on account: String) async throws -> [Person] {
        let mine = "people:searchContacts?sources=READ_SOURCE_TYPE_PROFILE&sources=READ_SOURCE_TYPE_CONTACT"
        let directory = "people:searchDirectoryPeople?sources=DIRECTORY_SOURCE_TYPE_DOMAIN_PROFILE&sources=DIRECTORY_SOURCE_TYPE_DOMAIN_CONTACT"
        if !warm.contains(account) {
            for path in [mine, "otherContacts:search"] { _ = try await people(path, for: "", on: account) }
            warm.insert(account)
        }
        async let saved = people(mine, for: text, on: account)
        async let shared = people(directory, for: text, on: account)
        async let others = people("otherContacts:search", for: text, on: account)
        var found = try await saved
        do {
            found += try await shared
        } catch let error as HTTPError where error.status == 400 && error.reason == "FAILED_PRECONDITION" {}
        return try await found + others
    }

    private static func contacts(in people: [Person], photoSize: Int?) -> [Contact] {
        var contacts: [Contact] = []
        var seen: Set<String> = []
        for person in people {
            let photo = person.photo(size: photoSize)
            let emails = (person.emailAddresses ?? []).sorted { $0.metadata?.primary == true && $1.metadata?.primary != true }
            for email in emails where seen.insert(email.value.lowercased()).inserted {
                contacts.append(Contact(person: person.resourceName, name: person.names?.first?.displayName, email: email.value, photo: photo))
            }
        }
        return contacts
    }

    public func owner(of account: String, photoSize: Int) async throws -> (name: String?, photo: URL?, onlyInitials: Bool) {
        let owner = try await Google(backend: google.backend, account: account)
            .request("GET", "people/me", query: ["personFields": "names,photos"], base: Self.base, as: Person.self)
        return (owner.names?.first?.displayName, owner.photo(size: photoSize), owner.photos?.contains { $0.default == true } == true)
    }

    static func resized(_ photo: String, to size: Int) -> URL? { URL(string: photo.replacing(/=s\d+(-c)?$/) { "=s\(size)\($0.1 ?? "")" }) }

    private func people(_ path: String, for text: String, on account: String) async throws -> [Person] {
        let query = ["query": text, "readMask": "names,emailAddresses,photos", "pageSize": "30"]
        let matches = try await Google(backend: google.backend, account: account).request("GET", path, query: query, base: Self.base, as: Matches.self)
        return matches.people ?? matches.results?.map(\.person) ?? []
    }
}
