import Moneta
import SwiftUI

struct SearchScreen: View {
    private static let before = -30
    private static let after = 180
    private static let most = 40

    let open: (CalendarEvent) -> Void
    let openTodos: () -> Void
    let close: () -> Void
    @State private var query = ""
    @State private var events: [CalendarEvent] = []
    @FocusState private var focused: Bool

    var body: some View {
        let words = query.trimmingCharacters(in: .whitespaces)
        let found = events.filter { words.isEmpty ? $0.start >= .now : $0.label.localizedStandardContains(words) }.prefix(words.isEmpty ? 3 : Self.most)
        let todos = words.isEmpty ? [] : todoStore.todos.filter { $0.title.localizedStandardContains(words) }
        VStack(spacing: 0) {
            field
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if words.isEmpty, !found.isEmpty {
                        Text("Coming up")
                            .font(.allo(13, weight: 600))
                            .foregroundStyle(Color.muted)
                            .padding(.horizontal, 20)
                            .padding(.top, 14)
                            .padding(.bottom, 4)
                    }
                    ForEach(todos) { todo in
                        row(todo.title, detail: "To-do", action: openTodos) { Checkbox(done: todoStore.isDone(todo)) {}.allowsHitTesting(false) }
                    }
                    ForEach(found, id: \.self) { event in
                        row(event.label, detail: event.start.formatted(event.allDay ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().hour().minute())) {
                            open(event)
                        } mark: {
                            Capsule().fill(event.tone.faint).frame(width: 4, height: 22)
                        }
                    }
                    if !words.isEmpty, found.isEmpty, todos.isEmpty {
                        Text("Nothing found")
                            .font(.row)
                            .foregroundStyle(Color.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(Color.canvas)
        .onAppear {
            let today = Calendar.current.startOfDay(for: .now)
            let events = eventStore.events(in: DateInterval(start: Calendar.current.date(byAdding: .day, value: Self.before, to: today)!,
                                                        end: Calendar.current.date(byAdding: .day, value: Self.after, to: today)!))
                .sorted { $0.start < $1.start }
            self.events = events.filter { $0.end >= .now } + events.filter { $0.end < .now }.reversed()
            focused = true
        }
        .hotReload()
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.cardInk)
            TextField("Search events and to-dos", text: $query)
                .font(.allo(16, weight: 500))
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.muted)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Close search")
        }
        .padding(.leading, 12)
        .background(Color.chipFill, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private func row(_ title: String, detail: String, action: @escaping () -> Void, @ViewBuilder mark: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                mark().frame(width: 20)
                Text(title).font(.allo(16, weight: 500)).foregroundStyle(Color.cardInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(detail).font(.allo(13, weight: 500)).foregroundStyle(Color.muted).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .frame(minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}
