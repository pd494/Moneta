import Moneta
import SwiftUI

struct PlanTodos: View {
    @Environment(\.dismiss) private var dismiss
    @State private var plans: [TodoPlan] = []
    @State private var skipped: Set<String> = []
    @State private var waiting = false
    @State private var added = 0

    var body: some View {
        VStack(spacing: 0) {
            Text("Time for your to-dos")
                .font(.text(21, weight: 600))
                .foregroundStyle(Color.cardInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 8)
            ScrollView {
                if plans.isEmpty {
                    Text(waiting ? "Nothing fits in your working hours this week." : "Every to-do has a time.")
                        .font(.text(17, weight: 600))
                        .foregroundStyle(Color.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    list
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) { if !plans.isEmpty { bar } }
        }
        .background(Color.canvas)
        .onAppear(perform: fit)
        .onChange(of: eventStore.drawn.version) { fit() }
        .onChange(of: todoStore.revision) { fit() }
        .sensoryFeedback(.selection, trigger: skipped)
        .sensoryFeedback(.success, trigger: added)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .hotReload()
    }

    private var chosen: [TodoPlan] { plans.filter { !skipped.contains($0.id) } }

    private var days: [(day: Date, plans: [TodoPlan])] {
        Dictionary(grouping: plans) { Calendar.current.startOfDay(for: $0.time.start) }.map { ($0, $1) }.sorted { $0.day < $1.day }
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(days, id: \.day) { day, plans in
                VStack(alignment: .leading, spacing: 0) {
                    SectionTitle(EventForm.relativeDay(day)).padding(.horizontal, 6)
                    ForEach(plans) { plan in
                        Choice(title: plan.todo.title, note: FreeTimes.name(of: plan.time), on: !skipped.contains(plan.id), accent: .violetInk) {
                            skipped.formSymmetricDifference([plan.id])
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private var bar: some View {
        let count = chosen.count
        return Button(action: add) {
            Text(count == 1 ? "Add 1 to-do" : "Add \(count) to-dos")
                .font(.text(16, weight: 600))
                .foregroundStyle(count == 0 ? Color.muted : .white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(count == 0 ? .clear : Color.violet, in: .capsule)
                .overlay { Capsule().strokeBorder(Color.rowOff, lineWidth: count == 0 ? 1.5 : 0) }
                .contentShape(.capsule)
        }
        .buttonStyle(PressStyle())
        .disabled(count == 0)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Color.canvas)
    }

    private func fit() {
        guard added == 0 else { return }
        let now = Date.now, range = DateInterval(start: now, end: Calendar.current.date(byAdding: .day, value: 7, to: now)!)
        let todos = todoStore.withoutTime(before: range.end)
        waiting = !todos.isEmpty
        plans = TodoPlan.fit(todos, in: range, busy: eventStore.busy(in: range), hours: preferences.saved.workingHours, zone: .current)
    }

    private func add() {
        let plans = chosen.filter { $0.time.start > .now }
        guard !plans.isEmpty else { return fit() }
        added = plans.count
        for plan in plans { eventStore.block(plan.todo, at: plan.time.start, length: plan.time.duration) }
        dismiss()
    }
}

private extension TodoStore {
    func withoutTime(before end: Date) -> [Todo] {
        let today = Calendar.current.startOfDay(for: .now)
        let planned = Set(eventStore.loaded.events.filter { $0.start.instant(in: .current) >= today }.compactMap(\.todo))
        return todos.filter { todo in
            guard todo.parentId == nil, !isDone(todo), !planned.contains(todo.id) else { return false }
            if case .at? = todo.due { return false }
            return todo.due.map { $0.start < end } ?? true
        }
    }
}
