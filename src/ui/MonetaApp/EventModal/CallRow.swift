import Moneta
import SwiftUI

struct CallRow: View {
    static let scrollTarget = "call"

    @Binding var form: EventForm
    @Binding var typed: String
    let meetLink: String?
    let outlook: Bool
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let keepTyping: () -> Void
    @State private var asking = false
    @State private var refused = false

    var body: some View {
        Group {
            if let name = form.callName {
                added(name)
            } else if asking {
                field
            } else {
                PopupMenu(groups: { [services] }) {
                    Line(symbol: "video") {
                        HStack(spacing: 8) {
                            RowText("Add a video call", on: false)
                            Chevron(open: false, accent: accent)
                        }
                    }
                    .contentShape(.rect)
                }
            }
        }
        .id(Self.scrollTarget)
        .hotReload()
    }

    private var services: [PopupChoice] {
        let own = accountStore.makesZoomLinks ? nil : preferences.saved.meetingLink.flatMap(URL.init)
        let name = own.map { MeetingLink.service(of: $0) ?? "Your link" } ?? "Zoom"
        let meet = PopupChoice(title: outlook ? "Teams" : "Google Meet") { withAnimation(.change) { form.meet = true } }
        return name == "Meet" ? [PopupChoice(title: "Google Meet", run: addOwn)] : (form.onPhone ? [] : [meet]) + [PopupChoice(title: name, run: addOwn)]
    }

    private func added(_ name: String) -> some View {
        let made = form.meet && !form.zoom, link = made ? meetLink : form.link?.absoluteString
        return Line(symbol: "video.fill", tint: accent) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    RowText(made ? outlook ? "Teams" : "Google Meet" : name == "Meet" ? "Google Meet" : name)
                    Text(link.map { $0.replacing("https://", with: "") } ?? "Link added on save")
                        .font(.text(13, weight: 400))
                        .foregroundStyle(Color.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                ClearButton(label: "Remove \(name) link") { withAnimation(.change) { form.removeCall() } }.frame(width: 24, height: 24)
            }
        }
    }

    private var field: some View {
        Line(symbol: "video", tint: accent) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    InlineField(text: $typed, prompt: "Paste your Zoom link", accent: accent, focus: focus, field: .call)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onReturn(in: $typed, perform: use)
                    if refused { Text("That isn't a meeting link").font(.text(13, weight: 400)).foregroundStyle(Color.muted) }
                }
                ClearButton(label: "Cancel") { stopAsking() }.frame(width: 24, height: 24)
            }
        }
        .onChange(of: typed) { refused = false }
    }

    private func addOwn() {
        withAnimation(.change) {
            if accountStore.makesZoomLinks || preferences.saved.meetingLink != nil { form.addCall() } else { asking = true }
        }
    }

    private func use(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return stopAsking() }
        guard let link = MeetingLink.read(text) else { return refused = true }
        withAnimation(.change) { form.location = MeetingLink.add(link, to: form.location) }
        EventForm.rememberCall(link)
        stopAsking()
    }

    private func stopAsking() {
        keepTyping()
        (typed, refused) = ("", false)
        withAnimation(.change) { asking = false }
    }
}
