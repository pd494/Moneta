import Foundation

private struct GoogleProfile: Decodable {
    let picture: String?
}

extension Contacts {
    private static let googleProfile = "https://openidconnect.googleapis.com/v1/userinfo"
    private static let outlookPhoto = "me/photo/$value"

    public func photo(of account: Account, size: Int) async throws -> Data? {
        switch account.kind {
        case .google:
            let owner = try? await owner(of: account.id, photoSize: size)
            if let photo = owner?.photo { return try await download(photo) }
            if owner?.onlyInitials == true { return nil }
            guard let picture = try await googlePicture(of: account.id, size: size) else { return nil }
            return try await download(picture)
        case .microsoft:
            return try await google.backend.authorized(.microsoft, account: account.id) { token in
                try await download(Graph.base.appending(path: Self.outlookPhoto), bearer: token)
            }
        case .github, .linear, .zoom, .apple: return nil
        }
    }

    private func googlePicture(of account: String, size: Int) async throws -> URL? {
        let profile = try await Google(backend: google.backend, account: account).request("GET", "", base: Self.googleProfile, as: GoogleProfile.self)
        return profile.picture.flatMap { Self.resized($0, to: size) }
    }
}
