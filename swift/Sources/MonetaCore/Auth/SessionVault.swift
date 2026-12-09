public protocol SessionVault: Sendable {
    func load() throws(MonetaError) -> SessionToken?
    func save(_ token: SessionToken) throws(MonetaError)
    func clear() throws(MonetaError)
}
