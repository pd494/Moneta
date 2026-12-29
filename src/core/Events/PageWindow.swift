public enum PageWindow {
    private static let reach = 600
    private static let block = 1_000

    public static func pages(around page: Int, today: Int) -> ClosedRange<Int> {
        let middle = today + Int((Double(page - today) / Double(block)).rounded()) * block
        return middle - reach...middle + reach
    }
}
