#if DEBUG
import Moneta

func fixtureTodos(_ data: String) -> [(todo: Todo, done: Bool)] {
    let rows: [(String, Int?, Bool)] = switch data {
    case "empty": []
    case "one": [("Reply to landlord", nil, false)]
    case "many": (1...1284).map { ("Follow up with customer \($0)", $0 % 3 == 0 ? 30 : nil, $0 % 5 == 0) }
    case "worst": worstCase
    default: demo
    }
    return rows.map { (Todo(title: $0, estimateMinutes: $1), $2) }
}

private let demo: [(String, Int?, Bool)] = [
    "Reply to landlord", "Fix event card shadow", "Book flights to Austin", "Review the drag code",
    "Call mom", "Polish month view", "Buy groceries", "Renew passport",
].map { ($0, nil, false) }

private let worstCase: [(String, Int?, Bool)] = [
    ("Send the signed lease addendum and proof of renters insurance to the property manager before Friday", 95, false),
    ("https://example.com/workspaces/acme/projects/q3-launch/docs/9f8e7d6c5b4a?tab=comments", nil, false),
    ("J", 1, false),
    ("مراجعة عقد الإيجار مع نور الهدى عبد الرحمن قبل نهاية الأسبوع", 1440, false),
    ("Gọi lại cho Đặng Thị Ngọc Hân", 30, false),
    ("\u{1F469}\u{1F3FD}\u{200D}\u{1F4BB} Pair with Priya 🦊", nil, false),
    ("Call the dentist\nAsk about the crown\nBring the insurance card", 15, false),
    ("Benachrichtigungseinstellungen überprüfen", 1439, false),
    ("<b>Confirm</b> &amp; **send** Q3 Board Deck — FINAL (revised) v12 [approved by legal].pdf", nil, true),
    ("Buy groceries", nil, false),
    ("Buy groceries", 45, true),
    ("王秀英に電話する", 60, false),
]
#endif
