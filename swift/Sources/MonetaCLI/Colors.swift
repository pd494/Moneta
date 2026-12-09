import ArgumentParser
import MonetaCore

struct Colors: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List the colors for calendars and events.")

    @OptionGroup var global: GlobalOptions

    func run() async throws {
        global.output.palette(try await global.open().palette())
    }
}

extension Output {
    func palette(_ palette: ColorPalette) {
        if json { return emit(PaletteJSON(palette)) }
        print("calendar colors")
        for color in palette.calendar { print("  \(line(color, named: false))") }
        print("event colors")
        for color in palette.event { print("  \(line(color, named: true))") }
    }

    private func line(_ color: PaletteColor, named: Bool) -> String {
        [color.key.rawValue, named ? color.key.name : nil, color.background.rawValue, "on \(color.foreground.rawValue)"]
            .compactMap { $0 }.joined(separator: "  ")
    }
}

private struct PaletteJSON: Encodable {
    struct Color: Encodable {
        let id: String
        let name: String?
        let background: String
        let foreground: String

        init(_ color: PaletteColor, named: Bool) {
            id = color.key.rawValue
            name = named ? color.key.name : nil
            background = color.background.rawValue
            foreground = color.foreground.rawValue
        }
    }

    let calendar: [Color]
    let event: [Color]

    init(_ palette: ColorPalette) {
        calendar = palette.calendar.map { Color($0, named: false) }
        event = palette.event.map { Color($0, named: true) }
    }
}
