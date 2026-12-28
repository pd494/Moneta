import SwiftUI

struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 11
    var weight: Font.Weight = .bold
    var ink: Color = .soft
    var width: CGFloat = 44
    var height: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.symbol(size, weight: weight)).foregroundStyle(ink).frame(width: width, height: height).contentShape(.rect)
        }
        .accessibilityLabel(label)
    }
}

struct ClearButton: View {
    var label = "Clear search"
    var height: CGFloat = 32
    let action: () -> Void

    var body: some View { IconButton(symbol: "xmark.circle.fill", label: label, size: 16, width: 32, height: height, action: action) }
}
