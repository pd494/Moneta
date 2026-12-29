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
    let ink: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let toggle: (EventEditor.Panel) -> Void
    let edit: (() -> Void) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !editable {
                if !form.location.isEmpty || form.meet || call != nil {
                    details
                } else if owned {
                    AddRow(symbol: "mappin.and.ellipse", prompt: "Add a place or link") { edit { toggle(.place) } }
                }
            } else if open == .place {
                PlaceSearch(location: $form.location, query: $query, accent: accent, focus: focus, close: { toggle(.place) }) { video }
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
                address
                    .contentShape(.rect)
                    .multilineTextAlignment(.leading)
                    .onTapGesture { toggle(.place) }
                    .contextMenu { if !form.location.isEmpty { Button("Copy address", systemImage: "doc.on.doc", action: copy) } }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "Copy address", copy)
                video
            }
        }
    }

    private func copy() {
        UIPasteboard.general.string = form.location
    }

    private var address: some View {
        VStack(alignment: .leading, spacing: 1) {
            if form.location.isEmpty {
                RowText("Add a place or link", on: false)
            } else {
                let place = EventForm.Place(form.location)
                Text(place.name)
                    .font(.rowValue)
                    .foregroundStyle(Color.cardInk)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                if let detail = place.detail {
                    Text(detail)
                        .font(.text(13, weight: 400))
                        .foregroundStyle(Color.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if form.meet, meetLink == nil {
                Text("Meet link added on save")
                    .font(.text(13, weight: 600))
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
                    if !form.location.isEmpty {
                        let place = EventForm.Place(form.location)
                        CopyText(text: [place.name, place.detail].compactMap(\.self).joined(separator: "\n"), font: .text(14, weight: 400), accent: ink, heading: .text(15, weight: 600))
                    }
                    if form.meet { CopyText(text: meetLink ?? "Google Meet", font: .text(14, weight: 400), accent: ink) }
                    if form.location.isEmpty, !form.meet, let call { CopyText(text: call.absoluteString, font: .text(14, weight: 400), accent: ink) }
                }
                .padding(.top, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let call {
                    Link(destination: call) { Text("Join").pill(accent) }.frame(height: 24)
                }
                if !MeetingLink.remove(from: form.location).isEmpty, let maps {
                    Link(destination: maps) {
                        Image(systemName: "arrow.turn.up.right").pill(accent)
                    }
                    .padding(.vertical, -5)
                    .accessibilityLabel("Open in Maps")
                }
            }
        }
    }

    private var maps: URL? {
        URL(string: "https://maps.apple.com/")?.appending(queryItems: [URLQueryItem(name: "q", value: MeetingLink.remove(from: form.location))])
    }

    private var video: some View {
        let on = form.meet || form.link != nil, own = preferences.saved.meetingLink.flatMap(URL.init), name = Self.name(form.meet ? nil : form.link ?? own)
        return Button { withAnimation(.change, toggleCall) } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "video.fill" : "video").font(.symbol(12, weight: .bold))
                Text(name)
                if on { Image(systemName: "xmark").font(.symbol(10, weight: .bold)) }
            }
            .pill(on ? accent : Color.muted, fill: on ? nil : Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .contextMenu { if own != nil, !on { Button("Google Meet", systemImage: "video") { withAnimation(.change) { form.meet = true } } } }
        .padding(.vertical, -5)
        .accessibilityLabel("\(on ? "Remove" : "Add") \(name) link")
    }

    private static func name(_ link: URL?) -> String {
        guard let link else { return "Meet" }
        return MeetingLink.service(of: link) ?? "Link"
    }

    private func toggleCall() {
        if form.meet { return form.meet = false }
        if open == .place { form.location = query.trimmingCharacters(in: .whitespaces) }
        if form.link == nil { form.addCall() } else { form.location = MeetingLink.remove(from: form.location) }
        if open == .place { query = form.location }
    }
}
