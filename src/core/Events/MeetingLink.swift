import Foundation

public enum MeetingLink {
    private static let services = [
        ("zoom.us", "Zoom"), ("zoomgov.com", "Zoom"), ("meet.google.com", "Meet"), ("teams.microsoft.com", "Teams"), ("teams.live.com", "Teams"), ("webex.com", "Webex"),
        ("facetime.apple.com", "FaceTime"), ("whereby.com", "Whereby"), ("gotomeeting.com", "GoTo"), ("chime.aws", "Chime"), ("meet.jit.si", "Jitsi"), ("around.co", "Around"),
    ]
    private static let maps = ["maps.apple.com", "maps.apple", "maps.google.com", "maps.app.goo.gl", "goo.gl"]

    public static func service(of url: URL) -> String? { services.first { url.isOn($0.0) }?.1 }

    public static func find(in place: String) -> URL? { known(in: place) ?? links(in: place).first { !isMap($0.url) }?.url }

    static func known(in text: String) -> URL? { links(in: text).first { service(of: $0.url) != nil }?.url }

    public static func add(_ link: String, to place: String) -> String {
        let place = place.trimmingCharacters(in: .whitespaces)
        return place.isEmpty ? link : "\(place), \(link)"
    }

    public static func remove(from place: String) -> String {
        guard let url = find(in: place), let link = links(in: place).first(where: { $0.url == url }) else { return place }
        return place.replacingCharacters(in: link.range, with: "").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",")))
    }

    public static func keep(from old: String, in new: String) -> String {
        if new == remove(from: old) { return old }
        guard find(in: new) == nil, let link = find(in: old) else { return new }
        return add(link.absoluteString, to: new)
    }

    public static func read(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = text.contains("://") ? text : "https://" + text
        guard full.count <= 1000, let url = URL(string: full), url.scheme == "https", url.host()?.contains(".") == true, find(in: full) == url else { return nil }
        return full
    }

    public static func complete(_ place: String) -> String {
        read(place).flatMap { link in URL(string: link).flatMap(service) == nil ? nil : link } ?? place
    }

    private static func links(in text: String) -> [(url: URL, range: Range<String.Index>)] {
        text.matches(of: /https:\/\/[^\s<>"')\]]+/).compactMap { match in
            var link = match.output
            while let last = link.last, last.isPunctuation, !"/-_".contains(last) { link.removeLast() }
            guard let url = URL(string: String(link)), url.host() != nil, url.path().count > 1 else { return nil }
            return (url, link.startIndex..<link.endIndex)
        }
    }

    private static func isMap(_ url: URL) -> Bool { maps.contains(where: url.isOn) || url.isOn("google.com") && url.path().hasPrefix("/maps") }
}

private extension URL {
    func isOn(_ site: String) -> Bool { host().map { ("." + $0.lowercased()).hasSuffix("." + site) } ?? false }
}
