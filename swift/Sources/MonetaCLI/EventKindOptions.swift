import ArgumentParser
import MonetaCore

enum KindChoice: String, ExpressibleByArgument, CaseIterable {
    case focus, ooo
    case workingLocation = "working-location"

    var name: EventKind.Name {
        switch self {
        case .focus: .focusTime
        case .ooo: .outOfOffice
        case .workingLocation: .workingLocation
        }
    }
}

enum DeclineChoice: String, ExpressibleByArgument, CaseIterable {
    case none, all, new

    var autoDecline: AutoDecline {
        switch self {
        case .none: .none
        case .all: .allConflicts
        case .new: .newConflicts
        }
    }
}

enum LocationChoice: String, ExpressibleByArgument, CaseIterable { case home, office, custom }

struct EventKindOptions: ParsableArguments {
    @Option(help: "Make a special event: focus, ooo or working-location.") var kind: KindChoice?
    @Option(help: "Auto-decline for focus and ooo events: none, all or new.") var declineMode: DeclineChoice?
    @Option(help: "Message sent with an auto-decline.") var declineMessage: String?
    @Flag(inversion: .prefixedNo, help: "Do not disturb during a focus event.") var dnd: Bool?
    @Option(help: "Working location: home, office or custom.") var locationType: LocationChoice?
    @Option(help: "Label of an office or custom working location.") var locationLabel: String?

    func resolve(current: EventKind) throws -> EventKind? {
        guard kind != nil || declineMode != nil || declineMessage != nil || dnd != nil || locationType != nil
            || locationLabel != nil else { return nil }
        let hasLocationOptions = locationType != nil || locationLabel != nil
        let hasDeclineOptions = declineMode != nil || declineMessage != nil
        switch kind?.name ?? current.name {
        case .focusTime:
            guard !hasLocationOptions else { throw ValidationError("Location options apply only to working-location events.") }
            var focus = if case .focusTime(let existing) = current { existing } else { FocusTime(doNotDisturb: false, autoDecline: .none) }
            focus.autoDecline = declineMode?.autoDecline ?? focus.autoDecline
            focus.declineMessage = declineMessage ?? focus.declineMessage
            focus.doNotDisturb = dnd ?? focus.doNotDisturb
            return .focusTime(focus)
        case .outOfOffice:
            guard !hasLocationOptions, dnd == nil else { throw ValidationError("Only decline options apply to ooo events.") }
            var office = if case .outOfOffice(let existing) = current { existing } else { OutOfOffice(autoDecline: .none) }
            office.autoDecline = declineMode?.autoDecline ?? office.autoDecline
            office.declineMessage = declineMessage ?? office.declineMessage
            return .outOfOffice(office)
        case .workingLocation:
            guard !hasDeclineOptions, dnd == nil else { throw ValidationError("Only location options apply to working-location events.") }
            guard let locationType else { throw ValidationError("Give --location-type home, office or custom.") }
            let location: WorkingLocation = switch locationType {
            case .home: .home
            case .office: .office(label: locationLabel, buildingID: nil, floorID: nil, floorSectionID: nil, deskID: nil)
            case .custom: .custom(label: locationLabel)
            }
            return .workingLocation(location)
        case .standard, .birthday, .fromGmail:
            throw ValidationError("Give --kind focus, ooo or working-location to use these options.")
        }
    }
}
