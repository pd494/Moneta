import Foundation

public enum ICalendarCodec {
    public static func decode(_ text: String, calendar: CalendarID, defaultZone: TimeZone) throws(InterchangeError) -> ImportReport {
        try ICalendarReader(calendar: calendar, defaultZone: defaultZone).read(text)
    }

    public static func encode(_ events: [Event], calendarName: String, stamp: Date = .now) -> String {
        ICalendarWriter(stamp: stamp).write(events, calendarName: calendarName)
    }
}
