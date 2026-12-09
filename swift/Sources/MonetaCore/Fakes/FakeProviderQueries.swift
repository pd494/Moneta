import Foundation

extension FakeCalendarProvider {
    func freeBusy(_ query: FreeBusyQuery) async throws(ProviderError) -> [FreeBusyEntry] {
        state.withLock { state in
            query.subjects.map { subject in
                let calendar = state.calendars.first { calendar in
                    switch subject {
                    case .calendar(let id): calendar.id == id
                    case .person(let email): calendar.isPrimary && email == Self.owner
                    }
                }
                guard let calendar else { return FreeBusyEntry(subject: subject, outcome: .unavailable(.notFound)) }
                return FreeBusyEntry(subject: subject, outcome: .busy(state.busy(in: calendar.id, during: query.window)))
            }
        }
    }

    func settings() async throws(ProviderError) -> ProviderSettings {
        let weekdays: [Locale.Weekday] = [.monday, .tuesday, .wednesday, .thursday, .friday]
        let periods = weekdays.compactMap { try? WorkingPeriod(day: $0, startMinute: 9 * 60, endMinute: 17 * 60) }
        return ProviderSettings(
            timeZone: .gmt, weekStart: .monday, defaultEventLength: 3_600, clock: .twentyFourHour, workingHours: WorkingHours(periods)
        )
    }

    func colors() async throws(ProviderError) -> ColorPalette {
        func palette(_ backgrounds: [String]) -> [PaletteColor] {
            backgrounds.enumerated().compactMap { index, background in
                CalendarColor(background).flatMap { color in
                    CalendarColor("#1d1d1d").map { PaletteColor(key: ColorKey(String(index + 1)), background: color, foreground: $0) }
                }
            }
        }
        return ColorPalette(
            calendar: palette(["#ac725e", "#d06b64", "#f83a22"]), event: palette(["#a4bdfc", "#7ae7bf", "#dbadff"])
        )
    }
}

extension FakeCalendarProvider.State {
    fileprivate func busy(in calendar: CalendarID, during window: DateInterval) -> [DateInterval] {
        let spans = events.values.lazy
            .filter { !$0.isDeleted && $0.event.calendar == calendar && $0.event.availability == .busy }
            .compactMap { stored -> DateInterval? in
                guard case .timed(let range) = stored.event.time else { return nil }
                return DateInterval(start: range.start, end: range.end).intersection(with: window)
            }
            .sorted { $0.start < $1.start }
        return spans.reduce(into: []) { merged, span in
            guard let last = merged.last, span.start <= last.end else { return merged.append(span) }
            merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, span.end))
        }
    }
}
