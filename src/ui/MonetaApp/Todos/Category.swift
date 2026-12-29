import Moneta
import SwiftUI

struct Category: Identifiable {
    enum Icon {
        case mark(Mark), emoji(String)
    }

    typealias Look = CategoryLook

    static let plain = Look(tone: "#6F63D9")
    static let all = Category(id: "all", name: "All", icon: .emoji("🗂️"), tone: Tone(hex: plain.tone))
    static let completed = Category(id: "completed", name: "Completed", icon: .emoji("✅"), tone: Tone(hex: "#42B780"))
    static let reminders = Category(id: "reminders", name: "Reminders", icon: .emoji("📝"), tone: Tone(hex: "#42B780"), provider: "reminders")
    static let tones = EventForm.offered(with: nil)
    static let emoji = ["💼", "🏠", "🛒", "❤️", "🎓", "✈️", "💰", "💡", "🏋️", "📚", "🎨"]
    static let inbox = Category.list(id: Todo.inbox, name: "Inbox", look: plain)
    private static let guesses = [
        ("📥", ["inbox"]),
        ("💼", ["work", "job", "office", "client"]),
        ("🏠", ["home", "house", "chores"]),
        ("🛒", ["errands", "shopping", "groceries", "buy"]),
        ("❤️", ["health", "personal", "me", "life"]),
        ("🏋️", ["fitness", "gym", "workout"]),
        ("🎓", ["school", "class", "classes", "study", "homework"]),
        ("✈️", ["travel", "trip", "trips"]),
        ("💰", ["money", "bills", "finance"]),
        ("💡", ["ideas", "someday"]),
    ]

    let id: String
    let name: String
    let icon: Icon
    let tone: Tone
    var list: String?
    var provider: String?

    static func list(id: String, name: String, look: Look) -> Category {
        let words = name.lowercased().split { !$0.isLetter }.map(String.init)
        let guess = guesses.first { !$0.1.filter(words.contains).isEmpty }?.0 ?? "📌"
        return Category(id: id, name: name, icon: .emoji(look.emoji ?? guess), tone: Tone(hex: look.tone), list: id)
    }

    static func provider(_ provider: String) -> Category {
        provider == "linear"
            ? Category(id: provider, name: "Linear", icon: .mark(.linear), tone: Tone(hex: "#5E6AD2"), provider: provider)
            : Category(id: provider, name: "GitHub", icon: .mark(.pullRequest), tone: Tone(hex: "#8250DF"), provider: provider)
    }

    var short: String { name.count > 20 ? name.prefix(18).trimmingCharacters(in: .whitespaces) + "…" : name }

    func holds(_ todo: Todo) -> Bool {
        if let list { return todo.listId == list && (list != Todo.inbox || todo.provider == nil) }
        if let provider { return todo.provider == provider }
        return id == Self.all.id
    }
}

struct CategoryIcon: View {
    let category: Category
    let size: CGFloat

    var body: some View {
        Group {
            switch category.icon {
            case .mark(let mark): mark.fill(style: FillStyle(eoFill: true)).frame(width: size + 1, height: size + 1)
            case .emoji(let emoji): Text(emoji).font(.system(size: size)).fixedSize()
            }
        }
        .accessibilityHidden(true)
    }
}

struct CategoryTabs: View {
    private struct Held {
        let id: String
        let ids: [String]
        let from: Int
        let start: CGFloat
        var finger: CGFloat
        var slot: Int
        var shift: CGFloat = 0
        var lifted = true
    }

    private struct Strip: Equatable {
        var x: CGFloat = 0
        var end: CGFloat = 0
    }

    static let height: CGFloat = 34
    static let row: CGFloat = 44
    private static let fade: CGFloat = 18
    private static let gap: CGFloat = 2
    private static let give: CGFloat = 12
    private static let edge: CGFloat = 36

    let panes: Panes
    @State private var editing: String?
    @State private var held: Held?
    @State private var strip = Strip()
    @State private var bounds = CGRect.zero
    @State private var position = ScrollPosition(edge: .leading)
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: Self.gap) {
                    ForEach(todoStore.categories) { tab($0) }
                    last
                        .padding(.trailing, Self.fade)
                        .id("new")
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { _ in
                            if panes.naming { withAnimation(quick) { proxy.scrollTo("new", anchor: .trailing) } }
                        }
                }
                .padding(.leading, TodoList.side)
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(held?.lifted == true)
            .scrollPosition($position)
            .onScrollGeometryChange(for: Strip.self, of: { Strip(x: $0.contentOffset.x, end: max($0.contentSize.width - $0.containerSize.width, 0)) }) { _, moved in
                strip = moved
                follow()
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { bounds = $0 }
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fade)
                }
            }
            .onChange(of: todoStore.status, initial: true) { proxy.scrollTo(todoStore.category.id) }
            .onChange(of: todoStore.category.id) { _, id in withAnimation(quick) { proxy.scrollTo(id) } }
        }
        .task(id: pull) { await scroll() }
        .onChange(of: held == nil) { panes.sorting = held != nil }
        .sensoryFeedback(.selection, trigger: todoStore.carried?.category) { _, category in category != nil }
        .sensoryFeedback(.impact(weight: .medium), trigger: held?.id) { _, id in id != nil }
        .sensoryFeedback(.selection, trigger: held?.slot) { old, new in old != nil && new != nil }
        .hotReload()
    }

    private var quick: Animation? { reduceMotion ? nil : .change }

    @ViewBuilder private var last: some View {
        if panes.naming {
            NewCategory(panes: panes)
        } else {
            new
        }
    }

    private var new: some View {
        Button { withAnimation(quick) { panes.naming = true } } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.symbol(11, weight: .bold))
                Text("Category")
            }
            .font(.text(14, weight: 600))
            .foregroundStyle(Color.muted)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("New category")
    }

    private func tab(_ category: Category) -> some View {
        let selected = todoStore.category.id == category.id
        let count = open(in: category)
        return face(category, selected: selected, count: count)
            .onTapGesture { press(category) }
            .gesture(LongPress(enabled: !panes.naming, inWindow: true) { state, point in drag(category, state, to: point.x) })
            .popover(isPresented: Binding(get: { editing == category.id }, set: { if !$0, editing == category.id { editing = nil } })) {
                EditCategory(category: category) {
                    editing = nil
                    todoStore.remove(category)
                }
                .presentationCompactAdaptation(.popover)
            }
            .offset(x: shift(of: category))
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { todoStore.tabs[category.id] = $0 }
            .zIndex(held?.id == category.id ? 1 : 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(category.name)
            .accessibilityValue(count > 0 ? "\(count) open" : "")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { press(category) }
            .accessibilityActions { actions(category) }
    }

    private func open(in category: Category) -> Int {
        switch category.id {
        case Category.all.id: 0
        case Category.reminders.id: phoneReminders.items.count { !phoneReminders.done.contains($0.id) }
        default: todoStore.open(in: category)
        }
    }

    private func face(_ category: Category, selected: Bool, count: Int) -> some View {
        let target = todoStore.carried?.category == category.id
        let moving = held?.id == category.id
        let lifted = moving && held?.lifted == true
        let lit = selected || target
        return HStack(spacing: 6) {
            CategoryIcon(category: category, size: 13)
                .foregroundStyle(lit ? category.tone.faint : Color.soft)
            Text(category.short).foregroundStyle(lit ? category.tone.ink : Color.muted)
            if count > 0 {
                Text(count, format: .number).foregroundStyle(lit ? category.tone.ink.opacity(0.6) : Color.muted)
            }
        }
        .font(.text(14, weight: 600))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background {
            if moving { Capsule().fill(Color.canvas) }
            if selected { Capsule().fill(category.tone.fill).matchedGeometryEffect(id: "selected", in: pill) }
            if target { Capsule().fill(category.tone.block) }
        }
        .scaleEffect(target && !reduceMotion ? 1.12 : 1)
        .animation(.pop, value: target)
        .scaleEffect(lifted && !reduceMotion ? 1.06 : 1)
        .frame(height: 44)
        .contentShape(.rect)
    }

    @ViewBuilder private func actions(_ category: Category) -> some View {
        let all = todoStore.categories
        if category.list != nil { Button("Edit") { editing = category.id } }
        if let index = all.firstIndex(where: { $0.id == category.id }) {
            if index > 0 { Button("Move left") { move(category, to: index - 1) } }
            if index < all.count - 1 { Button("Move right") { move(category, to: index + 1) } }
        }
    }

    private func press(_ category: Category) {
        if todoStore.category.id == category.id {
            if category.list != nil { editing = category.id }
        } else {
            withAnimation(quick) { todoStore.selected = category.id }
        }
    }

    private func move(_ category: Category, to index: Int) {
        withAnimation(quick) { todoStore.reorder(category.id, to: index, among: todoStore.categories) }
    }

    private func drag(_ category: Category, _ state: UIGestureRecognizer.State, to x: CGFloat) {
        switch state {
        case .began:
            commit()
            let ids = todoStore.categories.map(\.id)
            guard let index = ids.firstIndex(of: category.id) else { return }
            withAnimation(quick) { held = Held(id: category.id, ids: ids, from: index, start: x + strip.x, finger: x, slot: index) }
        case .changed:
            held?.finger = x
            follow()
        case .ended:
            settle()
        default:
            if let from = held?.from { held?.slot = from }
            settle()
        }
    }

    private func follow() {
        guard var moved = held, moved.lifted else { return }
        let slots = moved.ids.indices
        let low = rest(at: slots.lowerBound, from: moved.from) - Self.give, high = rest(at: slots.upperBound - 1, from: moved.from) + Self.give
        moved.shift = min(max(moved.finger + strip.x - moved.start, low), high)
        held = moved
        let nearest = slots.min { abs(rest(at: $0, from: moved.from) - moved.shift) < abs(rest(at: $1, from: moved.from) - moved.shift) }
        guard let nearest, nearest != moved.slot else { return }
        moved.slot = nearest
        withAnimation(quick) { held = moved }
    }

    private func settle() {
        guard var landed = held, landed.lifted else { return }
        landed.lifted = false
        landed.shift = rest(at: landed.slot, from: landed.from)
        withAnimation(reduceMotion ? nil : .pop, completionCriteria: .removed) { held = landed } completion: {
            if held?.lifted == false { commit() }
        }
    }

    private func commit() {
        guard let landed = held else { return }
        held = nil
        todoStore.reorder(landed.id, to: landed.slot, among: todoStore.categories)
    }

    private func shift(of category: Category) -> CGFloat {
        guard let held else { return 0 }
        if category.id == held.id { return held.shift }
        guard let index = held.ids.firstIndex(of: category.id) else { return 0 }
        if index > held.from, index <= held.slot { return -span(held.from) }
        if index < held.from, index >= held.slot { return span(held.from) }
        return 0
    }

    private func rest(at slot: Int, from index: Int) -> CGFloat {
        slot < index ? -(slot..<index).reduce(0) { $0 + span($1) } : (index..<slot).reduce(0) { $0 + span($1 + 1) }
    }

    private func span(_ index: Int) -> CGFloat {
        guard let held, held.ids.indices.contains(index) else { return 0 }
        return (todoStore.tabs[held.ids[index]]?.width ?? 0) + Self.gap
    }

    private var pull: CGFloat {
        guard let held, held.lifted, abs(held.shift) > 8 else { return 0 }
        if held.finger < bounds.minX + Self.edge { return -1 }
        return held.finger > bounds.maxX - Self.edge ? 1 : 0
    }

    private func scroll() async {
        while pull != 0, !Task.isCancelled {
            let next = min(max(strip.x + pull * 5, 0), strip.end)
            if next != strip.x { position.scrollTo(x: next) }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}

private struct NewCategory: View {
    let panes: Panes
    @State private var name = ""
    @State private var look = todoStore.nextLook
    @State private var picking = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let category = Category.list(id: "new", name: name, look: look)
        HStack(spacing: 0) {
            Button { picking = true } label: {
                CategoryIcon(category: category, size: 13)
                    .foregroundStyle(category.tone.faint)
                    .frame(width: 26, height: 26)
                    .background(Color.raised, in: .circle)
                    .padding(.leading, 4)
                    .frame(width: 44, height: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Color and emoji")
            .popover(isPresented: $picking) {
                LookPicker(look: look) { look = $0 }
                    .padding(12)
                    .presentationCompactAdaptation(.popover)
            }
            TextField("Name", text: $name, prompt: Text("Name").foregroundStyle(category.tone.ink.opacity(0.45)))
                .font(.text(14, weight: 600))
                .foregroundStyle(category.tone.ink)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(finish)
                .fixedSize()
                .frame(minWidth: 60, alignment: .leading)
                .frame(height: 44)
        }
        .padding(.trailing, 14)
        .background { Capsule().fill(category.tone.fill).frame(height: CategoryTabs.height) }
        .onAppear { focused = true }
        .onChange(of: focused) { _, focused in if !focused, !picking { finish() } }
        .onChange(of: picking) { _, picking in if !picking { focused = true } }
        .onDisappear(perform: finish)
        .hotReload()
    }

    private func finish() {
        let typed = name
        name = ""
        withAnimation(reduceMotion ? nil : .change) { panes.naming = false }
        todoStore.addCategory(typed, look: look)
    }
}

private struct EditCategory: View {
    let category: Category
    let remove: () -> Void
    @State private var name: String

    init(category: Category, remove: @escaping () -> Void) {
        self.category = category
        self.remove = remove
        _name = State(initialValue: category.name)
    }

    var body: some View {
        VStack(spacing: 8) {
            TextField("Name", text: $name)
                .font(.text(16, weight: 600))
                .foregroundStyle(Color.cardInk)
                .submitLabel(.done)
                .onSubmit(rename)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(category.tone.fill, in: .rect(cornerRadius: 12, style: .continuous))
            LookPicker(look: todoStore.look(of: category)) { todoStore.style(category, as: $0) }
            if category.id != Todo.inbox { removal }
        }
        .frame(width: LookPicker.width)
        .padding(12)
        .onDisappear(perform: rename)
        .hotReload()
    }

    private var removal: some View {
        Button(action: remove) {
            HStack(spacing: 6) {
                Image(systemName: "trash").font(.symbol(13, weight: .bold))
                Text("Remove category").font(.text(14, weight: 600))
            }
            .foregroundStyle(Color.nowLine)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("Its to-dos move to \(todoStore.inbox.name)")
    }

    private func rename() {
        todoStore.rename(category, to: name)
    }
}

private struct LookPicker: View {
    private static let cell: CGFloat = 44
    private static let columns = 6
    static let width = cell * CGFloat(columns)

    let look: Category.Look
    let choose: (Category.Look) -> Void

    @State private var typing = false

    private var tone: Tone { Tone(hex: look.tone) }
    private var grid: [GridItem] { Array(repeating: GridItem(.fixed(Self.cell), spacing: 0), count: Self.columns) }
    private var other: String? { look.emoji.flatMap { Category.emoji.contains($0) ? nil : $0 } }

    var body: some View {
        VStack(spacing: 4) {
            LazyVGrid(columns: grid, spacing: 0) {
                ForEach(EventForm.offered(with: look.tone), id: \.hex) { swatch($0.hex, name: $0.name) }
            }
            LazyVGrid(columns: grid, spacing: 0) {
                ForEach(Category.emoji, id: \.self) { icon($0) }
                more
            }
        }
        .frame(width: Self.width)
        .sensoryFeedback(.selection, trigger: look.tone)
        .sensoryFeedback(.selection, trigger: look.emoji)
        .hotReload()
    }

    private func swatch(_ hex: String, name: String) -> some View {
        let chosen = look.tone == hex
        let color = Tone(hex: hex).faint
        return Button { choose(Category.Look(tone: hex, emoji: look.emoji)) } label: {
            Circle()
                .fill(color)
                .frame(width: 24, height: 24)
                .padding(4)
                .overlay { Circle().strokeBorder(color.opacity(chosen ? 1 : 0), lineWidth: 2) }
                .frame(width: Self.cell, height: Self.cell)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func icon(_ emoji: String) -> some View {
        Button { choose(Category.Look(tone: look.tone, emoji: emoji)) } label: {
            Text(emoji).font(.system(size: 22)).modifier(EmojiCell(chosen: look.emoji == emoji, tone: tone, size: Self.cell))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(emoji)
        .accessibilityAddTraits(look.emoji == emoji ? .isSelected : [])
    }

    private var more: some View {
        Button { typing = true } label: {
            Group {
                if let other {
                    Text(other).font(.system(size: 22))
                } else {
                    Image(systemName: "face.smiling").font(.symbol(19, weight: .medium)).foregroundStyle(Color.muted)
                }
            }
            .modifier(EmojiCell(chosen: other != nil, tone: tone, size: Self.cell))
        }
        .buttonStyle(PressStyle())
        .background { EmojiKeyboard(open: $typing) { choose(Category.Look(tone: look.tone, emoji: $0)) }.frame(width: 1, height: 1).opacity(0.02) }
        .accessibilityLabel("More emoji")
    }
}

private struct EmojiCell: ViewModifier {
    let chosen: Bool
    let tone: Tone
    let size: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        content
            .frame(width: 38, height: 38)
            .background(chosen ? tone.fill : .clear, in: shape)
            .overlay { shape.strokeBorder(tone.faint.opacity(chosen ? 1 : 0), lineWidth: 2) }
            .frame(width: size, height: size)
            .contentShape(.rect)
    }
}

private struct EmojiKeyboard: UIViewRepresentable {
    @Binding var open: Bool
    let choose: (String) -> Void

    func makeCoordinator() -> Typist { Typist(self) }

    func makeUIView(context: Context) -> EmojiField {
        let field = EmojiField()
        field.delegate = context.coordinator
        return field
    }

    func updateUIView(_ field: EmojiField, context: Context) {
        context.coordinator.keyboard = self
        if open, !field.isFirstResponder { Task { field.becomeFirstResponder() } }
    }

    final class Typist: NSObject, UITextFieldDelegate {
        var keyboard: EmojiKeyboard

        init(_ keyboard: EmojiKeyboard) {
            self.keyboard = keyboard
        }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString typed: String) -> Bool {
            if let emoji = typed.last, emoji.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }) {
                keyboard.choose(String(emoji))
            }
            return false
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            keyboard.open = false
        }
    }
}

private final class EmojiField: UITextField {
    override var textInputContextIdentifier: String? { "" }
    override var textInputMode: UITextInputMode? { UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode }
}
