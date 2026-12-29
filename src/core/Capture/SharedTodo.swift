import Foundation

public struct SharedTodo: Codable, Equatable, Sendable {
    private static let longest = 160

    public var title: String
    public let notes: String?

    public init(text: String?, link: URL?) {
        let whole = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lines = whole.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != link?.absoluteString }
        let first = lines.first ?? link?.host()?.replacing(/^www\./, with: "") ?? ""
        let long = first.count > Self.longest
        title = long ? first.prefix(Self.longest).trimmingCharacters(in: .whitespaces) + "…" : first
        let rest = Array(long ? lines[...] : lines.dropFirst()) + [link?.absoluteString].compactMap(\.self)
        notes = rest.isEmpty ? nil : rest.joined(separator: "\n")
    }
}

extension SharedTodo {
    private static var folder: URL? { WidgetSnapshot.folder?.appending(path: "shared") }

    public func save() throws { try save(in: Self.folder) }

    public static func take() -> [SharedTodo] { take(from: folder) }

    func save(in folder: URL?, at now: Date = .now) throws {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: folder.appending(path: "\(Int(now.timeIntervalSince1970 * 1000))-\(UUID()).json"), options: .atomic)
    }

    static func take(from folder: URL?) -> [SharedTodo] {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
            defer { try? FileManager.default.removeItem(at: file) }
            return try? JSONDecoder().decode(SharedTodo.self, from: Data(contentsOf: file))
        }
    }
}
