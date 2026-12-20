import Foundation

enum SecurityPolicy {
    static var invalid: AgentError { rejection(nil) }

    private static func rejection(_ reason: DiagnosticCode?) -> AgentError {
        AgentError(Language.preferred.say("Unsupported or ambiguous command. Please rephrase.",
                                          "Unklarer oder nicht unterstützter Befehl. Bitte anders formulieren."), reason: reason)
    }

    static func validateTitle(_ title: String) throws {
        let reserved = [
            "remind|erinnere|and then|und dann|delete|remove|lösche|send|sende",
            "tomorrow|today|tonight|later|next|every|daily|weekly|monthly|yearly|weekend",
            "morning|evening|afternoon|noon|midnight|at|on|in|by|after|before|am|pm",
            "(monday|tuesday|wednesday|thursday|friday|saturday|sunday)s?",
            "heute|morgen|übermorgen|später|gleich|täglich|wöchentlich|nächst\\w*|jede\\w*",
            "abend|mittag|früh|um|uhr|wochenende|stunden?|minuten?|hours?|minutes?",
            "(montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)s?"
        ].joined(separator: "|")
        guard title.count <= 120, title.utf8.count <= 480,
              title.matches(#"^[\p{L}][\p{L}\p{M} '’\-]*$"#),
              title == title.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.matches("\\b(" + reserved + ")\\b")
        else {
            throw AgentError(Language.preferred.say("Only a simple reminder title without a date or time is supported.",
                                                    "Nur einfache Erinnerungen ohne Datum oder Uhrzeit sind möglich."), reason: .invalidTitle)
        }
    }

    // Independent authority for sensitive operations. Require one complete supported utterance.
    static func intent(_ input: String) throws -> (AgentAction, Language) {
        try route(normalize(input))
    }

    static func normalize(_ input: String) throws -> String {
        // Check the original bytes before folding Unicode space separators or composing accents.
        guard input.utf8.count <= 2048 else { throw rejection(.tooLong) }
        guard !input.matches(#"[\p{C}\p{Zl}\p{Zp}{}<>;]"#) else { throw rejection(.forbidden) }
        let text = input.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"\p{Zs}+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !text.trimmingCharacters(in: CharacterSet(charactersIn: "?.! ？！。…")).isEmpty else {
            throw rejection(.empty)
        }
        return text
    }

    static func route(_ text: String) throws -> (AgentAction, Language) {
        // Punctuation folding is confined to lookup. Never strip a title or a scheduling clause.
        let key = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "?.! ？！。…"))
        if key.matches(#"^(time|current time|what time is it( now)?|what['’]s the time|what is the time)$"#) {
            return (.getCurrentTime, .english)
        }
        if key.matches(#"^(uhrzeit|wie spät ist es( jetzt)?|wie ?viel uhr ist es)$"#) {
            return (.getCurrentTime, .german)
        }
        if key.matches(#"^((show|list|read)( me)? |what are )?(my )?(pending |open )?reminders$"#) {
            return (.getReminders, .english)
        }
        if key.matches(#"^((zeig(e)?( mir)?|lies( mir)?|was sind) )?(meine )?(offenen? )?erinnerungen( vor)?$"#) {
            return (.getReminders, .german)
        }
        if key.matches(#"^((what|when)( is|['’]s) |show( me)? )?(my )?next (appointment|event|meeting)$"#) {
            return (.getCalendarEvents(.nextAppointment), .english)
        }
        if key.matches(#"^((wann|was) ist |zeig(e)?( mir)? )?(mein(en)? )?nächste[rn]? termin$"#) {
            return (.getCalendarEvents(.nextAppointment), .german)
        }
        let ranges: [(String, String, CalendarRange)] = [
            ("today", "heute", .today), ("tomorrow", "morgen", .tomorrow),
            ("(the )?next (seven|7) days", "(die |den )?nächsten (sieben|7) tage[n]?", .nextSevenDays)
        ]
        for (en, de, range) in ranges {
            if key.matches("^((show( me)?|list|read|what is on|what['’]s on) )?(my )?(calendar|appointments|events|schedule)( for)? " + en + "$")
                || key.matches("^what do i have( scheduled)?( for)? " + en + "$")
                || key.matches("^what (appointments|events|meetings) do i have( for)? " + en + "$") {
                return (.getCalendarEvents(range), .english)
            }
            if key.matches("^((zeig(e)?( mir)?|liste) )?(meine[n]? )?(termine|kalender)( für| in)? " + de + "$")
                || key.matches("^was steht( für)? " + de + " (in meinem|im) kalender$")
                || key.matches("^welche termine habe ich( in)? " + de + "$") {
                return (.getCalendarEvents(range), .german)
            }
        }
        for (prefix, language) in [("remind me to", Language.english), ("create a reminder", .english),
                                   ("add a reminder", .english), ("erinnere mich daran", .german),
                                   ("erinnere mich an", .german), ("erstelle eine erinnerung", .german)] {
            if let match = text.range(of: prefix + "[,:]? +",
                                      options: [.anchored, .caseInsensitive, .regularExpression]) {
                var title = String(text[match.upperBound...])
                if title.last == "." { title.removeLast() }
                try validateTitle(title)
                return (.createReminder(title), language)
            }
        }
        guard !key.matches(#"\b(calendar|schedule|meetings?|events?|appointments?|remind\w*|kalender|termin\w*|erinner\w*|delete|remove|send|create|lösche|sende|erstelle|and then|und dann)\b"#),
              key.matches(#"^(why|what|who|where|when|how|which|explain|tell me about|can you explain|warum|wieso|weshalb|was|wer|wo|wann|wie|welche\w*|erklär\w*) .+"#)
        else { throw invalid }
        return (.answerQuestion, Language.detect(text))
    }

    static func authorize(_ json: String, command: String) throws -> AgentAction {
        try authorize(ToolRegistry.decode(json), command: command)
    }

    static func authorize(_ action: AgentAction, command: String) throws -> AgentAction {
        guard action == (try intent(command)).0 else { throw invalid }
        return action
    }

    static func requireAccess(_ allowed: Bool, language: Language) throws {
        guard allowed else {
            throw AgentError(language.say("Allow access in Edge Agent or Settings first.",
                                          "Erlaube zuerst den Zugriff in Edge Agent oder den Einstellungen."), reason: .accessDenied)
        }
    }

    static func requireWrite(confirmed: Bool, duplicate: Bool, language: Language) throws {
        guard confirmed else { throw AgentError(language.say("Cancelled.", "Abgebrochen.")) }
        guard !duplicate else {
            throw AgentError(language.say("That reminder is already pending.", "Diese Erinnerung ist bereits offen."), reason: .duplicate)
        }
    }
}

private extension String {
    func matches(_ pattern: String) -> Bool {
        range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
