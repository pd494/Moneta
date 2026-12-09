import ArgumentParser
import MonetaCore

enum RSVPChoice: String, ExpressibleByArgument, CaseIterable {
    case yes, no, maybe

    var answer: Response.Answer {
        switch self {
        case .yes: .accepted
        case .no: .declined
        case .maybe: .tentative
        }
    }
}

extension Events {
    struct Respond: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Answer an invitation: yes, no or maybe.")

        @OptionGroup var global: GlobalOptions
        @Argument var id: EventID
        @Argument var answer: RSVPChoice
        @Option(help: "A note for the organizer.") var note: String?

        func run() async throws {
            let moneta = try await global.open()
            let receipt = try await moneta.send(.event(.respond(.event(id), Response(answer.answer, note: note))))
            await global.output.receipt(receipt, "responded \(answer.rawValue)", moneta, id)
        }
    }

    struct Join: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the join link and dial-in numbers of an event.")

        @OptionGroup var global: GlobalOptions
        @Argument var id: EventID

        func run() async throws {
            try global.output.join(await global.open().occurrence(id).event.conference)
        }
    }
}
