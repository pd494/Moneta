import Foundation

struct GoogleColorsReply {
    let palette: ColorPalette

    init(json: Data) throws(ProviderError) {
        let wire = try GoogleJSON.decode(ReplyWire.self, from: json)
        palette = ColorPalette(calendar: Self.colors(wire.calendar), event: Self.colors(wire.event))
    }

    private static func colors(_ shades: [String: ShadeWire]?) -> [PaletteColor] {
        (shades ?? [:]).sorted { ($0.key.count, $0.key) < ($1.key.count, $1.key) }.compactMap { key, shade in
            guard let background = CalendarColor(shade.background), let foreground = CalendarColor(shade.foreground) else { return nil }
            return PaletteColor(key: ColorKey(key), background: background, foreground: foreground)
        }
    }
}

private struct ReplyWire: Decodable {
    let calendar: [String: ShadeWire]?
    let event: [String: ShadeWire]?
}

private struct ShadeWire: Decodable {
    let background: String
    let foreground: String
}
