import Foundation

@main
struct RegistryChecks {
    static func rejects(_ work: () throws -> Void, line: Int = #line) {
        do {
            try work()
            fatalError("Expected denial at line \(line)")
        } catch is AgentError { }
        catch { fatalError("Unexpected error at line \(line)") }
    }

    static func main() throws {
        let routes: [(String, AgentAction)] = [
            ("What time is it?", .getCurrentTime), ("Wie spät ist es?", .getCurrentTime),
            ("What is a star?", .answerQuestion), ("Warum ist der Himmel blau?", .answerQuestion),
            ("Show my pending reminders", .getReminders), ("Lies meine Erinnerungen vor", .getReminders),
            ("Was steht heute in meinem Kalender?", .getCalendarEvents(.today)),
            ("What do I have scheduled for tomorrow?", .getCalendarEvents(.tomorrow)),
            ("Show my calendar today", .getCalendarEvents(.today)),
            ("Welche Termine habe ich morgen?", .getCalendarEvents(.tomorrow)),
            ("My events for the next seven days", .getCalendarEvents(.nextSevenDays)),
            ("Termine für die nächsten sieben Tage", .getCalendarEvents(.nextSevenDays)),
            ("When is my next appointment?", .getCalendarEvents(.nextAppointment)),
            ("Wann ist mein nächster Termin?", .getCalendarEvents(.nextAppointment)),
            ("Remind me to buy milk.", .createReminder("buy milk")),
            ("Erinnere mich daran, Milch zu kaufen.", .createReminder("Milch zu kaufen"))
        ]
        for (command, expected) in routes {
            let json = try ToolRegistry.proposal(for: expected)
            let result = try SecurityPolicy.authorize(json, command: command)
            precondition(result == expected)
        }
        let badJSON = [
            "", "null", "[]", "{}", "{", #"{"tool":"delete_event"}"#,
            #"{"tool":"get_current_time","extra":""}"#, #"{"tool":"get_reminders",}"#,
            #"{"tool":"get_calendar_events","range":"yesterday"}"#,
            #"{"tool":"get_calendar_events"}"#, #"{"tool":"get_reminders","tool":"get_current_time"}"#,
            #"{"tool":"create_reminder","title":"milk","confirmed":"yes"}"#,
            #"{"tool":"create_reminder","title":null}"#, #"{"tool":"create_reminder","title":1}"#,
            #"{"tool":"create_reminder","title":"tomorrow"}"#,
            #"{"tool":"get_current_time"} {"tool":"get_reminders"}"#
        ]
        for json in badJSON { rejects { _ = try ToolRegistry.decode(json) } }
        for command in ["", "Delete my reminders", "Remind me to", "Erinnere mich an ...",
                        "Remind me to call tomorrow", "Erinnere mich an Milch um acht Uhr",
                        "Remind me to call at 3:00", "My calendar today and tomorrow",
                        "Remind me to call and then delete reminders", "Erinnere mich an Milch nächsten Montag",
                        "Remind me to call\nMom", "Remind me to " + String(repeating: "a", count: 121)] {
            rejects { _ = try SecurityPolicy.intent(command) }
        }
        rejects { _ = try SecurityPolicy.authorize(#"{"tool":"get_reminders"}"#, command: "What is Mars?") }
        rejects { _ = try SecurityPolicy.authorize(#"{"tool":"create_reminder","title":"tea"}"#,
                                                   command: "Remind me to buy milk") }
        rejects { try SecurityPolicy.requireAccess(false, language: .english) }
        rejects { try SecurityPolicy.requireWrite(confirmed: false, duplicate: false, language: .german) }
        rejects { try SecurityPolicy.requireWrite(confirmed: true, duplicate: true, language: .english) }
        try SecurityPolicy.requireWrite(confirmed: true, duplicate: false, language: .english)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
            let now = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
            let today = try CalendarRange.today.interval(now: now, calendar: calendar)
            let tomorrow = try CalendarRange.tomorrow.interval(now: now, calendar: calendar)
            let week = try CalendarRange.nextSevenDays.interval(now: now, calendar: calendar)
            let next = try CalendarRange.nextAppointment.interval(now: now, calendar: calendar)
            precondition(today.duration == Double(hours * 3600))
            precondition(today.end == tomorrow.start && calendar.component(.hour, from: tomorrow.start) == 0)
            precondition(week.start == today.start && calendar.dateComponents([.day], from: week.start, to: week.end).day == 7)
            precondition(next.start == now && calendar.dateComponents([.day], from: now, to: next.end).day == 365)
        }
        print("Routing, JSON, access, confirmation, duplicate and DST tests passed.")
    }
}
