import Moneta
import SwiftUI

@objc(ShareScreen) final class ShareScreen: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        Task {
            let host = UIHostingController(rootView: ShareCard(todo: await shared(), cancel: cancel, add: add))
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }
    }

    private func shared() async -> SharedTodo {
        let item = extensionContext?.inputItems.first as? NSExtensionItem
        var text = item?.attributedContentText?.string ?? item?.attributedTitle?.string, link: URL?
        for file in item?.attachments ?? [] {
            if link == nil, file.canLoadObject(ofClass: URL.self) {
                link = await load(URL.self, from: file)
            } else if text?.isEmpty != false, file.canLoadObject(ofClass: String.self) {
                text = await load(String.self, from: file)
            }
        }
        return SharedTodo(text: text, link: link)
    }

    private func load<Value: Sendable & _ObjectiveCBridgeable>(_ type: Value.Type, from file: NSItemProvider) async -> Value? where Value._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { reply in
            _ = file.loadObject(ofClass: type) { value, _ in reply.resume(returning: value) }
        }
    }

    private func cancel() { extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) }

    private func add(_ todo: SharedTodo) throws {
        try todo.save()
        extensionContext?.completeRequest(returningItems: nil)
    }
}

private struct ShareCard: View {
    @State var todo: SharedTodo
    let cancel: () -> Void
    let add: (SharedTodo) throws -> Void
    @State private var failed = false
    @State private var added = false
    @FocusState private var typing: Bool

    private var ready: Bool { !todo.title.allSatisfy(\.isWhitespace) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: cancel) { Text("Cancel").foregroundStyle(Color.muted).frame(minHeight: 44).contentShape(.rect) }
                Spacer()
                Button(action: save) {
                    Text("Add")
                        .foregroundStyle(ready ? .white : Color.muted)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 34)
                        .background(ready ? Color.violet : Color.chipFill, in: .capsule)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .disabled(!ready)
            }
            .font(.allo(15, weight: 600))
            .buttonStyle(.plain)
            TextField("", text: $todo.title, prompt: Text("To-do").foregroundStyle(Color.muted), axis: .vertical)
                .font(.allo(22, weight: 600))
                .foregroundStyle(Color.cardInk)
                .tint(.violet)
                .lineLimit(1...6)
                .focused($typing)
                .submitLabel(.done)
                .onChange(of: todo.title) { _, typed in
                    guard typed.contains(where: \.isNewline) else { return }
                    todo.title = typed.split(whereSeparator: \.isNewline).joined(separator: " ")
                    save()
                }
                .padding(.top, 16)
            if failed || todo.notes != nil {
                Text(failed ? "Couldn't add the to-do." : todo.notes ?? "")
                    .font(.allo(14, weight: 500))
                    .foregroundStyle(failed ? Color.busy : .muted)
                    .lineLimit(3)
                    .padding(.top, 10)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .background(Color.canvas)
        .sensoryFeedback(.success, trigger: added)
        .onAppear { typing = true }
    }

    private func save() {
        guard ready, !added else { return }
        do {
            try add(todo)
            added = true
        } catch {
            failed = true
        }
    }
}
