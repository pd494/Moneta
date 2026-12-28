import Contacts
import Moneta
import OSLog
import SwiftUI

@MainActor let contactBook = ContactBook()

@MainActor @Observable final class ContactBook {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "contacts")
    private static let portraitFolder = URL.cachesDirectory.appending(path: "portraits")
    private static let photoSize = 192

    private(set) var people: [EventForm.Guest] = []
    private(set) var portraits: [String: UIImage] = [:]
    private(set) var faces: [String: UIImage] = [:]
    private(set) var photos: [String: URL] = [:]
    private(set) var names: [String: String] = [:]
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var loaded: Set<String> = []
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
        guard account.kind.hasCalendars, EventStore.fixture == nil, loaded.insert(account.id).inserted else { return }
        let saved = Self.portraitFolder.appending(path: account.id), started = session
        if let data = try? Data(contentsOf: saved) { portraits[account.id] = UIImage(data: data) }
        Task {
            if account.kind == .google, let name = try? await moneta.contacts.owner(of: account.id, photoSize: Self.photoSize).name, session == started { names[account.guest.email] = name }
        }
        Task {
            do {
                let data = try await moneta.contacts.photo(of: account, size: Self.photoSize)
                guard session == started, loaded.contains(account.id) else { return }
                portraits[account.id] = data.flatMap(UIImage.init(data:))
                try FileManager.default.createDirectory(at: Self.portraitFolder, withIntermediateDirectories: true)
                if let data { try data.write(to: saved) } else { try? FileManager.default.removeItem(at: saved) }
            } catch {
                Self.log.error("Loading the photo of an account failed: \(error.localizedDescription)")
                if session == started { loaded.remove(account.id) }
            }
        }
    }

    func portrait(for email: String) -> UIImage? {
        accountStore.calendarAccounts.filter { $0.guest.email == email }.compactMap { portraits[$0.id] }.first
    }

    func forget(_ account: Account) {
        loaded.remove(account.id)
        portraits[account.id] = nil
        try? FileManager.default.removeItem(at: Self.portraitFolder.appending(path: account.id))
    }

    func clear() {
        session += 1
        looked = []
        loaded = []
        portraits = [:]
        try? FileManager.default.removeItem(at: Self.portraitFolder)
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
