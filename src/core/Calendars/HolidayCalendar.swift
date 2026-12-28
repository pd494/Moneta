public struct HolidayCalendar: Sendable, Identifiable {
    public let id: String
    public let name: String

    public static let all = [
        ("Australia", "australian"), ("Austria", "austrian"), ("Brazil", "brazilian"), ("Canada", "canadian"), ("China", "china"),
        ("Christian holidays", "christian"), ("Denmark", "danish"), ("Finland", "finnish"), ("France", "french"), ("Germany", "german"),
        ("Hong Kong", "hong_kong"), ("India", "indian"), ("Indonesia", "indonesian"), ("Ireland", "irish"), ("Italy", "italian"),
        ("Japan", "japanese"), ("Jewish holidays", "judaism"), ("Malaysia", "malaysia"), ("Mexico", "mexican"), ("Muslim holidays", "islamic"),
        ("Netherlands", "dutch"), ("New Zealand", "new_zealand"), ("Norway", "norwegian"), ("Philippines", "philippines"), ("Poland", "polish"),
        ("Portugal", "portuguese"), ("Singapore", "singapore"), ("South Africa", "sa"), ("South Korea", "south_korea"), ("Spain", "spain"),
        ("Sweden", "swedish"), ("Taiwan", "taiwan"), ("Turkey", "turkish"), ("United Kingdom", "uk"), ("United States", "usa"),
        ("Vietnam", "vietnamese"),
    ].map { HolidayCalendar(id: "en.\($1)#holiday@group.v.calendar.google.com", name: $0) }
}
