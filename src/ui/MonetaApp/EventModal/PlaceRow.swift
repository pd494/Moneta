import Moneta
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
                    AddRow(symbol: "mappin.and.ellipse", prompt: "Add a place") { edit { toggle(.place) } }
                }
            } else if open == .place {
                PlaceSearch(location: $form.location, query: $query, accent: accent, focus: focus) { toggle(.place) }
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
            address
                .contentShape(.rect)
                .multilineTextAlignment(.leading)
                .onTapGesture { toggle(.place) }
                .contextMenu { if !place.isEmpty { Button("Copy address", systemImage: "doc.on.doc", action: copy) } }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "Copy address", copy)
        }
    }

    private var place: String { MeetingLink.remove(from: form.location) }

    private func copy() {
        UIPasteboard.general.string = place
    }

    private var address: some View {
        VStack(alignment: .leading, spacing: 1) {
            if place.isEmpty {
                RowText("Add a place", on: false)
            } else {
                let address = EventForm.Place(place)
                Text(address.name)
                    .font(.rowValue)
                    .foregroundStyle(Color.cardInk)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                if let detail = address.detail {
                    Text(detail)
                        .font(.text(13, weight: 400))
                        .foregroundStyle(Color.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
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
                if !place.isEmpty, let maps {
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
        URL(string: "https://maps.apple.com/")?.appending(queryItems: [URLQueryItem(name: "q", value: place)])
    }
}
