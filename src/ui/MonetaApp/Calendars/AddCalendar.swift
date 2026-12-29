import Moneta
import SwiftUI

struct NewCalendar: View {
    @State private var name = ""
    @State private var color = EventForm.offered(with: nil)[0].hex
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var dismiss

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let tone = Tone(hex: color)
        SettingPage(title: "New calendar") {
            SettingChoiceCard {
                CalendarNameField(name: $name, tone: tone, focused: $naming, submit: create) {
                    ReadyButton(title: "Create", ready: !typed.isEmpty, tone: tone, action: create)
                }
                CalendarColors(chosen: color) { color = $0 }.padding(.vertical, 4)
            }
        }
        .scrollDismissesKeyboard(.never)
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
        SettingPage(title: "Add a calendar") {
            SettingChoiceCard(footer: "Its owner needs to share it with you first.") {
                HStack(spacing: 8) {
                    AddressField(symbol: "link", prompt: "Email or calendar address", text: $address, typing: $typing, submit: add).lineLimit(1...3)
                        .contentShape(.rect)
                        .onTapGesture { typing = true }
                    ReadyButton(title: "Add", ready: typed.contains("@"), tone: Tone(hex: CalendarColor.usual.hex), action: add)
                }
            }
            if !holidays.isEmpty { SettingChoiceCard("Holidays") { ForEach(holidays, content: holiday) } }
        }
        .scrollDismissesKeyboard(.never)
        .hotReload()
    }

    private func holiday(_ holiday: HolidayCalendar) -> some View {
        let listed = eventStore.loaded.calendars.first { $0.id == holiday.id }
        let on = listed != nil || calendarStore.arriving.contains { $0.id == holiday.id }
        return Choice(title: holiday.name, on: on, accent: Color.violetInk) {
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
