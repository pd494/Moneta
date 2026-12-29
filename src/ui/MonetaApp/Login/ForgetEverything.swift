import Foundation
import Moneta

@MainActor func forgetEverything() {
    preferences.clear()
    healthStore.clear()
    phoneCalendars.clear()
    phoneReminders.clear()
    eventStore.clear()
    eventAlerts.clear()
    liveEvents.clear()
    calendarStore.clear()
    todoStore.clear()
    contactBook.clear()
    accountStore.clear()
    widgetFeed.clear()
    siriIndex.clear()
    _ = SharedTodo.take()
    popups.dismiss()
    for key in [SearchScreen.recentKey, ZonePicker.recentKey] { UserDefaults.standard.removeObject(forKey: key) }
}
