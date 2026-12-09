import Foundation

public struct BackendConfiguration: Sendable {
    public static let localhost = URL(string: "http://localhost:8787")!

    public let url: URL
    public let vault: any SessionVault
    public let presenter: any AuthorizationPresenter
    public let googleCalendarAPI: URL?

    public init(
        url: URL = localhost, vault: any SessionVault, presenter: any AuthorizationPresenter, googleCalendarAPI: URL? = nil
    ) {
        self.url = url
        self.vault = vault
        self.presenter = presenter
        self.googleCalendarAPI = googleCalendarAPI
    }
}
