import Foundation
import EventKit

@MainActor
final class ToolExecutor {
    private let store = EKEventStore()

    func requestAccess(calendar: Bool) async throws {
        let granted: Bool
        if calendar {
            granted = try await store.requestFullAccessToEvents()
        } else {
            granted = try await store.requestFullAccessToReminders()
        }
        try SecurityPolicy.requireAccess(granted, language: .preferred)
    }

    private func check(_ type: EKEntityType, _ language: Language) throws {
        try SecurityPolicy.requireAccess(EKEventStore.authorizationStatus(for: type) == .fullAccess,
                                         language: language)
    }

    func execute(_ action: AgentAction, language: Language,
                 confirm: (String) async throws -> Bool,
                 answer: () async throws -> String) async throws -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.say("en_US", "de_DE"))
        formatter.timeZone = .current
        formatter.timeStyle = .short
        switch action {
        case .answerQuestion: return try await answer()
        case .getCurrentTime:
            let time = formatter.string(from: Date())
            return language.say("It’s \(time).", "Es ist \(time) Uhr.")
        case .getCalendarEvents(let range):
            try check(.event, language)
            return try calendarSummary(range, formatter, language)
        case .getReminders:
            let items = try await pending(nil, language)
            guard !items.isEmpty else {
                return language.say("No pending reminders.", "Keine offenen Erinnerungen.")
            }
            let titles = items.prefix(5).map { String(($0.title ?? "").prefix(100)) }
            return language.say("\(items.count) pending. ", "\(items.count) offen. ") + titles.joined(separator: ". ")
        case .createReminder(let title):
            try SecurityPolicy.validateTitle(title)
            return try await save(title, language: language, confirm: confirm)
        }
    }

    private func calendarSummary(_ range: CalendarRange, _ formatter: DateFormatter,
                                 _ language: Language) throws -> String {
        let window = try range.interval(now: Date(), calendar: .current)
        let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: nil)
        let events = store.events(matching: predicate).filter {
            $0.status != .canceled && $0.startDate < window.end &&
            ($0.endDate > window.start || $0.startDate >= window.start) &&
            (range != .nextAppointment || $0.startDate >= window.start)
        }.sorted { $0.startDate < $1.startDate }
        guard !events.isEmpty else {
            if range == .nextAppointment {
                return language.say("No appointment in the next 365 days.", "Kein Termin in den nächsten 365 Tagen.")
            }
            return language.say("No appointments.", "Keine Termine.")
        }
        formatter.dateStyle = .medium
        let lines = events.prefix(range == .nextAppointment ? 1 : 5).map { event -> String in
            formatter.timeStyle = event.isAllDay ? .none : .short
            let time = formatter.string(from: event.startDate)
            let title = String((event.title ?? "").prefix(100))
            return "\(time), \(title)"
        }
        let count = events.count > 5 && range != .nextAppointment
            ? language.say("\(events.count) events. First five. ", "\(events.count) Termine. Die ersten fünf. ") : ""
        return count + lines.joined(separator: ". ")
    }

    private func pending(_ calendars: [EKCalendar]?, _ language: Language) async throws -> [EKReminder] {
        try check(.reminder, language)
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil,
                                                              calendars: calendars)
        let result: [EKReminder]? = await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        try check(.reminder, language)
        guard let result else {
            throw AgentError(language.say("Could not read reminders.", "Erinnerungen konnten nicht gelesen werden."))
        }
        return result.filter { !$0.isCompleted }
    }

    private func save(_ title: String, language: Language,
                      confirm: (String) async throws -> Bool) async throws -> String {
        try check(.reminder, language)
        let unavailable = AgentError(language.say("No writable default reminder list.",
                                                  "Keine beschreibbare Standardliste für Erinnerungen."))
        guard let list = store.defaultCalendarForNewReminders(), list.allowsContentModifications else {
            throw unavailable
        }
        let id = list.calendarIdentifier
        let name = list.title
        let message = language.say("Save “\(title)” in “\(name)” without a date or alert?",
                                   "„\(title)“ in „\(name)“ ohne Datum oder Alarm speichern?")
        let confirmed = try await confirm(message)
        guard confirmed else { return language.say("Cancelled.", "Abgebrochen.") }
        let items = try await pending([list], language)
        let duplicate = items.contains { ($0.title ?? "").caseInsensitiveCompare(title) == .orderedSame }
        try SecurityPolicy.requireWrite(confirmed: confirmed, duplicate: duplicate, language: language)
        guard let destination = store.defaultCalendarForNewReminders(),
              destination.calendarIdentifier == id, destination.title == name,
              destination.allowsContentModifications else { throw unavailable }
        try Task.checkCancellation()
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = destination
        reminder.title = title
        do { try store.save(reminder, commit: true) }
        catch { throw AgentError(language.say("Could not save reminder.", "Erinnerung konnte nicht gespeichert werden.")) }
        return language.say("Reminder saved.", "Erinnerung gespeichert.")
    }
}
