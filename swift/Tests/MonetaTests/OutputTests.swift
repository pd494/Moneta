import Foundation
import Testing

@testable import Moneta
@testable import MonetaCLI

@Test func printableDropsControlCharactersAndKeepsTabsAndNewlines() {
    #expect(printable("a\u{1B}[31mred\u{07}\u{00}\u{7F}\u{9B}b\tc\r\nd") == "a[31mredb\tc\nd")
}

@Test func oneLineKeepsNewlinesAndTabsVisible() {
    #expect(oneLine("a\nb\r\nc\td") == "a\\nb\\nc\\td")
}

@Test func jsonOutputEscapesControlCharactersAndKeepsTheValue() throws {
    let title = "a\u{01}b\u{1B}[31m\u{7F}c\u{85}d\u{9B}e\nf"
    let text = try jsonText(["title": title])
    for scalar in text.unicodeScalars {
        #expect(scalar == "\n" || (scalar.value > 0x1F && !(0x7F...0x9F).contains(scalar.value)))
    }
    #expect(text.contains("\\u007f"))
    #expect(text.contains("\\u009b"))
    #expect(try JSONDecoder().decode([String: String].self, from: Data(text.utf8)) == ["title": title])
}

@Test func textLineReplacesNewlinesInsideOneFieldAndKeepsTabs() {
    #expect(textLine("a\tb\nc\r\nd\u{2028}e\u{1B}f") == "a\tb\\nc\\nd\\nef")
}
