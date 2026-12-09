public struct PaletteColor: Sendable, Hashable {
    public let key: ColorKey
    public let background: CalendarColor
    public let foreground: CalendarColor

    public init(key: ColorKey, background: CalendarColor, foreground: CalendarColor) {
        self.key = key
        self.background = background
        self.foreground = foreground
    }
}

public struct ColorPalette: Sendable, Hashable {
    public let calendar: [PaletteColor]
    public let event: [PaletteColor]

    public init(calendar: [PaletteColor], event: [PaletteColor]) {
        self.calendar = calendar
        self.event = event
    }
}
