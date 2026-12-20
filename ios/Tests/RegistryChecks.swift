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

    @MainActor
    static func main() async throws {
        try await diagnostics()
        try await commandPanel()
        let routes: [(String, AgentAction)] = [
            ("  What  time\u{a0}is\u{202f}it  ?! ", .getCurrentTime),
            ("What’s the time？", .getCurrentTime),
            ("WIE\u{2009}SPA\u{308}T  IST ES …", .getCurrentTime),
            ("Wie\u{3000}viel Uhr ist es？", .getCurrentTime),
            ("Show\u{a0}my  calendar tomorrow。", .getCalendarEvents(.tomorrow)),
            ("Welche Termine habe ich  morgen ？！", .getCalendarEvents(.tomorrow)),
            ("Erinnere mich daran,\u{202f}Milch zu kaufen.", .createReminder("Milch zu kaufen")),
            ("Remind  me to buy\u{a0}milk.", .createReminder("buy milk")),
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
            let fields = try JSONDecoder().decode([String: String].self, from: Data(json.utf8))
            precondition(fields["tool"] == expected.toolName)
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
        for command in ["", "What\u{200B} time is it?", "Wie\u{202E} spät ist es?",
                        "What time\tis it?", "Wie spät\u{2028}ist es?", "Show my reminders; delete them",
                        "Remind me to call\u{00A0}tomorrow", "Erinnere mich an Milch\u{202F}um acht Uhr", "Delete my reminders", "Remind me to", "Erinnere mich an ...",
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

    @MainActor
    static func diagnostics() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let log = DiagnosticLog(file: file)
        let sample = "TestOnly\u{a0}a\u{308}?"
        let now = Date()
        precondition(log.echo(sample) == nil)
        log.arm(true, now: now)
        precondition(log.echo(sample, now: now.addingTimeInterval(300)) == nil)
        log.arm(true)
        precondition(log.echo(sample)?.contains("U+00A0 U+0061 U+0308") == true)
        precondition(log.echo(sample) == nil)
        log.arm(true)
        precondition(log.echo(String(repeating: "A", count: 257)) == nil)

        func failure(_ stage: DiagnosticStage, _ fallback: DiagnosticCode,
                     _ expected: DiagnosticCode, _ work: () throws -> Void) async {
            do {
                try await log.checked(stage, failure: fallback) { try work() }
                fatalError("Expected failure for \(stage)")
            } catch {
                precondition(log.entries.last?.code == expected)
                precondition(log.entries.last?.stage == (expected == .accessDenied ? .authorization : stage))
            }
        }
        await failure(.input, .forbidden, .tooLong) {
            _ = try SecurityPolicy.normalize(String(repeating: " ", count: 2050))
        }
        await failure(.routing, .unmatched, .unmatched) { _ = try SecurityPolicy.route("Delete my calendar") }
        await failure(.json, .invalidJSON, .invalidJSON) { _ = try ToolRegistry.decode(sample) }
        await failure(.authorization, .mismatch, .mismatch) {
            _ = try SecurityPolicy.authorize(.getReminders, command: "What time is it?")
        }
        await failure(.execution, .toolFailed, .accessDenied) {
            try SecurityPolicy.requireAccess(false, language: .english)
        }
        await failure(.execution, .toolFailed, .toolFailed) { throw AgentError(sample) }
        let _: String = try await log.checked(.execution, failure: .toolFailed) { sample }
        let data = try Data(contentsOf: file)
        precondition(!log.storageFailed && !log.export.contains("TestOnly"))
        precondition(!String(decoding: data, as: UTF8.self).contains("TestOnly"))
        for _ in 0...DiagnosticLog.limit { log.record(.intent, .ok) }
        let restored = DiagnosticLog(file: file)
        precondition(restored.entries.count == DiagnosticLog.limit)
        precondition(restored.entries.allSatisfy { $0.stage == .intent && $0.code == .ok })
        restored.arm(true)
        restored.clear()
        precondition(!restored.armed(at: Date()) && restored.export.isEmpty)
        precondition(DiagnosticLog(file: file).entries.isEmpty)
        print("Diagnostic stages, redaction, storage limits, clear and one-shot echo passed.")
    }

    @MainActor
    static func commandPanel() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let log = DiagnosticLog(file: file)
        let session = CommandSession(log: log)
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            fatalError("Command session did not reach expected state")
        }

        session.command = "  \n "
        precondition(!session.canRun)
        session.command = "Remind me to test syntheticInput"
        session.start(authenticate: { false }) { _ in fatalError("Authentication bypass") }
        try await waitFor { !session.running }
        precondition(session.failure != nil && log.entries.last?.code == .authenticationFailed)

        var saves = 0
        for choice in [false, true, nil] as [Bool?] {
            session.start(authenticate: { true }) { input in
                let action = try SecurityPolicy.intent(input).0
                let yes = await session.confirm("syntheticConfirmation")
                if yes { saves += 1 }
                return AgentRunResult(text: "syntheticResponse", tool: action.toolName, seconds: 0.125)
            }
            session.start(authenticate: { true }) { _ in fatalError("Duplicate run") }
            try await waitFor { session.confirmation != nil }
            precondition(session.running && !session.canRun && session.result == nil)
            if let choice {
                session.resolve(choice)
                session.resolve(!choice)
            } else {
                session.clear()
            }
            try await waitFor { !session.running }
            precondition(session.confirmation == nil)
            if choice != nil {
                precondition(session.result?.tool == "create_reminder" && session.result?.seconds == 0.125)
                precondition(session.result?.text == "syntheticResponse")
            }
        }
        precondition(saves == 1 && session.command.isEmpty && session.result == nil)
        precondition(!log.export.contains("synthetic") && !log.export.contains("create_reminder"))
        let data = try Data(contentsOf: file)
        precondition(!String(decoding: data, as: UTF8.self).contains("synthetic"))
        print("In-app authentication, confirmation, duplicate taps, cancellation and privacy passed.")
    }
}
