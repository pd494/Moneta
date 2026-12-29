import Moneta
import SwiftUI

struct FileRow: View {
    let file: Event.Attachment
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { if let url = URL(string: file.fileUrl) { openURL(url) } } label: {
            Line(symbol: "paperclip") { RowText(file.title ?? "Attached file") }.contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("Opens the file")
        .hotReload()
    }
}
