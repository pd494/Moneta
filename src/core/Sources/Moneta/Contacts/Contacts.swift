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
}

private struct Matches: Decodable {
    struct Result: Decodable {
        let person: Person
    }

    let results: [Result]?
    let people: [Person]?
}

public actor Contacts {
    private let google: Google
    private var warm = false

    init(google: Google) {
        self.google = google
    }

    public func search(_ text: String, photoSize: Int? = nil) async throws -> [Contact] {
        let mine = "people:searchContacts?sources=READ_SOURCE_TYPE_PROFILE&sources=READ_SOURCE_TYPE_CONTACT"
        let directory = "people:searchDirectoryPeople?sources=DIRECTORY_SOURCE_TYPE_DOMAIN_PROFILE&sources=DIRECTORY_SOURCE_TYPE_DOMAIN_CONTACT"
        if !warm {
            for path in [mine, "otherContacts:search"] { _ = try await people(path, for: "") }
            warm = true
        }
        async let saved = people(mine, for: text)
        async let shared = people(directory, for: text)
        async let others = people("otherContacts:search", for: text)
        var found = try await saved
        do {
            found += try await shared
        } catch let error as HTTPError where error.status == 400 && error.reason == "FAILED_PRECONDITION" {}
        found += try await others

        var contacts: [Contact] = []
        var seen: Set<String> = []
        for person in found {
            var photo = person.photos?.first { $0.default != true }?.url
            if let size = photoSize { photo = photo?.replacing(/=s\d+$/, with: "=s\(size)") }
            let url = photo.flatMap(URL.init(string:))
            let emails = (person.emailAddresses ?? []).sorted { $0.metadata?.primary == true && $1.metadata?.primary != true }
            for email in emails where seen.insert(email.value.lowercased()).inserted {
                contacts.append(Contact(person: person.resourceName, name: person.names?.first?.displayName, email: email.value, photo: url))
            }
        }
        return contacts
    }

    private func people(_ path: String, for text: String) async throws -> [Person] {
        let query = ["query": text, "readMask": "names,emailAddresses,photos", "pageSize": "30"]
        let matches = try await google.request("GET", path, query: query, base: "https://people.googleapis.com/v1/", as: Matches.self)
        return matches.people ?? matches.results?.map(\.person) ?? []
    }
}
