import SwiftUI

@MainActor
final class AgentRuntime: ObservableObject {
    static let shared = AgentRuntime()
    private let inference = LlamaRuntime()
    private let executor = ToolExecutor()

    @Published private(set) var busy = false
    @Published private(set) var loaded = false
    @Published private(set) var file: URL?
    @Published private(set) var lastSpeed: Double?
    @Published var failure: String?
    @Published var mode: ExecutionMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode") }
    }

    private init() {
        mode = ExecutionMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .cpu
    }

    private func exclusive<T>(_ work: () async throws -> T) async throws -> T {
        guard !busy else { throw AgentError(Language.preferred.say("Agent busy. Try again.", "Agent beschäftigt. Bitte erneut versuchen.")) }
        busy = true
        failure = nil
        defer { busy = false }
        do { return try await work() }
        catch {
            if let safe = error as? AgentError { failure = safe.localizedDescription }
            throw error
        }
    }

    private func restore() async throws {
        if file == nil {
            file = try await Task.detached { try ModelStore.current() }.value
        }
    }

    // A view appearing during Siri launch must not reserve the execution slot.
    // Discard the snapshot if a command or model replacement took precedence.
    func refreshDiagnostics() async {
        guard file == nil, !busy else { return }
        do {
            let snapshot = try await Task.detached { try ModelStore.current() }.value
            guard file == nil, !busy else { return }
            file = snapshot
        } catch {
            guard file == nil, !busy, failure == nil else { return }
            failure = Language.preferred.say("Could not locate the saved model.",
                                             "Das gespeicherte Modell wurde nicht gefunden.")
        }
    }

    enum Setting {
        case load, unload, calendar, reminders, replace(URL)
    }

    func configure(_ setting: Setting) async {
        do {
            try await exclusive {
                switch setting {
                case .load: try await prepare()
                case .unload:
                    await inference.unload()
                    loaded = false
                case .replace(let url):
                    await inference.unload()
                    loaded = false
                    lastSpeed = nil
                    file = try await Task.detached(priority: .userInitiated) {
                        try ModelStore.importModel(from: url)
                    }.value
                case .reminders:
                    try await executor.requestAccess(calendar: false)
                case .calendar:
                    try await executor.requestAccess(calendar: true)
                }
            }
        } catch { failure = error.localizedDescription }
    }

    private func prepare() async throws {
        if loaded { return }
        try await restore()
        guard let file else {
            throw AgentError(Language.preferred.say("Import a GGUF model in Edge Agent first.",
                                                    "Importiere zuerst ein GGUF-Modell in Edge Agent."))
        }
        try await inference.load(file, mode: mode)
        loaded = true
    }

    func run(_ raw: String, source: DiagnosticStage = .intent,
             confirm: (String) async throws -> Bool) async throws -> AgentRunResult {
        let log = DiagnosticLog.shared
        if busy { log.record(source, .busy) }
        return try await exclusive {
            let start = ProcessInfo.processInfo.systemUptime
            let command = try await log.checked(.input, failure: .forbidden) {
                try SecurityPolicy.normalize(raw)
            }
            if !command.utf8.elementsEqual(raw.utf8) { log.record(.input, .normalized) }
            let (candidate, language) = try await log.checked(.routing, failure: .unmatched) {
                try SecurityPolicy.route(command)
            }
            let json = try await log.checked(.planning, failure: .plannerFailed) {
                guard candidate == .answerQuestion else {
                    return try ToolRegistry.proposal(for: candidate)
                }
                try await prepare()
                try Task.checkCancellation()
                // A model can decline a general question. It cannot escalate it to a private tool.
                let prompt = """
                Classify the German or English request. Reply with exactly one JSON object.
                For a general knowledge question output {"tool":"answer_question"}.
                For an action, private data request or unclear request output {"tool":"unsupported"}.
                Request: \(command)
                """
                return try await inference.generate(prompt).text
            }
            let proposed = try await log.checked(.json, failure: .invalidJSON) {
                try ToolRegistry.decode(json)
            }
            let action = try await log.checked(.authorization, failure: .mismatch) {
                try SecurityPolicy.authorize(proposed, command: raw)
            }
            try Task.checkCancellation()
            let response = try await log.checked(.execution, failure: .toolFailed) {
                try await executor.execute(action, language: language, confirm: confirm) {
                    let instruction = language.say(
                        "Answer briefly in English. Never claim to perform actions.",
                        "Antworte kurz auf Deutsch. Behaupte nie, Aktionen auszuführen.")
                    let answer = try await inference.generate(instruction + "\n" + command)
                    lastSpeed = answer.tokensPerSecond
                    let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else {
                        throw AgentError(language.say("No answer generated.", "Keine Antwort erzeugt."))
                    }
                    return text
                }
            }
            return AgentRunResult(text: response, tool: action.toolName,
                                  seconds: ProcessInfo.processInfo.systemUptime - start)
        }
    }
}
