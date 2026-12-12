import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct ContactsTests {
    let google: Google
    let people = "https://people.googleapis.com/v1/"

    init() async throws {
        google = try await Google()
    }

    func emails(_ path: String) async throws -> [String] {
        var emails: [String] = []
        for result in try await google.get(path, base: people)["results"] as? [Object] ?? [] {
            for email in (result["person"] as? Object)?["emailAddresses"] as? [Object] ?? [] {
                emails.append((email["value"] as? String ?? "").lowercased())
            }
        }
        return emails
    }

    func found(_ text: String, photoSize: Int? = nil) async throws -> [Contact] {
        try await google.moneta.contacts(matching: text, photoSize: photoSize)
    }

    @Test func searchMatchesGoogleWithSavedContactsFirst() async throws {
        let connections = try await google.get("people/me/connections?personFields=emailAddresses&pageSize=1", base: people)
        let person = (connections["connections"] as? [Object])?.first
        let address = try #require((person?["emailAddresses"] as? [Object])?.first?["value"] as? String)
        for text in [String(address.prefix(4)), address.uppercased()] {
            let query = "query=\(google.moneta.segment(text))&readMask=names,emailAddresses&pageSize=30"
            let saved = try await emails("people:searchContacts?\(query)")
            let result = try await found(text).map { $0.email.lowercased() }
            #expect(result.contains(address.lowercased()))
            #expect(Set(result) == Set(saved + (try await emails("otherContacts:search?\(query)"))))
            #expect(Set(result).count == result.count)
            #expect(Set(result.prefix(Set(saved).count)) == Set(saved))
        }
    }

    @Test func photosResizeWithTheSizeSuffix() async throws {
        let connections = try await google.get("people/me/connections?personFields=emailAddresses,photos&pageSize=1000", base: people)
        var photographed: String?
        for person in connections["connections"] as? [Object] ?? [] where (person["photos"] as? [Object])?.contains(where: { $0["default"] as? Bool != true }) == true {
            photographed = (person["emailAddresses"] as? [Object])?.first?["value"] as? String
            if photographed != nil { break }
        }
        let address = try #require(photographed)
        let photo = try #require(try await found(address, photoSize: 400).first { $0.email.lowercased() == address.lowercased() }?.photo)
        #expect(photo.absoluteString.hasSuffix("=s400"))
        #expect((try await URLSession.shared.data(from: photo).1 as? HTTPURLResponse)?.statusCode == 200)
    }

    @Test func noMatchIsEmptyAndTheConsumerDirectoryIsSkipped() async throws {
        #expect(try await found("zzqxjvkw").isEmpty)
        let sources = "sources=DIRECTORY_SOURCE_TYPE_DOMAIN_PROFILE&sources=DIRECTORY_SOURCE_TYPE_DOMAIN_CONTACT"
        let directory = try await google.call("GET", "people:searchDirectoryPeople?query=ar&readMask=names&\(sources)", base: people)
        #expect(directory.status == 400)
        #expect((directory.object["error"] as? Object)?["status"] as? String == "FAILED_PRECONDITION")
    }
}
