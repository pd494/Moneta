import Foundation
import Testing

@testable import Moneta

struct Entry {
    let name: String
    let email: String
    let photo: String?

    var tokens: [String] {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

@Suite(.enabled(if: hasSession), .serialized)
struct ContactsTests {
    let google: Google

    init() async throws {
        google = try await Google()
    }

    func people(_ path: String) async throws -> Object {
        try await google.get(path, base: "https://people.googleapis.com/v1/")
    }

    func entries(_ path: String, key: String) async throws -> [Entry] {
        var found: [Entry] = []
        for person in try await people(path)[key] as? [Object] ?? [] {
            let name = (person["names"] as? [Object])?.first?["displayName"] as? String
            let email = (person["emailAddresses"] as? [Object])?.first?["value"] as? String
            let photo = (person["photos"] as? [Object])?.first { $0["default"] as? Bool != true }?["url"] as? String
            if let name, let email { found.append(Entry(name: name, email: email, photo: photo)) }
        }
        return found
    }

    func connections() async throws -> [Entry] {
        try await entries("people/me/connections?personFields=names,emailAddresses,photos&pageSize=1000", key: "connections")
    }

    func otherContacts() async throws -> [Entry] {
        try await entries("otherContacts?readMask=names,emailAddresses&pageSize=1000", key: "otherContacts")
    }

    func emails(_ path: String) async throws -> [String] {
        var emails: [String] = []
        for result in try await people(path)["results"] as? [Object] ?? [] {
            for email in (result["person"] as? Object)?["emailAddresses"] as? [Object] ?? [] {
                emails.append((email["value"] as? String ?? "").lowercased())
            }
        }
        return emails
    }

    func found(_ text: String) async throws -> [String] {
        try await google.moneta.contacts(matching: text).map { $0.email.lowercased() }
    }

    func contact(_ entry: Entry, photoSize: Int? = nil) async throws -> Contact? {
        try await google.moneta.contacts(matching: entry.email, photoSize: photoSize).first { $0.email.lowercased() == entry.email.lowercased() }
    }

    @Test func prefixSearchMatchesGoogleAndKeepsContactsFirst() async throws {
        let mine = try await connections()
        let prefix = String(try #require(mine.first?.tokens.first).prefix(3))
        let expected = mine.filter { $0.tokens.contains { $0.hasPrefix(prefix) } }.map { $0.email.lowercased() }
        let query = "query=\(google.moneta.segment(prefix))&readMask=names,emailAddresses&pageSize=30"

        let result = try await found(prefix)
        let direct = try await emails("people:searchContacts?\(query)")
        let others = try await emails("otherContacts:search?\(query)")

        #expect(!expected.isEmpty)
        #expect(Set(expected).isSubset(of: result))
        #expect(Set(result) == Set(direct + others))
        #expect(Set(result).count == result.count)
        #expect(Set(result.prefix(Set(direct).count)) == Set(direct))
        #expect(try await found(prefix.uppercased()) == result)
    }

    @Test func accentedAndUnicodeNamesMatchWithOrWithoutAccents() async throws {
        let accented = try await (connections() + otherContacts()).filter { $0.name.contains { $0.isLetter && !$0.isASCII } }
        guard let target = accented.first else { try Test.cancel("the account has no contact with a non-ASCII name") }
        let token = try #require(target.name.split { !$0.isLetter }.first { $0.contains { !$0.isASCII } }.map(String.init))
        let folded = token.folding(options: .diacriticInsensitive, locale: nil)

        for query in [token, folded, token.uppercased()] {
            #expect(try await found(query).contains(target.email.lowercased()), "\(query.count)-letter query did not find the contact")
        }
    }

    @Test func emailFragmentFindsTheContact() async throws {
        let target = try #require(try await connections().first { $0.email.split(separator: "@")[0].count >= 4 })
        let local = String(target.email.split(separator: "@")[0])

        for query in [String(local.prefix(4)), target.email, target.email.uppercased()] {
            #expect(try await found(query).contains(target.email.lowercased()), "\(query.count)-letter query did not find the contact")
        }
    }

    @Test func photosComeFromContactsAndResizeWithTheSuffix() async throws {
        let mine = try await connections()
        let withPhoto = try #require(mine.first { $0.photo != nil })
        let withoutPhoto = mine.first { $0.photo == nil }
        let mineEmails = Set(mine.map { $0.email.lowercased() })
        let otherOnly = try await otherContacts().first { !mineEmails.contains($0.email.lowercased()) }

        #expect(try await contact(withPhoto)?.photo?.absoluteString == withPhoto.photo)

        let resized = try #require(try await contact(withPhoto, photoSize: 400))
        #expect(resized.photo?.absoluteString.hasSuffix("=s400") == true)
        let image = try await URLSession.shared.data(from: #require(resized.photo))
        #expect((image.1 as? HTTPURLResponse)?.statusCode == 200)
        #expect((image.1 as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("image/") == true)

        for entry in [withoutPhoto, otherOnly] {
            if let entry { #expect(try await contact(entry)?.photo == nil) }
        }
    }

    @Test func noMatchIsEmptyAndTheConsumerDirectoryIsSkipped() async throws {
        #expect(try await found("zzqxjvkw").isEmpty)
        #expect(try await found("").isEmpty)
        #expect(try await found(String(repeating: "a", count: 101)).isEmpty)

        let sources = "sources=DIRECTORY_SOURCE_TYPE_DOMAIN_PROFILE&sources=DIRECTORY_SOURCE_TYPE_DOMAIN_CONTACT"
        let directory = try await google.call(
            "GET", "people:searchDirectoryPeople?query=ar&readMask=names&\(sources)", base: "https://people.googleapis.com/v1/")
        #expect(directory.status == 400)
        #expect((directory.object["error"] as? Object)?["status"] as? String == "FAILED_PRECONDITION")
    }
}
