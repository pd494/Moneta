import Contacts
import Moneta
import SwiftUI

@MainActor let contactBook = ContactBook()

@MainActor @Observable final class ContactBook {
    private(set) var people: [EventForm.Guest] = []
    private(set) var faces: [String: UIImage] = [:]
    private(set) var photos: [String: URL] = [:]
    private(set) var names: [String: String] = [:]
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var looked: Set<String> = []
    @ObservationIgnored private var session = 0

    func photo(for email: String) {
        guard EventStore.fixture == nil, looked.insert(email).inserted else { return }
        let started = session
        Task {
            let found = try? await moneta.contacts.search(email, photoSize: 96)
            guard session == started else { return }
            let match = found?.first { $0.email.lowercased() == email }
            if let url = match?.photo { photos[email] = url }
            if let name = match?.name, !name.isEmpty { names[email] = name }
        }
    }

    func load(_ account: Account) {
        guard account.kind == .google, photos[account.email] == nil else { return }
        let started = session
        Task {
            guard let owner = try? await moneta.contacts.owner(of: account.id, photoSize: 96), session == started else { return }
            if let photo = owner.photo { photos[account.email] = photo }
            if let name = owner.name { names[account.email] = name }
        }
    }

    func clear() {
        session += 1
        looked = []
        photos = [:]
        names = [:]
    }

    func name(of guest: EventForm.Guest) -> String {
        let email = guest.email
        if let name = names[email] { return name }
        if guest.name != guest.email { return guest.name }
        return people.first { $0.email == email && $0.name != email }?.name ?? guest.email
    }

    func load(asking: Bool) {
        guard !asked, asking || [.authorized, .limited].contains(CNContactStore.authorizationStatus(for: .contacts)) else { return }
        asked = true
        Task {
            guard (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return }
            let found = await Self.read()
            people = found.map(\.guest)
            faces = Dictionary(found.compactMap { entry in entry.face.flatMap(UIImage.init(data:)).map { (entry.guest.email, $0) } }) { first, _ in first }
        }
    }

    @concurrent private static func read() async -> [(guest: EventForm.Guest, face: Data?)] {
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactEmailAddressesKey, CNContactThumbnailImageDataKey] as [CNKeyDescriptor]
        var found: [(guest: EventForm.Guest, face: Data?)] = []
        try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
            let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            for address in contact.emailAddresses {
                let email = (address.value as String).lowercased()
                found.append((EventForm.Guest(email: email, name: name.isEmpty ? email : name), contact.thumbnailImageData))
            }
        }
        return found
    }
}
