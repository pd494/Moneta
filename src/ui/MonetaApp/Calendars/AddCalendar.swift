import Moneta
import SwiftUI

struct NewCalendar: View {
    @State private var name = ""
    @State private var color = CalendarColor.usual.hex
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var dismiss

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let tone = Tone(hex: color)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                CalendarNameField(name: $name, tone: tone, focused: $naming, submit: create) {
                    ReadyButton(title: "Create", ready: !typed.isEmpty, tone: tone, action: create)
                }
                CalendarColors(chosen: color) { color = $0 }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.never)
        .calendarPage("New calendar")
        .onAppear { naming = true }
        .hotReload()
    }

    private func create() {
        guard !typed.isEmpty else { return }
        calendarStore.create(name: typed, color: color)
        dismiss()
    }
}

struct AddCalendar: View {
    @Binding var address: String
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    private var typed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let holidays = typed.isEmpty ? HolidayCalendar.all : HolidayCalendar.all.filter { $0.name.localizedStandardContains(typed) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Line(symbol: "link", tint: typing ? Color.violet : .soft) {
                        TextField("", text: $address, prompt: Text("Email or calendar address").font(.row).foregroundStyle(Color.hint), axis: .vertical)
                            .font(.rowValue)
                            .foregroundStyle(Color.cardInk)
                            .tint(Color.violet)
                            .lineLimit(1...3)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($typing)
                            .submitLabel(.done)
                            .onReturn(in: $address) { _ in add() }
                            .accessibilityLabel("Email or calendar address")
                    }
                    ReadyButton(title: "Add", ready: typed.contains("@"), tone: Tone(hex: CalendarColor.usual.hex), action: add)
                }
                Caption("Its owner needs to share it with you first.")
                if !holidays.isEmpty {
                    SectionTitle("Holidays").padding(.horizontal, 6).padding(.top, 16).padding(.bottom, 4)
                    ForEach(holidays, content: holiday)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.never)
        .calendarPage("Add a calendar")
        .hotReload()
    }

    private func holiday(_ holiday: HolidayCalendar) -> some View {
        let listed = eventStore.loaded.calendars.first { $0.id == holiday.id }
        let on = listed != nil || calendarStore.arriving.contains { $0.id == holiday.id }
        return Choice(title: holiday.name, on: on, accent: Color.violet) {
            if let listed { return calendarStore.remove(listed) }
            calendarStore.subscribe(to: holiday.id, name: holiday.name)
        }
    }

    private func add() {
        guard typed.contains("@") else { return }
        calendarStore.subscribe(to: typed, name: typed) { address = "" }
        dismiss()
    }
}

private struct ReadyButton: View {
    let title: String
    let ready: Bool
    let tone: Tone
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .pill(ready ? tone.onFaint : Color.hint, fill: ready ? tone.faint : .clear)
                .overlay { Capsule().strokeBorder(Color.rowOff, lineWidth: ready ? 0 : 1.5) }
        }
        .buttonStyle(PressStyle())
        .disabled(!ready)
        .animation(.easeOut(duration: 0.18), value: ready)
        .hotReload()
    }
}
