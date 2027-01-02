import Moneta
import SwiftUI
import Synchronization

struct EventPill: View {
    let title: String
    let tone: Tone
    var detail = ""
    var answer = Event.Response.accepted
    var chip = false
    var done: Bool?
    var steady = false
    let size: CGSize

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group { if size.width < Self.widestNarrow { narrow } else { roomy } }
            .opacity(answer == .declined || done == true ? 0.5 : 1)
            .animation(.change, value: done)
            .hotReload()
    }

    private var roomy: some View {
        let height = size.height
        let (points, top, lines) = Self.text(size, chip: chip)
        let font = Font.allo(points, weight: 600)
        return HStack(spacing: 0) {
            tone.bar(height)
            if done != nil { Color.clear.frame(width: Grid.mark + Self.boxGap) }
            Group {
                if (chip || height < Self.short) && detail.isEmpty {
                    Text(title).font(font).lineLimit(1)
                } else if lines > 0 {
                    wide(font: font, uiFont: .allo(points, weight: 600), lines: lines)
                }
            }
            .foregroundStyle(tone.ink)
            .padding(.top, chip ? 0 : top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: chip ? .leading : .topLeading)
        }
        .padding(.leading, Grid.edge)
        .padding(.trailing, Grid.trail)
        .frame(width: size.width, height: height, alignment: .leading)
        .strikethrough(answer == .declined || done == true)
        .background { tone.surface(RoundedRectangle(cornerRadius: Self.radius(height), style: .continuous), answer) }
        .clipped()
    }

    private var narrow: some View {
        let pill = Narrow(self, scheme)
        return Canvas { context, size in pill.draw(in: context, size) }
            .frame(width: size.width, height: size.height)
    }

    private func wide(font: Font, uiFont: UIFont, lines: Int) -> some View {
        let line = size.width - Grid.edge - Grid.bar - Grid.trail - (done == nil ? 0 : Grid.mark + Self.boxGap)
        let rows = Self.rows(title, in: line, font: uiFont)
        let beside = Self.rows(title, in: line - Self.length(detail), font: uiFont)
        let length = beside.count <= min(steady ? rows.count : .max, max(1, lines)) && beside.allSatisfy { !$0.overflows } ? detail : ""
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(title).font(font).lineLimit(rows.allSatisfy { !$0.overflows } ? lines : 1)
            if !length.isEmpty { tone.length(length) }
        }
    }

    static let short: CGFloat = 20
    private static let boxGap: CGFloat = 6
    private static let narrowEdge: CGFloat = 2.5
    static let narrowBar: CGFloat = 3.75
    static let narrowTrail: CGFloat = 2
    static let narrowPoints: CGFloat = 10
    private static let shortWord: CGFloat = 3

    private static let tight: CGFloat = 28
    private static let roomyWidth: CGFloat = 130

    private static func cut(_ text: String, to room: CGFloat, font: UIFont) -> String {
        var text = text
        while text.count > 1, text.size(withAttributes: [.font: font]).width > room { text.removeLast() }
        return text
    }

    private static let readableGlyphs = "000"
    private static let foldGlyphs = "+0"

    static let readable = narrowEdge + narrowBar + narrowTrail + readableGlyphs.size(withAttributes: [.font: UIFont.allo(narrowPoints, weight: 700)]).width
    static let foldWidth = narrowEdge + narrowTrail + foldGlyphs.size(withAttributes: [.font: UIFont.allo(narrowPoints, weight: 700)]).width

    static var narrowest: CGFloat { narrowEdge + narrowBar + narrowTrail + shortWord * narrowPoints }

    static func lead(_ width: CGFloat) -> CGFloat {
        width < 80 ? narrowEdge + narrowBar : Grid.edge + Grid.bar
    }

    static func titleHeight(_ size: CGSize) -> CGFloat {
        let (points, top, _) = text(size)
        return top + points * 1.25
    }

    private static func length(_ detail: String) -> CGFloat {
        detail.isEmpty ? 0 : Tone.spacing + detail.size(withAttributes: [.font: UIFont.allo(Tone.lengthPoints, weight: Tone.lengthWeight)]).width
    }

    private struct Fit: Hashable {
        let title: String
        let room: CGFloat
        let font: UIFont
    }

    private static let mostFits = 2000
    private static var fits: [Fit: [(text: String, overflows: Bool)]] = [:]

    static func rows(_ title: String, in room: CGFloat, font: UIFont) -> [(text: String, overflows: Bool)] {
        let fit = Fit(title: title, room: room, font: font)
        if let known = fits[fit] { return known }
        let rows = measured(title, in: room, font: font)
        if fits.count >= mostFits { fits = [:] }
        fits[fit] = rows
        return rows
    }

    private static func measured(_ title: String, in room: CGFloat, font: UIFont) -> [(text: String, overflows: Bool)] {
        func width(_ text: String) -> CGFloat { text.size(withAttributes: [.font: font]).width }
        var pieces: [String] = []
        var cursor = title.startIndex
        title.enumerateSubstrings(in: title.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, enclosing, _ in
            pieces.append(String(title[cursor..<enclosing.upperBound]))
            cursor = enclosing.upperBound
        }
        if cursor < title.endIndex { pieces.append(String(title[cursor...])) }
        var rows: [String] = []
        for piece in pieces {
            if let last = rows.last, width((last + piece).trimmingCharacters(in: .whitespaces)) <= room {
                rows[rows.count - 1] = last + piece
            } else {
                rows.append(piece)
            }
        }
        return rows.map { row in
            let text = row.trimmingCharacters(in: .whitespaces)
            return (text, width(text) > room)
        }
    }

    static func steadyHeight(_ width: CGFloat) -> CGFloat { width < 80 ? 28 : short }

    static func radius(_ height: CGFloat) -> CGFloat { min(5, height / 4) }

    static func narrowTop(_ height: CGFloat) -> CGFloat {
        height < short ? max(0, (height - 12) / 2) : 3.5
    }

    static func text(_ size: CGSize, chip: Bool = false) -> (points: CGFloat, top: CGFloat, lines: Int) {
        let height = size.height
        let points: CGFloat = size.width < 80 ? narrowPoints : chip || height < short || size.width < roomyWidth ? 12 : 14
        let line = points * 1.25
        let top = max(0, min(height < short ? (height - barHeight(height)) / 2 - 2 : 2.5, (height - line) / 2))
        return (points, top, Int((height - top) / line))
    }
}

extension EventPill {
    static let widestNarrow: CGFloat = 80

    // A full week shows dozens of these, so they are drawn instead of built from views.
    @MainActor struct Narrow {
        private let tone: Tone
        private let answer: Event.Response
        private let chip: Bool
        private let struck: Bool
        private let rows: [String]
        private let stripes: UIImage?

        init(_ pill: EventPill, _ scheme: ColorScheme) {
            (tone, answer, chip) = (pill.tone, pill.answer, pill.chip)
            struck = pill.answer == .declined || pill.done == true
            stripes = pill.answer == .tentative ? pill.tone.stripes(scheme) : nil
            let height = pill.size.height, room = Self.room(pill.size.width), font = Self.font
            if (pill.chip || height < EventPill.short) && pill.detail.isEmpty {
                rows = [pill.title]
            } else {
                rows = EventPill.rows(pill.title, in: room, font: font).prefix(Int(height / EventPill.narrowPoints) + 1).map { row in
                    row.overflows && room < EventPill.tight ? EventPill.cut(row.text, to: room, font: font) : row.text
                }
            }
        }

        private static var font: UIFont { .allo(EventPill.narrowPoints, weight: 700) }
        private static func room(_ width: CGFloat) -> CGFloat { max(0, width - EventPill.narrowEdge - EventPill.narrowBar - EventPill.narrowTrail) }

        func draw(in context: GraphicsContext, _ size: CGSize) {
            let frame = CGRect(origin: .zero, size: size), height = size.height, radius = EventPill.radius(height)
            let shape = Path(roundedRect: frame, cornerRadius: radius, style: .continuous)
            if let stripes {
                context.fill(shape, with: .tiledImage(Image(uiImage: stripes)))
            } else if answer == .needsAction {
                let edge = Tone.outline / 2
                context.fill(shape, with: .color(.canvas))
                context.stroke(Path(roundedRect: frame.insetBy(dx: edge, dy: edge), cornerRadius: max(0, radius - edge), style: .continuous),
                               with: .color(tone.faint), lineWidth: Tone.outline)
            } else {
                context.fill(shape, with: .color(tone.block))
            }
            let bar = CGRect(x: EventPill.narrowEdge, y: (height - barHeight(height)) / 2, width: Tone.barWidth, height: barHeight(height))
            context.fill(Path(roundedRect: bar, cornerRadius: Tone.barWidth / 2), with: .color(tone.faint))
            var y = EventPill.narrowTop(height)
            for row in rows {
                let text = context.resolve(Text(row).font(Font(Self.font as CTFont)).strikethrough(struck).foregroundStyle(tone.ink))
                let line = text.measure(in: CGSize(width: CGFloat.infinity, height: .infinity)).height
                if chip { y = (height - line) / 2 }
                context.draw(text, in: CGRect(x: EventPill.narrowEdge + EventPill.narrowBar, y: y, width: Self.room(size.width), height: line))
                y += line
            }
        }
    }
}

struct Tone: Hashable {
    private static let paints = Mutex<(version: Int, made: [UInt32: Paint])>((0, [:]))

    static let blue = Tone(hex: "#5496EE")
    static let yellow = Tone(hex: "#E8AA25")
    static let green = Tone(hex: "#42B780")

    static let spacing: CGFloat = 4
    static let lengthPoints: CGFloat = 11
    static let lengthWeight: CGFloat = 500

    private let hex: UInt32

    init(hex: String?) {
        self.hex = hex.flatMap { UInt32($0.dropFirst(), radix: 16) } ?? 0x5496EE
    }

    private var paint: Paint {
        let version = liveDesign.version
        return Self.paints.withLock { paints in
            if paints.version != version { paints = (version, [:]) }
            if let paint = paints.made[hex] { return paint }
            let paint = Paint(hex)
            paints.made[hex] = paint
            return paint
        }
    }

    static func == (one: Tone, other: Tone) -> Bool { one.hex == other.hex }

    func hash(into hasher: inout Hasher) { hasher.combine(hex) }

    static let barWidth: CGFloat = 2.25
    static let outline: CGFloat = 1.25
    private static let stripe: CGFloat = 8
    @MainActor private static var striped: (version: Int, made: [ColorScheme: [Tone: UIImage]]) = (0, [:])

    @MainActor func stripes(_ scheme: ColorScheme) -> UIImage {
        let version = liveDesign.version
        if Self.striped.version != version { Self.striped = (version, [:]) }
        if let made = Self.striped.made[scheme]?[self] { return made }
        let side = Self.stripe
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let (back, line) = (UIColor(fill).resolvedColor(with: traits), UIColor(block).resolvedColor(with: traits))
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            back.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            line.setStroke()
            for shift in [-side, 0, side] {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: shift - side, y: 2 * side))
                path.addLine(to: CGPoint(x: shift + 2 * side, y: -side))
                path.lineWidth = side / 2.8
                path.stroke()
            }
        }
        Self.striped.made[scheme, default: [:]][self] = image
        return image
    }

    @MainActor @ViewBuilder func surface(_ shape: RoundedRectangle, _ answer: Event.Response) -> some View {
        switch answer {
        case .needsAction: shape.fill(Color.canvas).overlay { shape.strokeBorder(faint, lineWidth: Self.outline) }
        case .tentative: Stripes(tone: self, shape: shape)
        case .accepted, .declined: shape.fill(block)
        }
    }

    var faint: Color { paint.faint }
    var fill: Color { paint.fill }
    var block: Color { paint.block }
    var ink: Color { paint.ink }
    var label: Color { paint.label }
    var onFaint: Color { paint.onFaint }

    func bar(_ height: CGFloat, slot: CGFloat = Grid.bar) -> some View {
        Capsule()
            .fill(faint)
            .frame(width: Self.barWidth, height: barHeight(height))
            .frame(width: slot, alignment: .leading)
    }

    @MainActor func length(_ duration: String) -> some View {
        Group {
            Spacer(minLength: Self.spacing)
            Text(duration)
                .font(.allo(Self.lengthPoints, weight: Self.lengthWeight))
                .foregroundStyle(ink.opacity(0.6))
                .fixedSize()
        }
    }
}

private final class Paint: Sendable {
    let faint: Color
    let fill: Color
    let block: Color
    let ink: Color
    let label: Color
    let onFaint: Color

    private static let purple = Color(0x8F5BE0)

    private static func isPurple(_ color: Color) -> Bool {
        var (hue, saturation) = (CGFloat.zero, CGFloat.zero)
        UIColor(color).getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
        return saturation > 0.2 && (243...300).contains(hue * 360)
    }

    init(_ hex: UInt32) {
        let faint = Color(hex)
        let base = Self.isPurple(faint) ? faint.mix(with: Self.purple, by: 0.7) : faint
        func amount(_ name: String, _ builtIn: Double) -> Double { liveDesign.number(name, builtIn, in: 0...1) }
        func mixed(_ light: Color, _ amount: Double, dark: Color, _ darkAmount: Double) -> Color {
            Color(light: base.mix(with: light, by: amount), dark: base.mix(with: dark, by: darkAmount))
        }
        self.faint = faint
        let shade = amount("eventDepth", 0.5)
        fill = mixed(.white, 0.8, dark: .darkCanvas, (1 + shade) / 2)
        block = mixed(.white, 0.64, dark: .darkCanvas, shade)
        ink = mixed(.black, 0.55, dark: .white, amount("eventText", 0.72))
        label = mixed(.black, 0.35, dark: .white, 0.4)
        let color = faint.resolve(in: EnvironmentValues())
        let luminance = 0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
        onFaint = 1.05 / (luminance + 0.05) < 3 ? .darkInk : .white
    }
}

private struct Stripes: View {
    let tone: Tone
    let shape: RoundedRectangle
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        shape.fill(ImagePaint(image: Image(uiImage: tone.stripes(scheme)))).hotReload()
    }
}

enum Grid {
    static let edge: CGFloat = 3
    static let mark: CGFloat = 14
    static let bar: CGFloat = 10
    static let slot: CGFloat = mark + 8
    static let trail: CGFloat = 10
}

func barHeight(_ block: CGFloat) -> CGFloat { block - 2 * min(4.5, block * 0.14) }
