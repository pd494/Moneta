import SwiftUI

struct Chip: View {
    let text: String
    var on = false
    var dot: Color?
    let accent: Color
    let action: () -> Void

    init(_ text: String, on: Bool = false, dot: Color? = nil, accent: Color, action: @escaping () -> Void) {
        self.text = text
        self.on = on
        self.dot = dot
        self.accent = accent
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(on ? .white : dot).frame(width: 10, height: 10) }
                Text(text).lineLimit(1)
            }
            .font(.allo(14, weight: 600))
            .foregroundStyle(on ? .white : Color.chipInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(on ? accent : Color.chipFill, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: on)
        .hotReload()
    }
}
