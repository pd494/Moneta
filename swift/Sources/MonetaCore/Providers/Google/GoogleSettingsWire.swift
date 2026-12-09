import Foundation

struct GoogleSettingsReply {
    let settings: ProviderSettings

    init(settingsJSON: Data, primaryCalendarJSON: Data) throws(ProviderError) {
        let values = Dictionary(
            (try GoogleJSON.decode(ListWire.self, from: settingsJSON).items ?? []).map { ($0.id, $0.value) }
        ) { $1 }
        let hours = try GoogleJSON.decode(CalendarWire.self, from: primaryCalendarJSON).workingHours
        settings = ProviderSettings(
            timeZone: values["timezone"].flatMap(TimeZone.init(identifier:)) ?? .gmt,
            weekStart: Self.weekStart(values["weekStart"]),
            defaultEventLength: TimeInterval(values["defaultEventLength"].flatMap(Int.init) ?? 60) * 60,
            clock: values["format24HourTime"] == "true" ? .twentyFourHour : .twelveHour,
            workingHours: hours?.domain
        )
    }

    private static func weekStart(_ value: String?) -> Locale.Weekday {
        switch value {
        case "1": .monday
        case "6": .saturday
        default: .sunday
        }
    }
}

private struct ListWire: Decodable {
    struct Setting: Decodable {
        let id: String
        let value: String
    }

    let items: [Setting]?
}

private struct CalendarWire: Decodable {
    let workingHours: WorkingHoursWire?
}

private struct WorkingHoursWire: Decodable {
    struct Period: Decodable {
        let dayOfWeek: String
        let periodStart: Int
        let periodEnd: Int

        var domain: WorkingPeriod? {
            let days: [String: Locale.Weekday] = [
                "monday": .monday, "tuesday": .tuesday, "wednesday": .wednesday, "thursday": .thursday,
                "friday": .friday, "saturday": .saturday, "sunday": .sunday,
            ]
            return days[dayOfWeek].flatMap { try? WorkingPeriod(day: $0, startMinute: periodStart, endMinute: periodEnd) }
        }
    }

    let workingHoursEnabled: Bool?
    let availableTimes: [Period]?

    var domain: WorkingHours? {
        workingHoursEnabled == true ? WorkingHours((availableTimes ?? []).compactMap(\.domain)) : nil
    }
}
