import Foundation
import Testing

@testable import Moneta
@testable import MonetaCLI

@Test func printableDropsControlCharactersAndKeepsTabsAndNewlines() {
    #expect(printable("a\u{1B}[31mred\u{07}\u{00}\u{7F}\u{9B}b\tc\r\nd") == "a[31mredb\tc\nd")
    #expect(textLine("a\tb\nc\r\nd\u{2028}e\u{1B}f") == "a\tb\\nc\\nd\\nef")
}

@Test func aFreeTextFieldKeepsNewlinesAndTabsVisible() {
    #expect(textLine(field("a\nb\r\nc\td")) == "a\\nb\\nc\\td")
}

@Test func jsonOutputEscapesControlCharactersAndKeepsTheValue() throws {
    let title = "a\u{01}b\u{7F}c\u{85}d\u{9B}e\nf"
    let text = try jsonText(["title": title])
    #expect(text == #"{"# + "\n" + #"  "title" : "a\u0001b\u007fc\u0085d\u009be\nf""# + "\n}")
    #expect(try JSONDecoder().decode([String: String].self, from: Data(text.utf8)) == ["title": title])
}

@Test func aTabInAFreeTextFieldDoesNotAddAColumn() {
    #expect(textLine(["id", field("Team\tOps")].joined(separator: "\t")).split(separator: "\t").count == 2)
}
