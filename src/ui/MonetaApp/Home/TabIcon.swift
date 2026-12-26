import SwiftUI

struct TabIcon: View {
    private static let canvas = CGSize(width: 27, height: 30)
    private static var images: [String: UIImage] = [:]

    let tab: Panes.Tab
    let day: Int
    let selected: Bool
    let scale: CGFloat

    static func image(_ tab: Panes.Tab, day: Int, selected: Bool, scale: CGFloat) -> UIImage? {
        let key = "\(tab) \(day) \(selected) \(scale)"
        if let image = images[key] { return image }
        let renderer = ImageRenderer(content: TabIcon(tab: tab, day: day, selected: selected, scale: scale).environment(\.colorScheme, .light))
        renderer.scale = 3
        images[key] = renderer.uiImage?.withRenderingMode(.alwaysOriginal)
        return images[key]
    }

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            switch tab {
            case .calendar: calendar(in: context)
            case .todos: todos(in: context)
            }
        }
        .frame(width: Self.canvas.width * scale, height: Self.canvas.height * scale)
        .hotReload()
    }

    private var strong: Color { selected ? .violet : Color(0x8E8E93) }
    private var light: Color { selected ? Color(0xDCD7FB) : Color(0xE3E3E8) }

    private func calendar(in canvas: GraphicsContext) {
        var context = canvas
        context.rotate(by: .degrees(-7))
        context.clip(to: card(x: -11.5, y: -11, width: 23, height: 22.5))
        context.fill(Path(CGRect(x: -12, y: -12, width: 24, height: 24)), with: .color(light))
        context.fill(Path(CGRect(x: -12, y: -12, width: 24, height: 8.6)), with: .color(strong))
        let number = Text("\(day)").font(.allo(11.5, weight: 800)).foregroundStyle(selected ? Color.violet : .cardInk)
        context.draw(number, at: CGPoint(x: 0, y: 4))
    }

    private func todos(in canvas: GraphicsContext) {
        var context = canvas
        context.rotate(by: .degrees(7))
        context.fill(card(x: -8, y: -12.5, width: 20, height: 21), with: .color(light))
        context.fill(card(x: -11.5, y: -9.5, width: 21, height: 21), with: .color(strong))
        let check = Path { $0.addLines([CGPoint(x: -6, y: 1.2), CGPoint(x: -2.4, y: 4.8), CGPoint(x: 4.4, y: -2.6)]) }
        context.stroke(check, with: .color(.white), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
    }

    private func card(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: 6, style: .continuous)
    }
}
