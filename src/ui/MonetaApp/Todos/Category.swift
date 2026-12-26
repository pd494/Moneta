import Moneta
import SwiftUI

struct Category: Identifiable {
    enum Icon {
        case symbol(String), mark(Mark)
    }

    static let all = Category(id: "all", name: "All", icon: .symbol("tray.full.fill"), tone: Tone(hex: "#6F63D9"))
    static let suggestions = ["Work", "Personal", "Home", "Errands", "Health", "School"]
    private static let tones = ["#5496EE", "#42B780", "#E8AA25", "#E5705A", "#9A84F0"].map(Tone.init)
    private static let symbols = [
        ("briefcase.fill", ["work", "job", "office", "client"]),
        ("person.fill", ["personal", "me", "life"]),
        ("house.fill", ["home", "house", "chores"]),
        ("cart.fill", ["errands", "shopping", "groceries", "buy"]),
        ("heart.fill", ["health", "fitness", "gym"]),
        ("graduationcap.fill", ["school", "class", "classes", "study", "homework"]),
        ("airplane", ["travel", "trip", "trips"]),
        ("dollarsign.circle.fill", ["money", "bills", "finance"]),
        ("lightbulb.fill", ["ideas", "someday"]),
    ]

    let id: String
    let name: String
    let icon: Icon
    let tone: Tone
    var list: String?
    var provider: String?

    static func list(id: String, name: String, index: Int) -> Category {
        let words = name.lowercased().split { !$0.isLetter }.map(String.init)
        let symbol = symbols.first { !$0.1.filter(words.contains).isEmpty }?.0 ?? "tag.fill"
        return Category(id: id, name: name, icon: .symbol(symbol), tone: tones[index % tones.count], list: id)
    }

    static func provider(_ provider: String) -> Category {
        provider == "linear"
            ? Category(id: provider, name: "Linear", icon: .mark(.linear), tone: Tone(hex: "#5E6AD2"), provider: provider)
            : Category(id: provider, name: "GitHub", icon: .mark(.pullRequest), tone: Tone(hex: "#8250DF"), provider: provider)
    }

    func holds(_ todo: Todo) -> Bool {
        if let list { return todo.listId == list }
        return provider == nil || todo.provider == provider
    }
}

struct CategoryIcon: View {
    let category: Category
    let size: CGFloat

    var body: some View {
        Group {
            switch category.icon {
            case .symbol(let name): Image(systemName: name).font(.system(size: size, weight: .semibold))
            case .mark(let mark): mark.fill(style: FillStyle(eoFill: true)).frame(width: size + 1, height: size + 1)
            }
        }
        .accessibilityHidden(true)
    }
}

struct CategoryTabs: View {
    private static let height: CGFloat = 34
    private static let fade: CGFloat = 18

    let panes: Panes
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(todoStore.categories) { tab($0) }
                    new
                }
                .padding(.leading, TodoList.side)
                .padding(.trailing, Self.fade)
            }
            .scrollIndicators(.hidden)
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fade)
                }
            }
            .onChange(of: todoStore.category.id) { _, id in withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id) } }
        }
        .sensoryFeedback(.selection, trigger: todoStore.carried?.category) { _, category in category != nil }
        .hotReload()
    }

    private var new: some View {
        Button { (panes.adding, panes.naming) = (false, true) } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                Text("Category")
            }
            .font(.allo(14, weight: 600))
            .foregroundStyle(Color.hint)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("New category")
    }

    private func tab(_ category: Category) -> some View {
        let selected = todoStore.category.id == category.id
        let target = todoStore.carried?.category == category.id
        let count = category.id == Category.all.id ? 0 : todoStore.open(in: category)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { todoStore.selected = category.id }
        } label: {
            HStack(spacing: 6) {
                CategoryIcon(category: category, size: 13)
                    .foregroundStyle(selected || target ? category.tone.faint : Color.soft)
                Text(category.name).foregroundStyle(selected || target ? category.tone.ink : Color.muted)
                if count > 0 {
                    Text(count, format: .number).foregroundStyle(selected || target ? category.tone.ink.opacity(0.6) : Color.hint)
                }
            }
            .font(.allo(14, weight: 600))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: Self.height)
            .background {
                if selected { Capsule().fill(category.tone.fill).matchedGeometryEffect(id: "selected", in: pill) }
                if target { Capsule().fill(category.tone.block) }
            }
            .scaleEffect(target && !reduceMotion ? 1.12 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.45), value: target)
            .frame(height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { todoStore.tabs[category.id] = $0 }
        .contextMenu {
            if category.list != nil {
                Button("Remove category", systemImage: "trash", role: .destructive) { todoStore.remove(category) }
            }
        }
        .accessibilityLabel(category.name)
        .accessibilityValue(count > 0 ? "\(count) open" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct NewCategory: View {
    let panes: Panes
    @State private var name = ""
    @FocusState private var focused: Bool

    private var suggestions: [String] {
        Category.suggestions.filter { name in !todoStore.categories.contains { $0.name.lowercased() == name.lowercased() } }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CategoryIcon(category: .list(id: "", name: name, index: todoStore.lists.count), size: 17)
                    .foregroundStyle(Category.list(id: "", name: name, index: todoStore.lists.count).tone.faint)
                    .frame(width: 22)
                TextField("New category", text: $name)
                    .font(.allo(16, weight: 500))
                    .foregroundStyle(Color.cardInk)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { add(name) }
                    .padding(.vertical, 16)
                Button { panes.naming = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Close")
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            if !suggestions.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            let category = Category.list(id: "", name: suggestion, index: todoStore.lists.count)
                            Button { add(suggestion) } label: {
                                HStack(spacing: 6) {
                                    CategoryIcon(category: category, size: 12)
                                    Text(suggestion).font(.allo(14, weight: 600))
                                }
                                .foregroundStyle(category.tone.ink)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(category.tone.fill, in: .capsule)
                                .frame(height: 44)
                                .contentShape(.rect)
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .scrollIndicators(.hidden)
                .padding(.bottom, 8)
            }
        }
        .floatingCard()
        .onAppear { focused = true }
        .hotReload()
    }

    private func add(_ name: String) {
        todoStore.addCategory(name)
        panes.naming = false
    }
}

extension View {
    func floatingCard() -> some View {
        background(.white, in: .rect(cornerRadius: 26, style: .continuous))
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
            .padding(8)
    }
}
