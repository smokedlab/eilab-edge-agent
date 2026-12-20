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

    func run(_ command: String, confirm: (String) async throws -> Bool) async throws -> String {
        try await exclusive {
            let (candidate, language) = try SecurityPolicy.intent(command)
            let json: String
            if candidate == .answerQuestion {
                try await prepare()
                try Task.checkCancellation()
                // A model can decline a general question. It cannot escalate it to a private tool.
                let prompt = """
                Classify the German or English request. Reply with exactly one JSON object.
                For a general knowledge question output {"tool":"answer_question"}.
                For an action, private data request or unclear request output {"tool":"unsupported"}.
                Request: \(command)
                """
                json = try await inference.generate(prompt).text
            } else {
                // Supported device commands work with no weights installed.
                json = try ToolRegistry.proposal(for: candidate)
            }
            let action = try SecurityPolicy.authorize(json, command: command)
            try Task.checkCancellation()
            return try await executor.execute(action, language: language, confirm: confirm) {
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
    }
}
