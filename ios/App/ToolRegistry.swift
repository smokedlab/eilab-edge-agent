import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

enum Language {
    case english, german

    static var preferred: Language {
        Bundle.main.preferredLocalizations.first?.hasPrefix("de") == true ? .german : .english
    }

    static func detect(_ command: String) -> Language {
        #if canImport(NaturalLanguage)
        switch NLLanguageRecognizer.dominantLanguage(for: command) {
        case .german: return .german
        case .english: return .english
        default: break
        }
        #endif
        return .preferred
    }

    func say(_ en: String, _ de: String) -> String { self == .german ? de : en }
}

struct AgentError: LocalizedError {
    let errorDescription: String?
    let reason: DiagnosticCode?
    init(_ message: String, reason: DiagnosticCode? = nil) {
        errorDescription = message
        self.reason = reason
    }
}

enum CalendarRange: String, CaseIterable {
    case today, tomorrow, nextSevenDays = "next_seven_days", nextAppointment = "next_appointment"

    func interval(now: Date, calendar: Calendar) throws -> DateInterval {
        let midnight = calendar.startOfDay(for: now)
        let start = self == .nextAppointment ? now : midnight
        let days = self == .nextSevenDays ? 7 : self == .nextAppointment ? 365 : 1
        guard let first = calendar.date(byAdding: .day, value: self == .tomorrow ? 1 : 0, to: start),
              let end = calendar.date(byAdding: .day, value: days, to: first) else {
            throw AgentError(Language.preferred.say("Invalid date.", "Ungültiges Datum."))
        }
        return DateInterval(start: first, end: end)
    }
}

enum AgentAction: Equatable {
    case answerQuestion, getCurrentTime, getCalendarEvents(CalendarRange), getReminders
    case createReminder(String)

    var toolName: String {
        switch self {
        case .answerQuestion: return "answer_question"
        case .getCurrentTime: return "get_current_time"
        case .getCalendarEvents: return "get_calendar_events"
        case .getReminders: return "get_reminders"
        case .createReminder: return "create_reminder"
        }
    }
}

struct ToolRegistry {
    // The question always comes from the original command, never from planner output.
    static func decode(_ json: String) throws -> AgentAction {
        guard json.utf8.count <= 4096,
              json.range(of: #",\s*\}\s*$"#, options: .regularExpression) == nil,
              let fields = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8)),
              keyCount(json) == fields.count else { throw SecurityPolicy.invalid }
        switch (fields["tool"], fields.count) {
        case ("answer_question", 1): return .answerQuestion
        case ("get_current_time", 1): return .getCurrentTime
        case ("get_reminders", 1): return .getReminders
        case ("get_calendar_events", 2):
            guard let value = fields["range"], let range = CalendarRange(rawValue: value) else {
                throw SecurityPolicy.invalid
            }
            return .getCalendarEvents(range)
        case ("create_reminder", 2):
            guard let title = fields["title"] else { throw SecurityPolicy.invalid }
            try SecurityPolicy.validateTitle(title)
            return .createReminder(title)
        default: throw SecurityPolicy.invalid
        }
    }

    // JSONDecoder collapses duplicate keys. Count separators outside quoted strings.
    private static func keyCount(_ json: String) -> Int {
        var quoted = false, escaped = false, count = 0
        for byte in json.utf8 {
            if escaped { escaped = false }
            else if quoted && byte == 92 { escaped = true }
            else if byte == 34 { quoted.toggle() }
            else if !quoted && byte == 58 { count += 1 }
        }
        return count
    }

    static func proposal(for action: AgentAction) throws -> String {
        var fields = ["tool": action.toolName]
        switch action {
        case .getCalendarEvents(let range): fields["range"] = range.rawValue
        case .createReminder(let title): fields["title"] = title
        default: break
        }
        return String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
    }
}
