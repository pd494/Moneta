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

    @State private var asking = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !editable {
                if !form.location.isEmpty || form.meet || call != nil {
                    details
                } else if owned {
                    AddRow(symbol: "mappin.and.ellipse", prompt: "Add a place") { edit { toggle(.place) } }
                }
            } else if open == .place {
                PlaceSearch(location: $form.location, query: $query, prompt: asking ? "Paste your Zoom link" : "Add a place or link", accent: accent, focus: focus, close: { toggle(.place) }) { if query.isEmpty || form.callName != nil { calls } }
                    .transition(.opacity)
            } else {
                field
            }
        }
        .clipped()
        .onChange(of: open) { if open != .place { keepAsked() } }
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
                calls
            }
        }
    }

    private func copy() {
        UIPasteboard.general.string = form.location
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
                        .font(.text(13, weight: 400))
                        .foregroundStyle(Color.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if form.meet ? meetLink == nil : form.zoom && form.link == nil {
                Text("\(form.zoom ? "Zoom" : "Meet") link added on save")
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

    @ViewBuilder private var calls: some View {
        if let name = form.callName {
            callButton(name, on: true, run: removeCall)
        } else {
            let own = accountStore.makesZoomLinks ? nil : preferences.saved.meetingLink.flatMap(URL.init), first = own.map { MeetingLink.service(of: $0) ?? "Link" } ?? "Zoom"
            HStack(spacing: 6) {
                callButton(first, on: false, run: addCall)
                if first != "Meet", !form.onPhone { callButton("Meet", on: false) { form.meet = true } }
            }
        }
    }

    private func callButton(_ name: String, on: Bool, run: @escaping () -> Void) -> some View {
        Button { withAnimation(.change, run) } label: {
            HStack(spacing: 6) {
                if on { Image(systemName: "video.fill").font(.symbol(12, weight: .bold)) }
                Text(name).lineLimit(1).fixedSize()
                if on { Image(systemName: "xmark").font(.symbol(10, weight: .bold)) }
            }
            .pill(on ? accent : Color.muted, fill: on ? nil : Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .padding(.vertical, -5)
        .accessibilityLabel("\(on ? "Remove" : "Add") \(name) link")
    }

    private func addCall() {
        guard accountStore.makesZoomLinks || preferences.saved.meetingLink != nil else {
            asking = true
            if open != .place { toggle(.place) }
            return
        }
        changePlace { $0.addCall() }
    }

    private func removeCall() {
        changePlace { $0.removeCall() }
    }

    private func changePlace(_ change: (inout EventForm) -> Void) {
        if open == .place { form.location = MeetingLink.keep(from: form.location, in: MeetingLink.complete(query.trimmingCharacters(in: .whitespaces))) }
        change(&form)
        if open == .place { query = MeetingLink.remove(from: form.location) }
    }

    private func keepAsked() {
        if asking, let link = form.link, MeetingLink.service(of: link) != nil { preferences.saved.meetingLink = link.absoluteString }
        asking = false
    }
}
