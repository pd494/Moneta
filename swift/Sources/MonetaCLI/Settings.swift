import ArgumentParser
import Foundation
import MonetaCore

struct Settings: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show your calendar settings.",
        subcommands: [Show.self],
        defaultSubcommand: Show.self
    )

    struct Show: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions

        func run() async throws {
            global.output.settings(try await global.open().settings())
        }
    }
}

extension Output {
    func settings(_ settings: ProviderSettings) {
        let json = SettingsJSON(settings)
        if self.json { return emit(json) }
        print("time zone  \(json.timeZone)")
        print("week starts on  \(json.weekStart)")
        print("default event length  \(json.defaultEventMinutes) min")
        print("clock  \(json.clock)")
        print("working hours  \(json.workingHours.isEmpty ? "off" : json.workingHours.joined(separator: ", "))")
    }
}

private struct SettingsJSON: Encodable {
    let timeZone: String
    let weekStart: String
    let defaultEventMinutes: Int
    let clock: String
    let workingHours: [String]

    init(_ settings: ProviderSettings) {
        timeZone = settings.timeZone.identifier
        weekStart = String(describing: settings.weekStart)
        defaultEventMinutes = Int(settings.defaultEventLength / 60)
        clock = settings.clock == .twentyFourHour ? "24-hour" : "12-hour"
        workingHours = (settings.workingHours?.periods ?? []).map { period in
            "\(String(describing: period.day).prefix(3)) \(Self.clock(period.startMinute))-\(Self.clock(period.endMinute))"
        }
    }

    private static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}
