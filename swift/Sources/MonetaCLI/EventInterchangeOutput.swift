import MonetaCore

struct ImportSkip {
    let place: String
    let reason: String
}

struct ImportOutcome {
    let dryRun: Bool
    var imported = 0
    var skipped: [ImportSkip]
}

extension Output {
    func importOutcome(_ outcome: ImportOutcome) {
        if json {
            return emit(ImportJSON(
                dryRun: outcome.dryRun, imported: outcome.imported,
                skipped: outcome.skipped.map { ImportSkipJSON(place: $0.place, reason: $0.reason) }
            ))
        }
        print("\(outcome.dryRun ? "would import" : "imported") \(outcome.imported)  skipped \(outcome.skipped.count)")
        for skip in outcome.skipped { print("skipped  \(skip.place)  \(skip.reason)") }
    }

    func exported(_ count: Int, to file: String) {
        if json { return emit(ExportJSON(file: file, exported: count)) }
        print("exported \(count) to \(file)")
    }
}

private struct ImportJSON: Encodable {
    let dryRun: Bool
    let imported: Int
    let skipped: [ImportSkipJSON]
}

private struct ImportSkipJSON: Encodable {
    let place: String
    let reason: String
}

private struct ExportJSON: Encodable {
    let file: String
    let exported: Int
}

extension InterchangeError {
    var message: String {
        switch self {
        case .inputTooLarge(let bytes, let limit): "The input is \(bytes) bytes. The limit is \(limit) bytes (1 MB)."
        case .notACalendar: "The file is not an iCalendar file. It has no BEGIN:VCALENDAR."
        case .unterminatedComponent(let name): "The \(name) component has no END line."
        case .malformedLine(let line): "Cannot read the line \"\(line)\"."
        case .missingHeader(let name): "The header row has no \"\(name)\" column."
        case .unterminatedQuote(let row): "A quote opened in row \(row) is never closed."
        case .recurrenceOverride: "A change to one occurrence of a repeating event cannot be imported on its own."
        case .cancelled: "The event is cancelled."
        case .missingField(let name): "The \(name) value is missing."
        case .invalidValue(let field, let value): "\"\(value)\" is not a valid \(field)."
        case .unknownTimeZone(let name): "\(name) is not a known time zone."
        case .domain(let error): "\(error)"
        }
    }
}
