import Foundation

public struct FileSessionVault: SessionVault {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public func load() throws(MonetaError) -> SessionToken? {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return nil } catch {
            throw .storage(String(describing: error))
        }
        return SessionToken(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func save(_ token: SessionToken) throws(MonetaError) {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let descriptor = open(file.path(percentEncoded: false), O_WRONLY | O_CREAT | O_TRUNC, 0o600)
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            fchmod(descriptor, 0o600)
            try handle.write(contentsOf: Data(token.rawValue.utf8))
        } catch {
            throw .storage(String(describing: error))
        }
    }

    public func clear() throws(MonetaError) {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile { return } catch {
            throw .storage(String(describing: error))
        }
    }
}
