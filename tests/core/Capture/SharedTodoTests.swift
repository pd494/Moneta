import Foundation
import Testing

@testable import Moneta

struct SharedTodoTests {
    private let link = URL(string: "https://www.example.com/article?id=1")!

    @Test func pageKeepsItsTitleAndLink() {
        let todo = SharedTodo(text: "How to pack light", link: link)
        #expect(todo.title == "How to pack light")
        #expect(todo.notes == link.absoluteString)
    }

    @Test func bareLinkIsNamedAfterItsSite() {
        for text in [nil, "", link.absoluteString] {
            let todo = SharedTodo(text: text, link: link)
            #expect(todo.title == "example.com")
            #expect(todo.notes == link.absoluteString)
        }
    }

    @Test func firstLineIsTheTitle() {
        let todo = SharedTodo(text: "\n Buy milk \n\nand eggs\nand bread", link: nil)
        #expect(todo.title == "Buy milk")
        #expect(todo.notes == "and eggs\nand bread")
        #expect(SharedTodo(text: "Buy milk", link: nil).notes == nil)
    }

    @Test func longTextStaysWhole() {
        let text = String(repeating: "word ", count: 100).trimmingCharacters(in: .whitespaces)
        let todo = SharedTodo(text: text, link: nil)
        #expect(todo.title.count <= 161)
        #expect(todo.notes == text)
    }

    @Test func savedOnesWaitInOrder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(SharedTodo.waiting(in: folder).isEmpty)
        let todos = ["One", "Two", "Three"].map { SharedTodo(text: $0, link: nil) }
        for (index, todo) in todos.enumerated() { try todo.save(in: folder, at: Date(timeIntervalSince1970: Double(index))) }
        let waiting = SharedTodo.waiting(in: folder)
        #expect(waiting.map(\.todo) == todos)
        try FileManager.default.removeItem(at: waiting[0].file)
        #expect(SharedTodo.waiting(in: folder).map(\.todo) == Array(todos.dropFirst()))
    }
}
