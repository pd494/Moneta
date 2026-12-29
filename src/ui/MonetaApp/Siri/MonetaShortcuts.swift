import AppIntents

struct MonetaShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.purple

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTodo(),
            phrases: ["Add a to-do in \(.applicationName)", "Add a to-do to \(.applicationName)", "New to-do in \(.applicationName)", "New \(.applicationName) to-do"],
            shortTitle: "Add a To-Do", systemImageName: "checkmark.circle")
        AppShortcut(
            intent: AddEvent(),
            phrases: ["Add an event in \(.applicationName)", "Add an event to \(.applicationName)", "New event in \(.applicationName)", "New \(.applicationName) event"],
            shortTitle: "Add an Event", systemImageName: "calendar.badge.plus")
        AppShortcut(
            intent: ReadDay(),
            phrases: ["What's on \(\.$day) in \(.applicationName)", "What do I have \(\.$day) in \(.applicationName)", "What's on my calendar in \(.applicationName)"],
            shortTitle: "What's On", systemImageName: "sun.max")
        AppShortcut(
            intent: NextEvent(),
            phrases: ["What's next in \(.applicationName)", "What's my next event in \(.applicationName)"],
            shortTitle: "What's Next", systemImageName: "arrow.forward.circle")
        AppShortcut(
            intent: CheckOffTodo(),
            phrases: ["Check off \(\.$todo) in \(.applicationName)", "Complete \(\.$todo) in \(.applicationName)", "Check off a to-do in \(.applicationName)"],
            shortTitle: "Check Off a To-Do", systemImageName: "checklist")
        AppShortcut(
            intent: JoinCall(),
            phrases: ["Join my call in \(.applicationName)", "Join my next call in \(.applicationName)", "Join my next call with \(.applicationName)"],
            shortTitle: "Join My Call", systemImageName: "video")
        AppShortcut(
            intent: OpenDay(),
            phrases: ["Open a day in \(.applicationName)", "Show a day in \(.applicationName)"],
            shortTitle: "Open a Day", systemImageName: "calendar")
    }
}
