import Moneta
import SwiftUI

struct SearchScreen: View {
    static let recentKey = "recentSearches"
    private static let mostRecent = 8
    private static let side: CGFloat = 16

    private struct Source: Equatable {
        let version: Int
        let events: Int
        let todos: Int
    }

    private struct Ask: Equatable {
        let text: String
        let index: UUID?
    }

    let showTodos: () -> Void
    let close: () -> Void
    @AppStorage(recentKey) private var recent = ""
    @State private var text = ""
    @State private var index: SearchIndex?
    @State private var results: SearchResults?
    @State private var position = ScrollPosition(edge: .top)
    @FocusState private var typing: Bool

    private var recents: [String] { recent.split(separator: "\n").map(String.init) }

    var body: some View {
        VStack(spacing: 0) {
            field
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if SearchQuery(text).isEmpty {
                        recentSearches
                    } else if let results {
                        if results.isEmpty { nothing(results.query) } else { found(results) }
                    }
                }
                .padding(.horizontal, Self.side - 6)
                .padding(.bottom, 24)
            }
            .scrollPosition($position)
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.canvas)
        .accessibilityAddTraits(eventStore.opened == nil ? .isModal : [])
        .task { typing = true }
        .task(id: Source(version: eventStore.drawn.version, events: eventStore.drawn.rows.count, todos: todoStore.todos.count)) {
            let shown = Set(eventStore.loaded.calendars.filter(eventStore.isShown).map(\.id))
            let built = await Self.index(eventStore.loaded, shown, todoStore.todos, eventStore.drawn.zone)
            if !Task.isCancelled { index = built }
        }
        .task(id: Ask(text: text, index: index?.id)) {
            guard let index, let found = await Self.search(index, SearchQuery(text)), !Task.isCancelled else { return }
            results = found
        }
        .onChange(of: text) { position.scrollTo(edge: .top) }
        .hotReload()
    }

    @concurrent private static func index(_ loaded: LoadedCalendars, _ shown: Set<String>, _ todos: [Todo], _ zone: TimeZone) async -> SearchIndex {
        SearchIndex(events: loaded.events.filter { shown.contains($0.calendar ?? "") }, todos: todos, zone: zone)
    }

    @concurrent private static func search(_ index: SearchIndex, _ query: SearchQuery) async -> SearchResults? {
        index.results(for: query)
    }

    private var field: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.soft)
                    .accessibilityHidden(true)
                TextField("", text: $text, prompt: Text("Search events and to-dos").foregroundStyle(Color.hint))
                    .font(.row)
                    .foregroundStyle(Color.cardInk)
                    .tint(.violet)
                    .focused($typing)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(remember)
                    .accessibilityLabel("Search events and to-dos")
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color.hint)
                            .frame(width: 32, height: 40)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, text.isEmpty ? 12 : 4)
            .frame(height: 40)
            .background(Color.cardInk.opacity(0.06), in: .capsule)
            Button("Cancel", action: close)
                .font(.rowValue)
                .foregroundStyle(Color.violet)
                .frame(height: 44)
                .contentShape(.rect)
                .buttonStyle(PressStyle())
        }
        .padding(.horizontal, Self.side)
        .padding(.bottom, 6)
    }

    @ViewBuilder private var recentSearches: some View {
        if !recents.isEmpty {
            HStack {
                heading("Recent")
                Spacer()
                Button("Clear") { recent = "" }
                    .font(.allo(14, weight: 600))
                    .foregroundStyle(Color.muted)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Clear recent searches")
            }
            .padding(.trailing, 6)
            ForEach(recents, id: \.self) { search in
                OptionRow(title: search) {
                    Image(systemName: "clock").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.soft)
                } action: { text = search }
            }
        }
    }

    private func nothing(_ query: SearchQuery) -> some View {
        Text("Nothing found for \u{201C}\(query.text)\u{201D}.")
            .font(.row)
            .foregroundStyle(Color.muted)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.top, 48)
    }

    @ViewBuilder private func found(_ results: SearchResults) -> some View {
        days(results.upcoming, results.query)
        if !results.todos.isEmpty {
            heading("To-dos")
            ForEach(results.todos) { todo in
                let done = todoStore.isDone(todo)
                SearchRow(title: todo.title, detail: todoStore.category(of: todo)?.name, struck: done, query: results.query) {
                    Image(systemName: done ? "checkmark.square" : "square").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.soft)
                } action: {
                    remember()
                    showTodos()
                }
            }
        }
        if !results.earlier.isEmpty {
            heading("Earlier")
            days(results.earlier, results.query)
        }
    }

    private func days(_ days: [SearchResults.Day], _ query: SearchQuery) -> some View {
        ForEach(days) { day in
            Text(name(day.date))
                .font(.allo(13, weight: 600))
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 6)
                .padding(.top, 16)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
            ForEach(day.hits) { hit in
                let row = CalendarEvent(hit.event, in: eventStore.drawn.zone)
                SearchRow(title: row.label, time: when(row), detail: hit.detail, struck: row.declined, query: query) {
                    Circle().fill(row.tone.faint).frame(width: 10, height: 10)
                } action: {
                    remember()
                    typing = false
                    eventStore.open(hit.event, as: row)
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.allo(17, weight: 700))
            .foregroundStyle(Color.cardInk)
            .padding(.horizontal, 6)
            .padding(.top, 20)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func name(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return calendar.isDate(day, equalTo: .now, toGranularity: .year) ? EventForm.day(day)
            : day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
    }

    private func when(_ row: CalendarEvent) -> String {
        let last = row.allDay ? max(row.end - 1, row.start) : row.end
        if !Calendar.current.isDate(row.start, inSameDayAs: last) { return EventForm.day(row.start) + " \u{2013} " + EventForm.day(last) }
        return row.allDay ? "All day" : EventForm.clock(row.start) + " \u{2013} " + EventForm.clock(row.end)
    }

    private func remember() {
        let search = SearchQuery(text).text
        guard !search.isEmpty else { return }
        recent = ([search] + recents.filter { $0.lowercased() != search.lowercased() }).prefix(Self.mostRecent).joined(separator: "\n")
    }
}

private struct SearchRow<Leading: View>: View {
    let title: String
    var time: String?
    let detail: String?
    let struck: Bool
    let query: SearchQuery
    @ViewBuilder let leading: Leading
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                leading.frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(marked(title, size: 16))
                        .foregroundStyle(Color.cardInk)
                        .strikethrough(struck)
                        .lineLimit(2)
                    HStack(spacing: 0) {
                        if let time { Text(detail == nil ? time : time + " \u{00B7} ").layoutPriority(1) }
                        if let detail { Text(marked(detail, size: 13)) }
                    }
                    .font(.allo(13, weight: 400))
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .opacity(struck ? 0.5 : 1)
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .overlay(alignment: .bottom) { Hairline(inset: 42) }
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .hotReload()
    }

    private func marked(_ text: String, size: CGFloat) -> AttributedString {
        query.pieces(of: text).reduce(into: AttributedString()) { result, piece in
            var part = AttributedString(piece.text)
            part.font = Font.allo(size, weight: piece.matched ? 750 : 400)
            result += part
        }
    }
}
