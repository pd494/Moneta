public enum CalendarNotice: String, Sendable, Hashable, Codable, CaseIterable {
    case eventCreation, eventChange, eventCancellation, eventResponse, agenda
}
