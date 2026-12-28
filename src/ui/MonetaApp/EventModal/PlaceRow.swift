import SwiftUI

struct PlaceRow: View {
    @Binding var form: EventForm
    @Binding var query: String
    let meetLink: String?
    let call: URL?
    let open: EventEditor.Panel?
    let owned: Bool
    let editable: Bool
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let toggle: (EventEditor.Panel) -> Void
    let edit: (() -> Void) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !editable {
                if !form.location.isEmpty || form.meet || call != nil {
                    details
                } else if owned {
                    AddRow(symbol: "mappin.and.ellipse", prompt: "Add a place") { edit { toggle(.place) } }
                }
            } else if open == .place {
                PlaceSearch(location: $form.location, query: $query, accent: accent, focus: focus, close: { toggle(.place) }) { meet }
                    .transition(.opacity)
            } else {
                field
            }
        }
        .clipped()
        .hotReload()
    }

    private var field: some View {
        Line(symbol: "mappin.and.ellipse") {
            HStack(alignment: .top, spacing: 12) {
                Button { toggle(.place) } label: { address.contentShape(.rect) }
                    .buttonStyle(PressStyle())
                    .multilineTextAlignment(.leading)
                    .contextMenu {
                        if !form.location.isEmpty {
                            Button("Copy address", systemImage: "doc.on.doc") { UIPasteboard.general.string = form.location }
                        }
                    }
                meet
            }
        }
    }

    private var address: some View {
        VStack(alignment: .leading, spacing: 1) {
            if form.location.isEmpty {
                RowText("Add a place", on: false)
            } else {
                let place = EventForm.Place(form.location)
                Text(place.name)
                    .font(.rowValue)
                    .foregroundStyle(Color.cardInk)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                if let detail = place.detail {
                    Text(detail)
                        .font(.allo(13, weight: 400))
                        .foregroundStyle(Color.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if form.meet, meetLink == nil {
                Text("Meet link added on save")
                    .font(.allo(13, weight: 600))
                    .foregroundStyle(Color.soft)
                    .lineLimit(1)
                    .transition(.opacity)
            }
        }
    }

    private var details: some View {
        Line(symbol: form.location.isEmpty ? "video" : "mappin.and.ellipse") {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if !form.location.isEmpty { CopyText(text: form.location, font: .allo(15, weight: 600), accent: accent) }
                    if form.meet { CopyText(text: meetLink ?? "Google Meet", font: .allo(14, weight: 400), accent: accent) }
                    if form.location.isEmpty, !form.meet, let call { CopyText(text: call.absoluteString, font: .allo(14, weight: 400), accent: accent) }
                }
                .padding(.top, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let call {
                    Link(destination: call) { Text("Join").pill(accent) }.frame(height: 24)
                }
                if !form.location.isEmpty, !form.location.hasPrefix("http"), let maps {
                    Link(destination: maps) {
                        Image(systemName: "arrow.turn.up.right").pill(accent)
                    }
                    .frame(height: 24)
                    .accessibilityLabel("Open in Maps")
                }
            }
        }
    }

    private var maps: URL? {
        URL(string: "https://maps.apple.com/")?.appending(queryItems: [URLQueryItem(name: "q", value: form.location)])
    }

    private var meet: some View {
        Button { withAnimation(.snappy(duration: 0.22)) { form.meet.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: form.meet ? "video.fill" : "video").font(.system(size: 12, weight: .bold))
                Text("Meet")
                if form.meet { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
            }
            .pill(form.meet ? accent : Color.muted, fill: form.meet ? nil : Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .frame(height: 24)
        .accessibilityLabel(form.meet ? "Remove Google Meet" : "Add Google Meet")
    }
}
