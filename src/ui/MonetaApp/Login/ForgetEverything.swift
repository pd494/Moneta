import Foundation

@MainActor func forgetEverything() {
    preferences.clear()
    healthStore.clear()
    phoneCalendars.clear()
    eventStore.clear()
    eventAlerts.clear()
    liveEvents.clear()
    calendarStore.clear()
    todoStore.clear()
    contactBook.clear()
    accountStore.clear()
    issueStore.clear()
    widgetFeed.clear()
    siriIndex.clear()
    popups.dismiss()
    for key in [SearchScreen.recentKey, ZonePicker.recentKey] { UserDefaults.standard.removeObject(forKey: key) }
}
