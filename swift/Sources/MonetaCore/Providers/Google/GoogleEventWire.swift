import Foundation

struct GoogleEventPage {
    enum Next: Sendable, Hashable {
        case page(String)
        case cursor(SyncCursor)
    }

    let changes: [EventChanges.Change]
    let next: Next

    init(json: Data, in calendar: CalendarID) throws(ProviderError) {
        let wire = try GoogleJSON.decode(PageWire.self, from: json)
        let zone = wire.timeZone.flatMap(TimeZone.init(identifier:)) ?? .gmt
        changes = (wire.items ?? []).compactMap { $0.change(in: calendar, fallbackZone: zone) }
        switch (wire.nextPageToken, wire.nextSyncToken) {
        case (let token?, _): next = .page(token)
        case (nil, let token?): next = .cursor(SyncCursor(rawValue: token))
        case (nil, nil): throw .transient("Google sent an events page with no page or sync token.")
        }
    }
}

struct GoogleEventReply {
    let outcome: ProviderOutcome

    init(json: Data, in calendar: CalendarID) throws(ProviderError) {
        switch try GoogleJSON.decode(EventWire.self, from: json).change(in: calendar, fallbackZone: .gmt) {
        case .upsert(let event, let remoteID)?: outcome = .event(event, remoteID: remoteID)
        case .removal(let id)?: outcome = .removed(id)
        case .cancelledOccurrence(let key)?: outcome = .cancelled(key, calendar: calendar)
        case nil: throw .transient("Google sent an event Moneta cannot read.")
        }
    }
}

struct GoogleEventWrite {
    let body: Data
    let setsLabel: Bool

    static func insert(_ event: Event) -> GoogleEventWrite {
        GoogleEventWrite(wire: EventWire(event, includingID: true), setsLabel: event.appearance.isLabel)
    }

    static func restore(_ event: Event) -> GoogleEventWrite {
        GoogleEventWrite(wire: EventWire(event, includingID: false), setsLabel: event.appearance.isLabel)
    }

    static func patch(_ patch: EventPatch) -> GoogleEventWrite {
        let full = (try? JSONSerialization.jsonObject(with: GoogleJSON.encode(EventWire(patch.values, includingID: false)))) as? [String: Any]
        var body: [String: Any] = [:]
        for field in patch.fields {
            for key in field.googleKeys(of: patch.values) { body[key] = full?[key] ?? NSNull() }
        }
        if patch.fields.contains(.todo) {
            let link = patch.values.todo
            body["extendedProperties"] = ["private": [
                ExtendedPropertiesWire.todoKey: link.map { $0.todo.rawValue as Any } ?? NSNull(),
                ExtendedPropertiesWire.occurrenceKey: link?.occurrence.map { $0.description as Any } ?? NSNull(),
            ]]
        }
        let data = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
        return GoogleEventWrite(body: data, setsLabel: patch.fields.contains(.appearance) && patch.values.appearance.isLabel)
    }

    private init(wire: EventWire, setsLabel: Bool) {
        self.init(body: GoogleJSON.encode(wire), setsLabel: setsLabel)
    }

    private init(body: Data, setsLabel: Bool) {
        self.body = body
        self.setsLabel = setsLabel
    }

    var query: [URLQueryItem] {
        [URLQueryItem(name: "conferenceDataVersion", value: "1"), URLQueryItem(name: "supportsAttachments", value: "true")]
            + (setsLabel ? [URLQueryItem(name: "eventLabelVersion", value: "1")] : [])
    }
}

enum GoogleJSON {
    static func decode<Wire: Decodable>(_ type: Wire.Type, from data: Data) throws(ProviderError) -> Wire {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw .transient("Google sent an unreadable reply.") }
    }

    static func encode(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)) ?? Data("{}".utf8)
    }
}

private extension Appearance {
    var isLabel: Bool { if case .label = self { true } else { false } }
}

private extension EventField {
    func googleKeys(of event: Event) -> [String] {
        switch self {
        case .title: ["summary"]
        case .time: ["start", "end"]
        case .recurrence: ["recurrence"]
        case .kind: [event.kind.propertiesKey].compactMap { $0 }
        case .status: ["status"]
        case .location: ["location"]
        case .notes: ["description"]
        case .attendees: ["attendees"]
        case .guestPermissions: ["guestsCanModify", "guestsCanInviteOthers", "guestsCanSeeOtherGuests"]
        case .reminders: ["reminders"]
        case .conference: ["conferenceData"]
        case .appearance: event.appearance.isLabel ? ["eventLabelId"] : ["colorId"]
        case .visibility: ["visibility"]
        case .availability: ["transparency"]
        case .attachments: ["attachments"]
        case .todo: []
        }
    }
}

private struct PageWire: Decodable {
    let items: [EventWire]?
    let nextPageToken: String?
    let nextSyncToken: String?
    let timeZone: String?
}

private struct WireMissing: Error {}

private struct EventWire: Codable {
    enum Status: String, Codable { case confirmed, tentative, cancelled }
    enum VisibilityWire: String, Codable { case `default`, `public`, `private`, confidential }
    enum Transparency: String, Codable { case opaque, transparent }

    var id: String?
    var status: Status?
    var summary: String?
    var description: String?
    var location: String?
    var start: TimeWire?
    var end: TimeWire?
    var recurrence: [String]?
    var recurringEventId: String?
    var originalStartTime: TimeWire?
    var organizer: PersonWire?
    var attendees: [AttendeeWire]?
    var guestsCanModify: Bool?
    var guestsCanInviteOthers: Bool?
    var guestsCanSeeOtherGuests: Bool?
    var reminders: RemindersWire?
    var conferenceData: ConferenceWire?
    var colorId: String?
    var eventLabelId: String?
    var visibility: VisibilityWire?
    var transparency: Transparency?
    var attachments: [AttachmentWire]?
    var eventType: String?
    var focusTimeProperties: FocusTimeWire?
    var outOfOfficeProperties: OutOfOfficeWire?
    var workingLocationProperties: WorkingLocationWire?
    var birthdayProperties: BirthdayWire?
    var extendedProperties: ExtendedPropertiesWire?

    func change(in calendar: CalendarID, fallbackZone: TimeZone) -> EventChanges.Change? {
        guard let id, let eventID = GoogleEventIdentity.eventID(remote: id) else { return nil }
        guard status == .cancelled else {
            return (try? event(eventID, in: calendar, fallbackZone: fallbackZone)).map { .upsert($0, remoteID: id) }
        }
        guard let series = recurringEventId.flatMap(GoogleEventIdentity.eventID(remote:)),
              let originalStart = originalStartTime?.originalStart else { return .removal(eventID) }
        return .cancelledOccurrence(OccurrenceKey(series: series, originalStart: originalStart))
    }

    private func event(_ id: EventID, in calendar: CalendarID, fallbackZone: TimeZone) throws -> Event {
        guard let start, let end else { throw WireMissing() }
        let time = try TimeWire.eventTime(start: start, end: end, fallbackZone: fallbackZone)
        var permissions = GuestPermissions()
        permissions.canModify = guestsCanModify ?? false
        permissions.canInviteOthers = guestsCanInviteOthers ?? true
        permissions.canSeeGuestList = guestsCanSeeOtherGuests ?? true
        let role = try role(start: time)
        let owner = if case .exception(let series, _) = role { series } else { id }
        return Event(
            id: owner,
            calendar: calendar,
            role: role,
            title: summary ?? "",
            time: time,
            kind: kind,
            status: status == .tentative ? .tentative : .confirmed,
            location: location,
            notes: description,
            organizer: organizer?.person,
            attendees: attendees?.compactMap(\.attendee) ?? [],
            guestPermissions: permissions,
            reminders: try reminders?.reminders ?? .calendarDefault,
            conference: conferenceData?.conference,
            appearance: appearance,
            visibility: visibility?.domain ?? .calendarDefault,
            availability: transparency == .transparent ? .free : .busy,
            attachments: try AttachmentList(attachments?.compactMap(\.attachment) ?? []),
            todo: extendedProperties?.todo
        )
    }

    private func role(start: EventTime) throws -> EventRole {
        if let series = recurringEventId.flatMap(GoogleEventIdentity.eventID(remote:)), let original = originalStartTime?.originalStart {
            return .exception(of: series, originalStart: original)
        }
        guard let recurrence, !recurrence.isEmpty else { return .single }
        return .series(try RFC5545.parse(recurrence, start: start))
    }

    private var kind: EventKind {
        switch eventType {
        case "focusTime": .focusTime(focusTimeProperties?.focusTime ?? FocusTime(doNotDisturb: false, autoDecline: .none))
        case "outOfOffice": .outOfOffice(outOfOfficeProperties?.outOfOffice ?? OutOfOffice(autoDecline: .none))
        case "workingLocation": workingLocationProperties?.location.map(EventKind.workingLocation) ?? .standard
        case "birthday": .birthday(birthdayProperties?.birthday ?? Birthday(kind: .birthday))
        case "fromGmail": .fromGmail
        default: .standard
        }
    }

    private var appearance: Appearance {
        if let label = eventLabelId.flatMap(LabelID.init) { return .label(label) }
        return colorId.map { .palette(ColorKey($0)) } ?? .calendarDefault
    }

    init(_ event: Event, includingID: Bool) {
        id = includingID ? GoogleEventIdentity.remoteID(event.occurrenceID) : nil
        status = event.status == .tentative ? .tentative : .confirmed
        summary = event.title
        description = event.notes
        location = event.location
        let (from, to) = TimeWire.pair(event.time)
        start = from
        end = to
        if case .series(let rule) = event.role { recurrence = RFC5545.format(rule, start: event.time) }
        attendees = event.attendees.isEmpty ? nil : event.attendees.map(AttendeeWire.init)
        guestsCanModify = event.guestPermissions.canModify
        guestsCanInviteOthers = event.guestPermissions.canInviteOthers
        guestsCanSeeOtherGuests = event.guestPermissions.canSeeGuestList
        reminders = RemindersWire(event.reminders)
        conferenceData = event.conference.flatMap { ConferenceWire($0, requestID: GoogleEventIdentity.remoteID(event.occurrenceID)) }
        switch event.appearance {
        case .calendarDefault: break
        case .palette(let key): colorId = key.rawValue
        case .label(let label): eventLabelId = label.rawValue
        }
        visibility = VisibilityWire(event.visibility)
        transparency = event.availability == .free ? .transparent : .opaque
        attachments = event.attachments.items.isEmpty ? nil : event.attachments.items.map(AttachmentWire.init)
        eventType = event.kind.googleType
        switch event.kind {
        case .focusTime(let focus): focusTimeProperties = FocusTimeWire(focus)
        case .outOfOffice(let away): outOfOfficeProperties = OutOfOfficeWire(autoDeclineMode: away.autoDecline.google, declineMessage: away.declineMessage)
        case .workingLocation(let place): workingLocationProperties = WorkingLocationWire(place)
        case .birthday(let birthday): birthdayProperties = BirthdayWire(type: birthday.kind.google, contact: nil)
        case .standard, .fromGmail: break
        }
        extendedProperties = event.todo.map(ExtendedPropertiesWire.init)
    }
}

private extension EventWire.VisibilityWire {
    init(_ visibility: Visibility) {
        self = switch visibility {
        case .calendarDefault: .default
        case .public: .public
        case .private: .private
        case .confidential: .confidential
        }
    }

    var domain: Visibility {
        switch self {
        case .default: .calendarDefault
        case .public: .public
        case .private: .private
        case .confidential: .confidential
        }
    }
}

private struct TimeWire: Codable {
    var date: String?
    var dateTime: String?
    var timeZone: String?

    var zone: TimeZone? { timeZone.flatMap(TimeZone.init(identifier:)) }
    var instant: Date? { dateTime.flatMap { try? Date($0, strategy: .iso8601) } }

    var originalStart: OriginalStart? {
        if let day = date.flatMap(CivilDate.init) { return .day(day) }
        return instant.map(OriginalStart.instant)
    }

    static func eventTime(start: TimeWire, end: TimeWire, fallbackZone: TimeZone) throws -> EventTime {
        if let first = start.date.flatMap(CivilDate.init), let last = end.date.flatMap(CivilDate.init) {
            return .allDay(try DayRange(first: first, endExclusive: last))
        }
        guard let from = start.instant, let to = end.instant else { throw WireMissing() }
        let startZone = start.zone ?? fallbackZone
        return .timed(try TimedRange(start: from, end: to, startZone: startZone, endZone: end.zone ?? startZone))
    }

    static func pair(_ time: EventTime) -> (TimeWire, TimeWire) {
        switch time {
        case .allDay(let days): (TimeWire(date: days.first.description), TimeWire(date: days.endExclusive.description))
        case .timed(let range):
            (TimeWire(dateTime: range.start.formatted(.iso8601), timeZone: range.startZone.identifier),
             TimeWire(dateTime: range.end.formatted(.iso8601), timeZone: range.endZone.identifier))
        }
    }
}

private struct PersonWire: Codable {
    var email: String
    var displayName: String?

    var person: Person? { EmailAddress(email).map { Person(email: $0, name: displayName) } }
}

private struct AttendeeWire: Codable {
    var email: String
    var displayName: String?
    var optional: Bool?
    var resource: Bool?
    var organizer: Bool?
    var isSelf: Bool?
    var responseStatus: Response.Answer?
    var comment: String?
    var additionalGuests: Int?

    private enum CodingKeys: String, CodingKey {
        case email, displayName, optional, resource, organizer, isSelf = "self", responseStatus, comment, additionalGuests
    }

    init(_ attendee: Attendee) {
        email = attendee.email.rawValue
        displayName = attendee.name
        optional = attendee.isOptional ? true : nil
        resource = attendee.isResource ? true : nil
        organizer = attendee.isOrganizer ? true : nil
        isSelf = attendee.isSelf ? true : nil
        responseStatus = attendee.response.answer
        comment = attendee.response.note
        additionalGuests = attendee.additionalGuests > 0 ? attendee.additionalGuests : nil
    }

    var attendee: Attendee? {
        EmailAddress(email).map {
            Attendee(
                email: $0, name: displayName, response: Response(responseStatus ?? .needsAction, note: comment),
                isOptional: optional ?? false, additionalGuests: additionalGuests ?? 0, isResource: resource ?? false,
                isOrganizer: organizer ?? false, isSelf: isSelf ?? false
            )
        }
    }
}

private struct RemindersWire: Codable {
    struct Override: Codable {
        var method: Reminder.Method
        var minutes: Int
    }

    var useDefault: Bool
    var overrides: [Override]?

    init(_ reminders: Reminders) {
        switch reminders {
        case .calendarDefault: useDefault = true
        case .custom(let set):
            useDefault = false
            overrides = set.items.map { Override(method: $0.method, minutes: $0.minutesBefore) }
        }
    }

    var reminders: Reminders {
        get throws {
            guard !useDefault else { return .calendarDefault }
            return .custom(try ReminderSet((overrides ?? []).map { try Reminder($0.method, minutesBefore: $0.minutes) }))
        }
    }
}

private struct ConferenceWire: Codable {
    struct Key: Codable { var type: String }
    struct CreateRequest: Codable {
        struct Status: Codable { var statusCode: String }
        var requestId: String
        var conferenceSolutionKey: Key?
        var status: Status?
    }
    struct Solution: Codable {
        var key: Key
        var name: String?
    }
    struct Entry: Codable {
        var entryPointType: String
        var uri: String
        var label: String?
        var pin: String?
    }

    var createRequest: CreateRequest?
    var conferenceSolution: Solution?
    var entryPoints: [Entry]?
    var conferenceId: String?
    var notes: String?

    init?(_ conference: Conference, requestID: String) {
        switch conference {
        case .requested(let kind):
            createRequest = CreateRequest(requestId: requestID, conferenceSolutionKey: Key(type: kind.googleType))
        case .ready(let kind, _, let points, let notes):
            conferenceSolution = Solution(key: Key(type: kind.googleType), name: kind.googleName)
            entryPoints = points.map { Entry(entryPointType: $0.kind.rawValue, uri: $0.uri.absoluteString, label: $0.label, pin: $0.pin) }
            self.notes = notes
        case .link(let url):
            conferenceSolution = Solution(key: Key(type: "addOn"))
            entryPoints = [Entry(entryPointType: EntryPoint.Kind.video.rawValue, uri: url.absoluteString)]
        case .failed: return nil
        }
    }

    var conference: Conference? {
        let kind = ConferenceKind(google: conferenceSolution?.key.type ?? createRequest?.conferenceSolutionKey?.type, name: conferenceSolution?.name)
        let points = (entryPoints ?? []).compactMap { entry in
            EntryPoint.Kind(rawValue: entry.entryPointType).flatMap { kind in
                URL(string: entry.uri).map { EntryPoint(kind: kind, uri: $0, label: entry.label, pin: entry.pin) }
            }
        }
        if let video = points.first(where: { $0.kind == .video }) {
            return kind == .addOn && conferenceId == nil ? .link(video.uri) : .ready(kind, join: video.uri, entryPoints: points, notes: notes)
        }
        switch createRequest?.status?.statusCode {
        case "failure": return .failed(kind)
        case _ where createRequest != nil: return .requested(kind)
        default: return nil
        }
    }
}

private extension ConferenceKind {
    init(google type: String?, name: String?) {
        switch type {
        case "hangoutsMeet": self = .googleMeet
        case _ where name?.contains("Teams") == true: self = .teams
        default: self = .addOn
        }
    }

    var googleType: String { self == .googleMeet ? "hangoutsMeet" : "addOn" }

    var googleName: String? {
        switch self {
        case .googleMeet: "Google Meet"
        case .teams: "Microsoft Teams Meeting"
        case .addOn: nil
        }
    }
}

private struct AttachmentWire: Codable {
    var fileUrl: String
    var title: String?
    var mimeType: String?

    init(_ attachment: Attachment) {
        fileUrl = attachment.url.absoluteString
        title = attachment.title
        mimeType = attachment.mimeType
    }

    var attachment: Attachment? { URL(string: fileUrl).map { Attachment(url: $0, title: title, mimeType: mimeType) } }
}

private struct FocusTimeWire: Codable {
    var autoDeclineMode: String?
    var declineMessage: String?
    var chatStatus: String?

    init(_ focus: FocusTime) {
        autoDeclineMode = focus.autoDecline.google
        declineMessage = focus.declineMessage
        chatStatus = focus.doNotDisturb ? "doNotDisturb" : "available"
    }

    var focusTime: FocusTime {
        FocusTime(doNotDisturb: chatStatus == "doNotDisturb", autoDecline: AutoDecline(google: autoDeclineMode), declineMessage: declineMessage)
    }
}

private struct OutOfOfficeWire: Codable {
    var autoDeclineMode: String?
    var declineMessage: String?

    var outOfOffice: OutOfOffice { OutOfOffice(autoDecline: AutoDecline(google: autoDeclineMode), declineMessage: declineMessage) }
}

private extension AutoDecline {
    static let googleModes: [AutoDecline: String] = [
        .none: "declineNone", .allConflicts: "declineAllConflictingInvitations", .newConflicts: "declineOnlyNewConflictingInvitations",
    ]

    init(google mode: String?) {
        self = Self.googleModes.first { $0.value == mode }?.key ?? .none
    }

    var google: String { Self.googleModes[self] ?? "declineNone" }
}

private struct WorkingLocationWire: Codable {
    struct Empty: Codable {}
    struct Office: Codable {
        var label: String?
        var buildingId: String?
        var floorId: String?
        var floorSectionId: String?
        var deskId: String?
    }
    struct Custom: Codable { var label: String? }

    var type: String
    var homeOffice: Empty?
    var officeLocation: Office?
    var customLocation: Custom?

    init(_ place: WorkingLocation) {
        switch place {
        case .home:
            type = "homeOffice"
            homeOffice = Empty()
        case .office(let label, let building, let floor, let section, let desk):
            type = "officeLocation"
            officeLocation = Office(label: label, buildingId: building, floorId: floor, floorSectionId: section, deskId: desk)
        case .custom(let label):
            type = "customLocation"
            customLocation = Custom(label: label)
        }
    }

    var location: WorkingLocation? {
        switch type {
        case "homeOffice": .home
        case "officeLocation":
            .office(
                label: officeLocation?.label, buildingID: officeLocation?.buildingId, floorID: officeLocation?.floorId,
                floorSectionID: officeLocation?.floorSectionId, deskID: officeLocation?.deskId
            )
        case "customLocation": .custom(label: customLocation?.label)
        default: nil
        }
    }
}

private struct BirthdayWire: Codable {
    var type: String?
    var contact: String?

    var birthday: Birthday {
        Birthday(kind: type == "self" ? .selfBirthday : Birthday.Kind(rawValue: type ?? "") ?? .birthday, contact: contact)
    }
}

private extension Birthday.Kind {
    var google: String { self == .selfBirthday ? "self" : rawValue }
}

private struct ExtendedPropertiesWire: Codable {
    static let todoKey = "monetaTodoId"
    static let occurrenceKey = "monetaTodoOccurrence"

    var `private`: [String: String]?

    init(_ link: TodoLink) {
        `private` = [Self.todoKey: link.todo.rawValue].merging(link.occurrence.map { [Self.occurrenceKey: $0.description] } ?? [:]) { $1 }
    }

    var todo: TodoLink? {
        `private`?[Self.todoKey].flatMap(TodoID.init).map {
            TodoLink(todo: $0, occurrence: `private`?[Self.occurrenceKey].flatMap(CivilDate.init))
        }
    }
}

private extension EventKind {
    var googleType: String { name == .standard ? "default" : name.rawValue }

    var propertiesKey: String? {
        switch self {
        case .focusTime: "focusTimeProperties"
        case .outOfOffice: "outOfOfficeProperties"
        case .workingLocation: "workingLocationProperties"
        case .birthday: "birthdayProperties"
        case .standard, .fromGmail: nil
        }
    }
}
