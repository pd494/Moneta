import ArgumentParser
import Foundation
import MonetaCore

extension Events {
    struct Import: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Import events from an .ics or .csv file.",
            discussion: "An event whose UID is an event id of this app keeps that id, so importing an export again adds nothing."
        )

        @OptionGroup var global: GlobalOptions
        @Argument(help: "An .ics file, or a .csv file with Subject and Start Date columns.") var file: String
        @Option(help: "Destination calendar id or name. Default: primary.") var cal: String?
        @Flag(help: "Show what would be imported without creating anything.") var dryRun = false

        func run() async throws {
            let source = try InterchangeSource(path: file)
            let moneta = try await global.open()
            let calendar = try await moneta.calendar(named: cal)
            let report = try source.decode(calendar: calendar.id, zone: calendar.timeZone)
            var outcome = ImportOutcome(
                dryRun: dryRun,
                skipped: report.skipped.map { ImportSkip(place: source.place($0.position), reason: $0.reason.message) }
            )
            for imported in report.events {
                var draft = imported.draft
                draft.id = imported.uid.flatMap(EventID.init)
                do {
                    try await create(draft, in: moneta)
                    outcome.imported += 1
                } catch let error as MonetaError {
                    outcome.skipped.append(ImportSkip(place: "\"\(draft.title)\"", reason: error.errorDescription ?? String(describing: error)))
                }
            }
            global.output.importOutcome(outcome)
        }

        private func create(_ draft: EventDraft, in moneta: Moneta) async throws {
            guard !dryRun else {
                if let id = draft.id, await moneta.event(id).first(where: { _ in true }) != nil { throw MonetaError.eventAlreadyExists(id) }
                return
            }
            try await moneta.send(.event(.create(draft)))
        }
    }

    struct Export: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Export the events of a calendar to an .ics file.")

        @OptionGroup var global: GlobalOptions
        @Option(help: "Calendar id or name. Default: primary.") var cal: String?
        @Option(help: "First day or instant. Default: no lower bound.") var from: String?
        @Option(help: "Last day (inclusive) or instant. Default: no upper bound.") var to: String?
        @Option(help: "The file to write.") var out: String

        func run() async throws {
            let start = try from.map { try When.argument($0).startInstant } ?? Date(timeIntervalSince1970: 0)
            let end = try to.map { try When.argument($0).rangeEndInstant } ?? Date(timeIntervalSince1970: 4_102_444_800)
            guard end > start else { throw ValidationError("--to must be after --from.") }
            let moneta = try await global.open()
            let calendar = try await moneta.calendar(named: cal)
            let agenda = await moneta.agenda(in: DateInterval(start: start, end: end)).first { _ in true }
            var seen = Set<EventID>()
            var events: [Event] = []
            for occurrence in agenda?.occurrences ?? [] where occurrence.calendar.id == calendar.id && seen.insert(occurrence.id.event).inserted {
                guard case .instance(let key) = occurrence.id else {
                    events.append(occurrence.event)
                    continue
                }
                events.append(try await moneta.occurrence(key.series).event)
            }
            let text = ICalendarCodec.encode(events, calendarName: calendar.name)
            do {
                try text.write(to: URL(filePath: out), atomically: true, encoding: .utf8)
            } catch {
                throw ValidationError("Could not write \(out): \(error.localizedDescription)")
            }
            global.output.exported(events.count, to: out)
        }
    }
}

struct InterchangeSource {
    enum Format {
        case ics, csv
    }

    let format: Format
    let text: String

    init(path: String) throws {
        let url = URL(filePath: path)
        switch url.pathExtension.lowercased() {
        case "ics": format = .ics
        case "csv": format = .csv
        default: throw ValidationError("Import reads .ics and .csv files, not \(url.lastPathComponent).")
        }
        let size: Int
        do {
            size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        } catch {
            throw ValidationError("Could not read \(path): \(error.localizedDescription)")
        }
        guard size <= ImportReport.maximumInputBytes else {
            throw ValidationError("\(url.lastPathComponent) is \(size) bytes. The limit is \(ImportReport.maximumInputBytes) bytes (1 MB).")
        }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
            throw ValidationError("\(url.lastPathComponent) is not UTF-8 text.")
        }
        self.text = text
    }

    func decode(calendar: CalendarID, zone: TimeZone) throws -> ImportReport {
        do {
            return switch format {
            case .ics: try ICalendarCodec.decode(text, calendar: calendar, defaultZone: zone)
            case .csv: try CSVEventCodec.decode(text, calendar: calendar, zone: zone)
            }
        } catch {
            throw ValidationError(error.message)
        }
    }

    func place(_ position: Int) -> String {
        switch format {
        case .ics: "event \(position)"
        case .csv: "row \(position)"
        }
    }
}
