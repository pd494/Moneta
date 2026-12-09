import MonetaDomain
import Testing

struct EventDetailsColorTests {
    @Test func `palette names map to Google color ids 1 to 11 and back`() {
        #expect(ColorKey(name: "Lavender") == ColorKey("1"))
        #expect(ColorKey(name: "tomato") == ColorKey("11"))
        #expect(ColorKey("7").name == "peacock")
        #expect(ColorKey(name: "teal") == nil)
        #expect(ColorKey("12").name == nil)
    }
}
